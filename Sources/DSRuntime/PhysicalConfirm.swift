// PhysicalConfirm.swift — PICK-GUARD: the physical confirmation (design §3.3). Another feature hands it a request (a
// prompt and how long to hold); the person pushes both sticks to random target directions and holds both triggers
// half way; the service decides from this machine's controller's raw HID reports that a hand did it, and answers once.
//
// It does not know what it confirms: the owner gives an opaque `subject` and redeems the proof with it, once. Nothing
// but the controller's raw reports can move a request forward: no page command, socket, CLI or file confirms. The
// page reads the state (`PageBridge+PhysicalConfirm.swift`) and can only cancel.
//
// Out of reach of these checks (written in the settings page's note by the owners): root, or a virtual controller
// driver the user approved themselves.

import DSProtocol
import Foundation
import PAL
import VoiceCoil

package final class PhysicalConfirm {
    package typealias Cue = PhysicalConfirmCue
    package static let shared = PhysicalConfirm(environment: .none)

    // ---- What owners use ----

    package struct Request {
        /// The dictionary key of what is being confirmed, shown above the gesture.
        package var prompt: String
        /// The owner's own name for this one change; only a proof for the same subject redeems.
        package var subject: String
        /// Seconds to hold; clamped to `Tuning.holdRange`.
        package var hold: Double = Tuning.shipped.hold
        /// Seconds before it gives up; clamped to `Tuning.timeoutRange`.
        package var timeout: Double = Tuning.shipped.timeout
        package init(prompt: String, subject: String, hold: Double = Tuning.shipped.hold, timeout: Double = Tuning.shipped.timeout) {
            self.prompt = prompt; self.subject = subject; self.hold = hold; self.timeout = timeout
        }
    }
    package enum Cancel: String { case user, timeout, controllerLost }
    package enum Unavailable: String {
        case noController   // no controller, or the App does not hold it (handed back to a game)
        case remoteOnly     // the only controller is on another Mac
        case forwarding     // this Mac's controller is driving the other Mac
        case busy           // another request is waiting
    }
    /// Given once per confirmed request; worth something only to `redeem` with the request's subject, once.
    package struct Proof: Equatable {
        package let request: UUID
        package let subject: String
        package let targets: Targets
        fileprivate let nonce: UUID
    }
    package enum Outcome: Equatable {
        case confirmed(Proof)
        case cancelled(Cancel)
        case untrusted(Failure)
        case unavailable(Unavailable)
        package var kind: String {
            switch self { case .confirmed: "confirmed"; case .cancelled: "cancelled"; case .untrusted: "untrusted"; case .unavailable: "unavailable" }
        }
        package var reason: String? {
            switch self {
            case .confirmed: nil
            case .cancelled(let cancel): cancel.rawValue
            case .untrusted(let failure): failure.check.rawValue
            case .unavailable(let why): why.rawValue
            }
        }
        /// For `untrusted`: what in the check failed, and which value (an owner shows them as the page's block does).
        package var detail: String? { if case .untrusted(let failure) = self { failure.detail } else { nil } }
        package var subject: String? { if case .untrusted(let failure) = self { failure.subject } else { nil } }
    }
    /// Each stick's direction in degrees, clockwise from straight up.
    package struct Targets: Equatable {
        package var left: Double, right: Double
        package init(left: Double, right: Double) { self.left = left; self.right = right }
    }

    /// Why a request cannot start right now, or nil (the page greys its entry out with this).
    package var unavailable: Unavailable? {
        if pending != nil { return .busy }
        return controllerProblem()
    }

    /// Starts a request; `done` is called exactly once, on the main thread. Returns the request's id, or nil when it
    /// could not start (`done` has then already been called with `.unavailable`).
    @discardableResult package func request(_ request: Request, done: @escaping (Outcome) -> Void) -> UUID? {
        if let problem = unavailable { record(.unavailable(problem), prompt: request.prompt); done(.unavailable(problem)); return nil }
        if held != nil { letGo() }   // the new request claims everything anyway
        let id = UUID()
        let targets = nextTargets()
        let hold = min(max(request.hold, tuning.holdRange.lowerBound), tuning.holdRange.upperBound)
        let timeout = min(max(request.timeout, tuning.timeoutRange.lowerBound), tuning.timeoutRange.upperBound)
        pending = Pending(id: id, request: request, targets: targets, hold: hold, began: environment.now(),
                          timeout: timeout, done: done)
        lastTargets = targets
        kept = []
        stopObserving = environment.observe { [weak self] raw in self?.receive(raw) }
        stopTicking = environment.every(0.1) { [weak self] in self?.tick() }
        // E1: the time limit is one timer, not a check on every tick.
        stopTimeout = environment.after(timeout) { [weak self] in
            guard let self, self.pending?.id == id else { return }
            self.finish(.cancelled(.timeout))
        }
        environment.emit(Cue.start.event)
        environment.log("物理确认：开始（\(request.prompt)）")
        return id
    }
    /// The person (or the owner) gives up.
    package func cancel() { finish(.cancelled(.user)) }

    /// True once and only for the proof of a confirmed request with this subject.
    package func redeem(_ proof: Proof, subject: String) -> Bool {
        guard proof.subject == subject, issued[proof.request] == proof.nonce else { return false }
        issued[proof.request] = nil
        return true
    }

    /// While a request waits, the sticks and triggers are the gesture's: they reach no binding, page or desktop
    /// action (`InputCoordinator.hidePadHeld`). Buttons stay live, so the page's cancel still works. After the answer,
    /// each one still held stays claimed until it is let go (`Tuning.releaseStick`): the hand that held the gesture
    /// would otherwise drift the page with the sticks and flip it with the triggers the moment the request ends
    /// (maintainer on the controller 2026-11-30).
    package var claimsGestureInputs: Bool { pending != nil || held != nil }
    package func claim(_ input: inout DesktopInput.Snapshot) {
        let parts = pending != nil ? Held(left: true, right: true, l2: true, r2: true, since: 0) : held
        guard let parts else { return }
        if parts.left { input.leftX = 0; input.leftY = 0 }
        if parts.right { input.rightX = 0; input.rightY = 0 }
        if parts.l2 { input.l2 = 0 }
        if parts.r2 { input.r2 = 0; if input.physicalR2 != nil { input.physicalR2 = 0 } }
    }

    // ---- What the page reads ----

    package struct Status {
        package var prompt: String?
        package var targets: Targets?
        package var sticks: (left: SIMD2<Double>, right: SIMD2<Double>) = (.zero, .zero)
        package var triggers: (l2: Double, r2: Double) = (0, 0)
        package var inRange: (left: Bool, right: Bool, l2: Bool, r2: Bool) = (false, false, false, false)
        package var progress = 0.0, remaining = 0.0
        /// The request's whole time limit, in seconds (what `remaining` counts down from).
        package var timeout = 0.0
        package var last: (outcome: Outcome, prompt: String, at: Double)?
        package var unavailable: Unavailable?
    }
    package var status: Status {
        var status = Status()
        status.unavailable = unavailable
        status.last = history.last
        guard let pending else { return status }
        let now = environment.now()
        status.prompt = pending.request.prompt
        status.targets = pending.targets
        if let sample = pending.latest {
            status.sticks = (sample.left, sample.right); status.triggers = (sample.l2, sample.r2)
        }
        status.inRange = pending.inRange
        status.progress = pending.holdStart.map { min(1, (now - $0) / pending.hold) } ?? 0
        status.remaining = max(0, pending.timeout - (now - pending.began))
        status.timeout = pending.timeout
        return status
    }
    /// The latest outcomes, oldest first (diagnostics).
    package private(set) var history: [(outcome: Outcome, prompt: String, at: Double)] = []

    // ---- Inside ----

    package struct Environment {
        /// The App's controller right now: its link, or nil when it holds none.
        package var link: () -> ControllerTransport?
        /// This Mac's controller is driving the other Mac.
        package var forwarding: () -> Bool
        package var observe: (@escaping (HIDConnection.RawReport) -> Void) -> (() -> Void)
        package var now: () -> Double
        package var every: (Double, @escaping () -> Void) -> (() -> Void)
        package var emit: (String) -> Void
        package var log: (String) -> Void
        /// A random index below the bound (the targets).
        package var random: (Int) -> Int
        /// Keeps a hold a check refused (`PhysicalConfirmEvidence.swift`).
        package var keep: (Evidence) -> Void = { _ in }
        /// One timer after the delay (the request's time limit); returns its cancel.
        package var after: (Double, @escaping () -> Void) -> (() -> Void) = { _, _ in {} }

        /// Until the app gives `shared` its controller: there is none, so no request starts.
        static var none: Self {
            .init(link: { nil }, forwarding: { false }, observe: { _ in {} }, now: { 0 }, every: { _, _ in {} }, emit: { _ in }, log: { _ in }, random: { _ in 0 })
        }
        /// The app's: the controller it holds, and whether that is driving the other machine.
        package static func live(connection: @escaping () -> HIDConnection, forwarding: @escaping () -> Bool) -> Self {
            let scheduler = ConnectionScheduler.live
            return .init(link: { connection().ready ? connection().transport : nil },
                         forwarding: forwarding,
                         observe: { connection().observeRawReports($0) },
                         now: scheduler.now, every: { scheduler.schedule($0, $0, $1) },
                         emit: { HapticEvents.shared.emit($0) }, log: { print($0) },
                         random: { Int.random(in: 0..<$0) }, keep: { Evidence.keep($0) },
                         after: { scheduler.schedule($0, nil, $1) })
        }
        package init(link: @escaping () -> ControllerTransport?, forwarding: @escaping () -> Bool,
                     observe: @escaping (@escaping (HIDConnection.RawReport) -> Void) -> (() -> Void), now: @escaping () -> Double,
                     every: @escaping (Double, @escaping () -> Void) -> (() -> Void), emit: @escaping (String) -> Void,
                     log: @escaping (String) -> Void, random: @escaping (Int) -> Int, keep: @escaping (Evidence) -> Void = { _ in },
                     after: @escaping (Double, @escaping () -> Void) -> (() -> Void) = { _, _ in {} }) {
            self.link = link; self.forwarding = forwarding; self.observe = observe; self.now = now; self.every = every
            self.emit = emit; self.log = log; self.random = random; self.keep = keep; self.after = after
        }
    }
    package var environment: Environment
    package var tuning = Tuning.shipped
    package init(environment: Environment) { self.environment = environment }

    private struct Pending {
        package let id: UUID
        package let request: Request
        package let targets: Targets
        package let hold: Double
        package let began: Double
        package let timeout: Double
        package let done: (Outcome) -> Void
        package var latest: Sample?
        package var inRange: (left: Bool, right: Bool, l2: Bool, r2: Bool) = (false, false, false, false)
        /// Report count, and the count at which each trigger last entered the band.
        package var reports = 0
        package var entered: (l2: Int?, r2: Int?) = (nil, nil)
        /// A trigger counts only after it has been seen outside the band: one already held when the request began
        /// must be let go (or pulled further) first, so its entry is a real one.
        package var armed = (l2: false, r2: false)
        package var holdStart: Double?
        package var window: [Sample] = []
        package var cues = 0
    }
    private var pending: Pending?
    /// This request's reports as the controller sent them, for the record of a refused hold (outside `Pending`, so a
    /// report appends in place).
    private var kept: [(t: Double, bytes: [UInt8])] = []
    private var keptTransport = ControllerTransport.usb
    /// After the answer: the parts still held, and since when.
    private struct Held: Equatable {
        package var left: Bool, right: Bool, l2: Bool, r2: Bool
        package var since: Double
        package var any: Bool { left || right || l2 || r2 }
    }
    private var held: Held?
    private var stopObserving: (() -> Void)?, stopTicking: (() -> Void)?, stopTimeout: (() -> Void)?
    private var issued: [UUID: UUID] = [:]
    private var lastTargets: Targets?
    /// The sensor timestamps of recently confirmed holds (check 5).
    private var confirmedHolds: [Set<UInt32>] = []

    private func controllerProblem() -> Unavailable? {
        guard let link = environment.link() else { return .noController }
        if link == .remote { return .remoteOnly }
        if environment.forwarding() { return .forwarding }
        return nil
    }

    /// Two different directions, never the pair the previous request had.
    private func nextTargets() -> Targets {
        let step = 360.0 / Double(tuning.directions)
        while true {
            let left = environment.random(tuning.directions), right = environment.random(tuning.directions)
            let targets = Targets(left: Double(left) * step, right: Double(right) * step)
            if left != right, targets != lastTargets { return targets }
        }
    }

    /// The controller going away, and parts still held after the answer. The time limit is its own timer.
    package func tick() {
        guard pending != nil else {
            if let held, controllerProblem() != nil || environment.now() - held.since >= tuning.releaseLimit { letGo() }
            return
        }
        if controllerProblem() != nil { finish(.cancelled(.controllerLost)) }
    }

    /// One raw report from the App's controller.
    package func receive(_ raw: HIDConnection.RawReport) {
        guard var current = pending else { release(raw); return }
        // 1: only this Mac's own controller, as the HID layer delivered it.
        guard raw.transport == .usb || raw.transport == .bluetooth else {
            finish(.untrusted(.init(check: .source, detail: raw.transport.rawValue))); return
        }
        if environment.forwarding() { finish(.cancelled(.controllerLost)); return }
        guard let state = Self.decode(raw) else { return }
        let sample = Sample(state, host: raw.host)
        keep(raw, began: current.began)
        current.reports += 1
        current.latest = sample
        let was = current.inRange
        if !tuning.leaveBand.contains(sample.l2) { current.armed.l2 = true }
        if !tuning.leaveBand.contains(sample.r2) { current.armed.r2 = true }
        let now = (left: stick(sample.left, current.targets.left, was.left),
                   right: stick(sample.right, current.targets.right, was.right),
                   l2: current.armed.l2 && trigger(sample.l2, was.l2), r2: current.armed.r2 && trigger(sample.r2, was.r2))
        if now.l2, !was.l2 { current.entered.l2 = current.reports }
        if now.r2, !was.r2 { current.entered.r2 = current.reports }
        current.inRange = now
        let all = now.left && now.right && now.l2 && now.r2
        if all {
            if let start = current.holdStart, let previous = current.window.last {
                let step = sample.sensor &- previous.sensor
                if step < UInt32.max / 2, Double(step) / InputReport.timestampHz > tuning.maximumGap {
                    // Reports went missing for longer than a Bluetooth hiccup: the hand was not seen meanwhile, so the
                    // hold starts over from here.
                    if raw.host - start >= tuning.restartCueAfter { environment.emit(Cue.restart.event) }
                    current.holdStart = nil
                }
            }
            if current.holdStart == nil { current.holdStart = raw.host; current.window = []; current.cues = 0 }
            current.window.append(sample)
            let held = raw.host - current.holdStart!
            let step = min(3, Int(held / current.hold * 4))
            if step > current.cues { current.cues = step; environment.emit(Cue.hold(step).event) }
            pending = current
            if held >= current.hold { complete(current) }
            return
        }
        if let start = current.holdStart {
            if raw.host - start >= tuning.restartCueAfter { environment.emit(Cue.restart.event) }
            current.holdStart = nil; current.window = []; current.cues = 0
        }
        pending = current
    }

    private func complete(_ current: Pending) {
        let entries = (l2: current.entered.l2 ?? 0, r2: current.entered.r2 ?? 0)
        if let failure = Checks.evaluate(current.window, entries: entries, confirmed: confirmedHolds, tuning: tuning) {
            finish(.untrusted(failure)); return
        }
        confirmedHolds.append(Set(current.window.map(\.sensor)))
        if confirmedHolds.count > tuning.remembered { confirmedHolds.removeFirst() }
        let proof = Proof(request: current.id, subject: current.request.subject, targets: current.targets, nonce: UUID())
        issued[current.id] = proof.nonce
        finish(.confirmed(proof))
    }

    private func finish(_ outcome: Outcome) {
        guard let current = pending else { return }
        pending = nil
        stopTimeout?(); stopTimeout = nil
        // A report from elsewhere fails check 1 before any is kept: nothing to replay.
        if case .untrusted(let failure) = outcome, !kept.isEmpty {
            environment.keep(.init(failure: failure, transport: keptTransport, targets: current.targets, reports: kept))
        }
        kept = []
        held = current.latest.flatMap { stillHeld($0) }
        if held == nil { letGo() }
        switch outcome {
        case .confirmed: environment.emit(Cue.done.event)
        case .untrusted: environment.emit(Cue.untrusted.event)
        case .cancelled, .unavailable: environment.emit(Cue.cancel.event)
        }
        record(outcome, prompt: current.request.prompt)
        current.done(outcome)
    }
    /// What of the gesture is still held in this sample, or nil when nothing is.
    private func stillHeld(_ sample: Sample) -> Held? {
        func out(_ point: SIMD2<Double>) -> Bool { (point.x * point.x + point.y * point.y).squareRoot() > tuning.releaseStick }
        let parts = Held(left: out(sample.left), right: out(sample.right), l2: sample.l2 > tuning.releaseTrigger,
                         r2: sample.r2 > tuning.releaseTrigger, since: environment.now())
        return parts.any ? parts : nil
    }
    /// A report after the answer: each part let go is handed back; once none is held the tap closes.
    private func release(_ raw: HIDConnection.RawReport) {
        guard var parts = held, let state = Self.decode(raw) else { return }
        let now = stillHeld(Sample(state, host: raw.host))
        parts.left = parts.left && now?.left == true; parts.right = parts.right && now?.right == true
        parts.l2 = parts.l2 && now?.l2 == true; parts.r2 = parts.r2 && now?.r2 == true
        if parts.any { held = parts } else { letGo() }
    }
    private func letGo() {
        held = nil
        stopObserving?(); stopObserving = nil
        stopTicking?(); stopTicking = nil
    }
    /// One report of this request, for the record of a refused hold: USB as its 64 bytes with the id, Bluetooth as the
    /// whole 0x31 packet (the form `record-confirm.swift` writes and the fixture test reads).
    private func keep(_ raw: HIDConnection.RawReport, began: Double) {
        let bytes = raw.transport == .usb ? PadFrame.usbState(raw.report) ?? raw.report.bytes : raw.report.bytes
        kept.append((raw.host - began, bytes)); keptTransport = raw.transport
        if kept.count > 2 * tuning.keptReports { kept.removeFirst(kept.count - tuning.keptReports) }
    }

    private func record(_ outcome: Outcome, prompt: String) {
        history.append((outcome, prompt, environment.now()))
        if history.count > 20 { history.removeFirst() }
        let detail: String
        if case .untrusted(let failure) = outcome { detail = failure.description } else { detail = outcome.reason ?? "" }
        environment.log("物理确认：\(outcome.kind) \(detail)（\(prompt)）")
    }

    // ---- The gesture's geometry ----

    /// Clockwise from straight up, in degrees.
    package static func angle(_ point: SIMD2<Double>) -> Double {
        let degrees = atan2(point.x, point.y) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }
    package static func difference(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
    private func stick(_ point: SIMD2<Double>, _ target: Double, _ was: Bool) -> Bool {
        let magnitude = (point.x * point.x + point.y * point.y).squareRoot()
        let (minimum, tolerance) = was ? (tuning.leaveMagnitude, tuning.leaveTolerance) : (tuning.magnitude, tuning.tolerance)
        return magnitude >= minimum && Self.difference(Self.angle(point), target) <= tolerance
    }
    private func trigger(_ value: Double, _ was: Bool) -> Bool { (was ? tuning.leaveBand : tuning.band).contains(value) }

    /// A report as the App's controller sent it, decoded the way `PadFrame` does (USB 0x01, or Bluetooth 0x31 with its
    /// checksum); nil for anything else.
    package static func decode(_ raw: HIDConnection.RawReport) -> InputState? {
        let report = raw.report
        guard report.result == 0, report.type == .input,
              let bytes = raw.transport == .usb ? PadFrame.usbState(report) : PadFrame.bluetoothState(report),
              bytes[8] & 15 <= 8 else { return nil }
        return InputReport.parse(bytes)
    }
}
