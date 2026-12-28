// GO-6: one drag, performed. The pointer goes to the source and presses, waits
// `pressHold`, walks to the target along a smoothstep curve at 120 steps a second, waits `arriveHold` on the target and
// lets go; then the pointer goes back to where the person left it. Every event goes through `Desktop` and the Agent's
// keyboard, signed `.agent` (`PickDragPointer.live`, state/adapters/input/PickDragPointer.swift); nothing here builds an
// event of its own.
//
// Cancelled (the person used the mouse or keyboard, the front app changed, ○, a takeover, a locked screen): Esc while
// still held, back to the source, let go there. Never let go part way; no drop cue, the break instead.
import Foundation
import DSConfig
import DSBase
import DSProtocol
import DSRuntime
import PAL

/// The numbers of a drag: its length in time, the curve, where the friction grains fall. Pure, for the tests.
package enum PickDragMotion {
    /// Moves per second while dragging.
    package static let stepsPerSecond = 120.0
    /// Held on the source before moving (many apps want a press held a moment before they call it a drag).
    package static let pressHold = 0.1
    /// Held on the target before letting go (a drop area lights up, a list makes room).
    package static let arriveHold = 0.15
    /// A friction grain every this many points travelled, so a faster drag has closer grains.
    package static let grainSpacing = 20.0
    /// Grains are at least this many steps apart (one coil voice at a time) and at most this many (it never goes quiet).
    package static let grainMinSteps = 2
    package static let grainMaxSteps = 18

    /// How long the move takes: distance ÷ speed, clamped to the speed's shortest and longest (never instant).
    package static func seconds(from: CGPoint, to: CGPoint, speed: GoDragSpeed) -> Double {
        speed.seconds(distance: hypot(to.x - from.x, to.y - from.y))
    }

    /// 3t² − 2t³: starts slow, fastest in the middle, slows before arriving; 0 and 1 at the ends.
    package static func smoothstep(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x * x * (3 - 2 * x)
    }

    /// The pointer's positions, one per step after the press; the last is `to`.
    package static func path(from: CGPoint, to: CGPoint, seconds: Double) -> [CGPoint] {
        let steps = max(1, Int((seconds * stepsPerSecond).rounded()))
        return (1...steps).map { i in
            let s = smoothstep(Double(i) / Double(steps))
            return CGPoint(x: from.x + (to.x - from.x) * s, y: from.y + (to.y - from.y) * s)
        }
    }

    /// The steps (indices into `path`) a friction grain plays on.
    package static func grainSteps(_ path: [CGPoint], from: CGPoint) -> [Int] {
        var out: [Int] = []
        var travelled = 0.0, last = from, since = grainMinSteps
        for (i, point) in path.enumerated() {
            travelled += hypot(point.x - last.x, point.y - last.y)
            last = point
            since += 1
            if since >= grainMinSteps, travelled >= grainSpacing || since >= grainMaxSteps {
                out.append(i)
                travelled = 0
                since = 0
            }
        }
        return out
    }
}

/// One drag in progress. It answers once: nil when it was dropped on the target, the stop when it was cancelled.
package final class PickDrag {
    package let service: AgentPickService
    package let proof: Announced
    package let from: CGPoint
    package let to: CGPoint
    package let path: [CGPoint]
    package let grains: Set<Int>
    package let panFrom: Double
    package let panTo: Double
    /// The app the drag belongs to: another app in front cancels it.
    package let pid: ProcessID
    /// A stop asked for by the run (○), read at every step.
    package let stopAsked: () -> (code: String, reason: String)?
    package let done: (CLIPickListError?) -> Void

    private var pointer: PickDragPointer { service.dragPointer }
    private var back = CGPoint.zero
    private var startedAt = Date.distantPast
    private(set) var pressed = false
    private(set) var finished = false

    package init(service: AgentPickService, proof: Announced, from: CGPoint, to: CGPoint, speed: GoDragSpeed, pid: ProcessID,
         panFrom: Double, panTo: Double, stopAsked: @escaping () -> (code: String, reason: String)?,
         done: @escaping (CLIPickListError?) -> Void) {
        self.service = service; self.proof = proof; self.from = from; self.to = to; self.pid = pid
        self.panFrom = panFrom; self.panTo = panTo; self.stopAsked = stopAsked; self.done = done
        path = PickDragMotion.path(from: from, to: to, seconds: PickDragMotion.seconds(from: from, to: to, speed: speed))
        grains = Set(PickDragMotion.grainSteps(path, from: from))
    }

    package func start() {
        guard proof.token == service.active?.token else { return }
        service.active?.onInterrupt = { [self] code, reason in cancel(code: code, reason: reason) }
        if let stop = interruption() { end(CLIPickListError(code: stop.code, reason: stop.reason)); return }
        startedAt = service.now()
        service.runningDrag = self
        back = pointer.cursor()
        pointer.move(from)
        pointer.button(true, from)
        pressed = true
        service.cue(.dragGrab, panFrom)
        service.after(PickDragMotion.pressHold) { [self] in step(0) }
    }

    private func step(_ index: Int) {
        guard !finished else { return }
        if let stop = interruption() { cancel(code: stop.code, reason: stop.reason); return }
        guard index < path.count else {
            service.after(PickDragMotion.arriveHold) { [self] in land() }
            return
        }
        pointer.move(path[index])
        if grains.contains(index) {
            let progress = PickDragMotion.smoothstep(Double(index + 1) / Double(path.count))
            service.cue(.dragGrain, panFrom + (panTo - panFrom) * progress)
        }
        service.after(1 / PickDragMotion.stepsPerSecond) { [self] in step(index + 1) }
    }

    private func land() {
        guard !finished else { return }
        if let stop = interruption() { cancel(code: stop.code, reason: stop.reason); return }
        pointer.button(false, to)
        pressed = false
        service.cue(.dragDrop, panTo)
        pointer.warp(back)
        end(nil)
    }

    /// Esc while still held, back to the source, let go there, the pointer back where the person left it.
    package func cancel(code: String, reason: String) {
        guard !finished else { return }
        guard pressed else { end(CLIPickListError(code: code, reason: reason)); return }
        pointer.escape()
        pointer.move(from)
        pointer.button(false, from)
        pressed = false
        service.cue(.dragBreak, panFrom)
        pointer.warp(back)
        end(CLIPickListError(code: code, reason: AgentPickService.cliMsg("cli.go.err.dragCancelled.error", ["reason": reason])))
    }

    private func end(_ failure: CLIPickListError?) {
        finished = true
        if service.runningDrag === self { service.runningDrag = nil }
        if service.active?.token == proof.token { service.active?.onInterrupt = nil }
        done(failure)
    }

    /// What stops it now: ○, the person's own mouse or keyboard since it started, another app in front.
    private func interruption() -> (code: String, reason: String)? {
        if let stop = stopAsked() { return stop }
        if let session = service.active, session.token == proof.token, let stop = session.stop { return stop }
        if pressed, let last = service.person.lastInput, last > startedAt {
            return ("CHANGED_BY_PERSON", AgentPickService.cliMsg("cli.go.drag.personInput.label"))
        }
        guard let front = service.frontmost(), front.pid == pid else {
            let app = service.frontmost().map(service.displayName) ?? AgentPickService.cliMsg("cli.pick.appUnnamed.label")
            return ("CHANGED_BY_PERSON", AgentPickService.cliMsg("cli.go.drag.appChanged.label", ["app": app]))
        }
        return nil
    }
}
