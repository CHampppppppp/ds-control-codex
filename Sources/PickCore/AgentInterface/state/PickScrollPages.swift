// PICK-EGO state: one announced scroll, page by page in small steps ("咯噔噔噔"): a ratchet cue per page, the steps,
// a settle, one read back, and the reply that says how far it really moved (or that it hit the edge).
// F1: a stop (takeover, stillness, cancel, the person still working or having changed the screen while a page waited)
// or a failed step after steps were sent answers with the pages already
// scrolled, never "No action taken". F2: a read back that failed says so; the edge is judged only on a real read back,
// and native movement is measured from the elements' rects (or said to be not measured).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class PickScrollPages {
    package typealias LoadedSnapshot = AgentPickService.LoadedSnapshot

    package let service: AgentPickService
    package let proof: Announced
    package let token: Int
    package let tier: AgentTier
    package let snapshot: LoadedSnapshot
    package let request: CLIPickScrollRequest
    package let done: (CLIPickOutcome) -> Void
    package let totalPages: Int
    package let stepsPerPage: Int
    /// One page's movement, and one step's.
    package let page: Vector
    package let step: Vector
    package let pan: Double
    /// `--in`: the scroll area (or element) whose box scrolls, highlighted instead of the screen; nil: the page.
    package let area: AgentPickService.TargetEntry?

    /// Web: what the page said it moved, step by step.
    package var moved = Vector.zero
    package var notes: [String] = []
    package var stepsSent = 0
    /// A web step's request is out and not answered yet.
    package var inFlight = false
    package var stop: (code: String, reason: String)?
    package var answered = false

    package var isWeb: Bool { snapshot.source == "web" }
    package var isCurrent: Bool { service.active?.token == token }
    package var pagesDone: Int { stepsSent / stepsPerPage }

    package init(service: AgentPickService, proof: Announced, token: Int, tier: AgentTier, snapshot: LoadedSnapshot,
         request: CLIPickScrollRequest, done: @escaping (CLIPickOutcome) -> Void) {
        self.service = service; self.proof = proof; self.token = token; self.tier = tier; self.snapshot = snapshot
        self.request = request; self.done = done
        totalPages = max(1, request.pages)
        stepsPerPage = max(1, service.timing.scrollStepsPerPage)
        area = service.scrollArea(for: request, in: snapshot)
        // A page is the box's own height (or width): an area pages by its size, the page by the window's.
        let fraction = service.timing.scrollPageFraction
        let box = area.map { CGSize(width: $0.rect.width, height: $0.rect.height) } ?? snapshot.window.size
        let floor = area == nil ? 120.0 : 24.0
        let w = max(floor, Double(box.width) * fraction), h = max(floor, Double(box.height) * fraction)
        switch request.direction {
        case "up": page = Vector(dx: 0, dy: -h)
        case "left": page = Vector(dx: -w, dy: 0)
        case "right": page = Vector(dx: w, dy: 0)
        default: page = Vector(dx: 0, dy: h)
        }
        step = Vector(dx: (page.dx / Double(stepsPerPage)).rounded(), dy: (page.dy / Double(stepsPerPage)).rounded())
        pan = service.panForScroll(request.direction)
    }

    package func start() {
        service.active?.onInterrupt = { [self] code, reason in interrupted(code: code, reason: reason) }
        run(page: 0, step: 0)
    }

    package func run(page pageIdx: Int, step stepIdx: Int) {
        guard !answered, stop == nil, isCurrent else { return }
        guard stepIdx == 0 else { send(page: pageIdx, step: stepIdx); return }
        guard pageIdx > 0 else { startPage(0); return }
        // Between pages too: the next page waits while the person works (and is checked again after a wait).
        service.releaseScroll(token: token, snapshot: snapshot, area: area, refuse: { [self] err in
            interrupted(code: err.code, reason: err.reason)
        }) { [self] in
            guard !answered, stop == nil, isCurrent else { return }
            startPage(pageIdx)
        }
    }

    /// The 5-detent ratchet cue ("咯-噔-噔-噔-噔") at the start of each page, then its first step.
    package func startPage(_ pageIdx: Int) {
        service.cue(.scroll, pan)
        send(page: pageIdx, step: 0)
    }

    package func send(page pageIdx: Int, step stepIdx: Int) {
        inFlight = true
        service.scrollStep(proof, snapshot: snapshot, dx: step.dx, dy: step.dy, area: area) { [self] result in
            inFlight = false
            guard !answered else { return }
            switch result {
            case .failure(let err):
                if stop == nil { stop = (err.code, err.reason) }
                stepFailed()
            case .success(let got):
                stepsSent += 1
                // Native steps are sent, not measured: their movement comes from the read back.
                if let got {
                    moved.dx += got.dx
                    moved.dy += got.dy
                    if let note = got.fallback, !notes.contains(note) { notes.append(note) }
                }
                if stop != nil { answerStopped() } else { next(after: pageIdx, stepIdx) }
            }
        }
    }

    package func next(after pageIdx: Int, _ stepIdx: Int) {
        guard !answered, stop == nil, isCurrent else { return }
        let interval = service.timing.scrollStepInterval
        if stepIdx + 1 < stepsPerPage {
            if interval <= 0 { run(page: pageIdx, step: stepIdx + 1) } else { service.after(interval) { [self] in run(page: pageIdx, step: stepIdx + 1) } }
        } else if pageIdx + 1 < totalPages {
            service.after(max(0.06, interval * 1.5)) { [self] in run(page: pageIdx + 1, step: 0) }
        } else {
            let settle = max(0, service.timing.scrollSettleDelay)
            if settle <= 0 { readBack() } else { service.after(settle) { [self] in readBack() } }
        }
    }

    // MARK: Stopping (F1)

    /// A takeover, stillness stop, cancel, or a page held for the person that was handed back. Nothing sent yet: a refusal. A web step out: its
    /// answer comes first (it may have scrolled). Otherwise: the pages already scrolled.
    package func interrupted(code: String, reason: String) {
        guard !answered, stop == nil else { return }
        stop = (code, reason)
        if let current = service.active, current.token == token {
            service.clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
        }
        if inFlight { return }
        if stepsSent == 0 { refuse(code: code, reason: reason) } else { answerStopped() }
    }

    /// A web step failed: before any step moved the page it is a refusal; after, it reports the pages scrolled.
    package func stepFailed() {
        guard let stop else { return }
        if stepsSent == 0 { refuse(code: stop.code, reason: stop.reason) } else { answerStopped() }
    }

    package func refuse(code: String, reason: String) {
        answered = true
        service.recordScrollDiagnostic(snapshot: snapshot, tier: tier, request: request, outcome: code)
        if isCurrent { service.finishActive(.refused(code: code, reason: reason, otherElement: nil)) } else { done(.refused(code: code, reason: reason, otherElement: nil)) }
    }

    package func answerStopped() {
        guard !answered, let stop else { return }
        answered = true
        if let current = service.active, current.token == token {
            service.clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
            service.active = nil
        }
        service.recordScrollDiagnostic(snapshot: snapshot, tier: tier, request: request, outcome: "scrolled-stopped:\(stop.code)")
        done(.scrolledInterrupted(CLIPickScrollReport(
            tier: tier, direction: request.direction, pagesAsked: totalPages, pagesDone: pagesDone,
            dx: isWeb ? moved.dx.rounded() : nil, dy: isWeb ? moved.dy.rounded() : nil,
            stoppedBy: stop.reason, stopCode: stop.code)))
    }

    // MARK: Read back (F2)

    package func readBack() {
        guard !answered, stop == nil, let current = service.active, current.token == token else { return }
        if tier == .direct { service.clearActiveVisuals(snapshot: snapshot, kind: current.kind) }
        guard let front = service.frontmost(), front.pid == snapshot.pid, front.bundle == snapshot.bundle else {
            notReadBack(AgentPickService.cliMsg("cli.pick.err.appChangedScroll.error"))
            return
        }
        service.captureFresh(front: front, forceRefresh: true) { [self] refreshed in
            guard !answered, isCurrent else { return }
            switch refreshed {
            case .success(var snap):
                snap.readNotes.insert(contentsOf: notes, at: 0)
                reply(snap)
            case .failure(let err):
                service.log(L10n.t("pick.log.scrollReadBackFailed.status", ["error": err.reason]))
                notReadBack(err.reason)
            }
        }
    }

    /// Scrolled, but the read after it failed: no edge judged, no edge cue; native movement not measured.
    package func notReadBack(_ reason: String) {
        answered = true
        service.active = nil
        service.recordScrollDiagnostic(snapshot: snapshot, tier: tier, request: request, outcome: "scrolled-unread")
        done(.scrolledInterrupted(CLIPickScrollReport(
            tier: tier, direction: request.direction, pagesAsked: totalPages, pagesDone: pagesDone,
            dx: isWeb ? moved.dx.rounded() : nil, dy: isWeb ? moved.dy.rounded() : nil, readBackFailure: reason)))
    }

    /// Read back: web says how far the page moved; native measures it from the elements both reads share.
    package func reply(_ after: CLIPickSnapshot) {
        answered = true
        service.active = nil
        var measured: Vector? = isWeb ? moved : Self.measuredShift(before: snapshot.entries, after: service.cached?.entries ?? [])
        // Everything that moved went out of sight and only the toolbar is in both reads: the scroll bar says it did move.
        if measured == .zero, let before = snapshot.scroll?.verticalFraction, let now = after.scroll?.verticalFraction, abs(before - now) > 0.0005 { measured = nil }
        guard let measured else {
            service.recordScrollDiagnostic(snapshot: snapshot, tier: tier, request: request, outcome: "scrolled-unmeasured")
            done(.scrolledInterrupted(CLIPickScrollReport(
                tier: tier, direction: request.direction, pagesAsked: totalPages, pagesDone: pagesDone, dx: nil, dy: nil, snapshot: after)))
            return
        }
        let atEdge = abs(measured.dx) < 1 && abs(measured.dy) < 1
        if atEdge { service.emitWebCue(.edge, pan) }
        service.recordScrollDiagnostic(snapshot: snapshot, tier: tier, request: request, outcome: atEdge ? "scrolled-edge" : "scrolled")
        done(.scrolled(tier: tier, direction: request.direction, pages: totalPages, dx: measured.dx.rounded(),
                       dy: measured.dy.rounded(), atEdge: atEdge, snapshot: after))
    }

    /// How far native content moved (the web layer's signs: +dy shows what is further down), from the elements the
    /// two reads share by AX identity: the shift most of the moved ones agree on; zero when none moved; nil when the
    /// reads share no element (not measured).
    package static func measuredShift(before: [AgentPickService.TargetEntry], after: [AgentPickService.TargetEntry]) -> Vector? {
        var shifts: [Vector] = []
        for old in before {
            guard let id = old.axIdentity, let new = after.first(where: { $0.axIdentity == id }) else { continue }
            shifts.append(Vector(dx: (old.rect.left - new.rect.left).rounded(), dy: (old.rect.top - new.rect.top).rounded()))
        }
        guard !shifts.isEmpty else { return nil }
        let moved = shifts.filter { abs($0.dx) >= 1 || abs($0.dy) >= 1 }
        guard !moved.isEmpty else { return .zero }
        let counts = Dictionary(grouping: moved, by: { "\($0.dx),\($0.dy)" })
        return counts.max { $0.value.count < $1.value.count }?.value.first
    }
}

extension AgentPickService {
    // MARK: Tactile Multi-Step Page Scrolling ("咯噔噔噔")

    /// `--in <id>`: the scroll area, or else the listed element, the id names in `snapshot`, as the entry the
    /// announcement highlights, the hold checks again and the steps scroll in. Nil without `--in` or for an unknown id.
    package func scrollArea(for request: CLIPickScrollRequest, in snapshot: LoadedSnapshot) -> TargetEntry? {
        guard let id = request.within else { return nil }
        if let area = snapshot.scrollAreas.first(where: { $0.id == id }), area.rect.count == 4 {
            let r = area.rect
            let position = CLIPickElement.position(midX: r[0] + r[2] / 2, midY: r[1] + r[3] / 2,
                                                   windowX: Double(snapshot.window.minX), windowY: Double(snapshot.window.minY),
                                                   windowWidth: Double(snapshot.window.width), windowHeight: Double(snapshot.window.height))
            let cli = CLIPickElement(id: id, kind: "other", label: area.label, position: position, rect: r, actions: [])
            return TargetEntry(cli: cli, rect: PickRect(left: r[0], top: r[1], width: r[2], height: r[3]), axIdentity: nil)
        }
        return snapshot.entries.first { $0.cli.id == id }
    }

    /// `--in` naming nothing the Agent was shown: refused before anything is announced.
    package static func unknownScrollArea(_ id: String) -> CLIPickOutcome {
        .refused(code: "UNKNOWN_SCROLL_AREA", reason: cliMsg("cli.pick.unknownScrollArea.error", ["id": id]), otherElement: nil)
    }

    /// Takes the announcement's proof: nothing scrolls that was not announced first.
    package func performScrollPages(_ proof: Announced, token: Int, tier: AgentTier, snapshot: LoadedSnapshot,
                            request: CLIPickScrollRequest, done: @escaping (CLIPickOutcome) -> Void) {
        PickScrollPages(service: self, proof: proof, token: token, tier: tier, snapshot: snapshot, request: request, done: done)
            .start()
    }
}
