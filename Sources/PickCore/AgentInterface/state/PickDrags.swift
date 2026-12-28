// GO-6 state: a `dsctl go` drag (`d SRC DST|+DX,DY [speed]`) goes the way every changing step goes: the tier, the
// announcement with its cue, the reaction time (`direct`) or the person's ✕ (`confirm`, `guide`), the hold while the
// person works, then the drag itself (state/PickDrag.swift) and a reply. `confirm` shows the source and the target
// together, an arrow between them: the only step that shows two boxes, because a drag is a pair.
//
// Where it presses and lets go: an app element's centre (its AX frame, global points); a page element's real-click point,
// which the extension turns into a screen point (`element.locate`), the same as a click. Never the page's own drag events.
import Foundation
import DSConfig
import DSBase
import DSProtocol
import DSRuntime
import PAL

/// One drag as asked: the source, the target element or an offset from the source's centre, the speed.
package struct PickDragPlan {
    package var source: AgentPickService.TargetEntry
    /// Nil: `offset` from the source's centre.
    package var target: AgentPickService.TargetEntry?
    package var offset: Vector = .zero
    package var speed: GoDragSpeed
    package var why: String?
    /// A stop the run asked for (○), read at every step of the drag.
    package var stopAsked: () -> (code: String, reason: String)? = { nil }

    /// Where it lets go on an app's screen: the target's centre, or the source's centre moved by the offset.
    package func appPoints() -> (from: CGPoint, to: CGPoint) {
        let from = Self.centre(source.rect)
        guard let target else { return (from, CGPoint(x: from.x + offset.dx, y: from.y + offset.dy)) }
        return (from, Self.centre(target.rect))
    }

    package static func centre(_ rect: PickRect) -> CGPoint { CGPoint(x: rect.left + rect.width / 2, y: rect.top + rect.height / 2) }
}

extension AgentPickService {
    // MARK: The tier's session

    package func beginDrag(token: Int, plan: PickDragPlan, against snapshot: LoadedSnapshot,
                   stepProgress: (step: Int, total: Int)? = nil, directLeadOverride: Double? = nil,
                   onProgress: ((String) -> Void)? = nil, done: @escaping (CLIPickOutcome) -> Void) {
        let tier = permissions.resolve(bundle: snapshot.bundle, domain: snapshot.domain).effective
        let why = plan.why?.trimmingCharacters(in: .whitespacesAndNewlines)
        if tier == .guide, (why ?? "").isEmpty { finishPreparing(token: token, outcome: Self.needsWhy()); return }
        if controllerVerdict(snapshot) == .away {
            let err = PickPreflight.controllerAway()
            finishPreparing(token: token, outcome: .refused(code: err.code, reason: err.reason, otherElement: nil))
            return
        }
        if snapshot.source != "web", let off = offScreen(plan.appPoints().to) {
            finishPreparing(token: token, outcome: .refused(code: off.code, reason: off.reason, otherElement: nil))
            return
        }
        switch tier {
        case .direct:
            active = ActiveSession(token: token, snapshot: snapshot, tier: .direct, kind: .dragPending(plan: plan),
                                   noRefresh: true, stepProgress: stepProgress, directLeadOverride: directLeadOverride,
                                   onProgress: onProgress, done: done)
            if Self.takeoverChord.isSubset(of: lastButtons) {
                cue(.takeover, 0)
                recordDragDiagnostic(snapshot: snapshot, tier: .direct, plan: plan, outcome: "takeover")
                finishPreparing(token: token, outcome: .refused(code: "TAKEOVER", reason: Self.cliMsg("cli.pick.err.takeover.error"), otherElement: nil))
                return
            }
            let lead = directLeadOverride ?? timing.directLead
            showDrag(token: token, snapshot: snapshot, plan: plan, asks: nil, cue: (.act, panForEntry(plan.source, in: snapshot))) { [self] proof in
                let go = { [self] in
                    // The plan as it is now: a window that moved meanwhile moved its points too (dragRefresh).
                    guard let session = active, session.token == token, case let .dragPending(current) = session.kind else { return }
                    releaseDrag(session, proof, plan: current, tier: .direct)
                }
                if lead <= 0 { go() } else { after(lead) { go() } }
            }
        case .confirm, .guide:
            let guide = tier == .guide
            active = ActiveSession(token: token, snapshot: snapshot, tier: tier, kind: .confirmDrag(plan: plan, guide: guide),
                                   noRefresh: true, stepProgress: stepProgress, onProgress: onProgress, done: done)
            showDrag(token: token, snapshot: snapshot, plan: plan, asks: guide, stepProgress: stepProgress,
                     cue: (.ask, panForEntry(plan.source, in: snapshot)))
            emitWaitProgress(onProgress, kind: guide ? "guide" : "confirm", snapshot: snapshot, stepProgress: stepProgress)
            if guide, speechEnabled() { speech.speak(why ?? "", language: uiLanguage()) }
            scheduleTimeout(token: token)
            startAskReminderLoop(token: token)
        }
    }

    /// The person approved (✕): the approve cue, then the same hold and drag as `direct`.
    package func approveDrag(_ session: ActiveSession, plan: PickDragPlan) {
        guard let tier = session.tier, let proof = requireAnnounced(session) else { return }
        clearActiveVisuals(snapshot: session.snapshot, kind: session.kind)
        cue(.approve, panForEntry(plan.source, in: session.snapshot))
        active?.kind = .preparing
        releaseDrag(session, proof, plan: plan, tier: tier)
    }

    /// Held while the person works (PickRelease), checked again after a wait, then dragged.
    private func releaseDrag(_ session: ActiveSession, _ proof: Announced, plan: PickDragPlan, tier: AgentTier) {
        releaseScroll(token: session.token, snapshot: session.snapshot, area: plan.source, refuse: { [self] err in
            recordDragDiagnostic(snapshot: session.snapshot, tier: tier, plan: plan, outcome: err.code)
            finishActive(.refused(code: err.code, reason: err.reason, otherElement: nil))
        }) { [self] in
            guard active?.token == session.token else { return }
            performDrag(proof, token: session.token, tier: tier, snapshot: session.snapshot, plan: plan)
        }
    }

    // MARK: Performing

    package func performDrag(_ proof: Announced, token: Int, tier: AgentTier, snapshot: LoadedSnapshot, plan: PickDragPlan) {
        guard let session = active, session.token == token, proof.token == token else { return }
        active?.kind = .executing
        let refuse = { [self] (err: CLIPickListError) in
            guard let current = active, current.token == token else { return }
            recordDragDiagnostic(snapshot: snapshot, tier: tier, plan: plan, outcome: err.code)
            finishActive(.refused(code: err.code, reason: err.reason, otherElement: nil))
        }
        dragPoints(plan, snapshot: snapshot) { [self] points in
            guard let current = active, current.token == token else { return }
            if let stop = current.stop { refuse(CLIPickListError(code: stop.code, reason: stop.reason)); return }
            switch points {
            case .failure(let err):
                refuse(err)
            case .success(let (from, to)):
                if let off = offScreen(to) { refuse(off); return }
                PickDrag(service: self, proof: proof, from: from, to: to, speed: plan.speed, pid: snapshot.pid,
                         panFrom: panOf(point: from, in: snapshot.window), panTo: panOf(point: to, in: snapshot.window),
                         stopAsked: plan.stopAsked) { [self] failure in
                    dragEnded(token: token, tier: tier, snapshot: snapshot, plan: plan, failure: failure, done: session.done)
                }.start()
            }
        }
    }

    private func dragEnded(token: Int, tier: AgentTier, snapshot: LoadedSnapshot, plan: PickDragPlan, failure: CLIPickListError?,
                           done: ((CLIPickOutcome) -> Void)?) {
        if let current = active, current.token == token {
            clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
            active = nil
        }
        recordDragDiagnostic(snapshot: snapshot, tier: tier, plan: plan, outcome: failure?.code ?? "dragged")
        if let failure {
            done?(.refused(code: failure.code, reason: failure.reason, otherElement: nil))
            return
        }
        deliverActWithDelta(before: snapshot, noRefresh: true, build: { delta in
            .acted(tier: tier, element: plan.source.cli, action: "drag", fallback: false, focused: false, delta: delta)
        }, done: done)
    }

    /// Where the drag presses and lets go, as screen points.
    package func dragPoints(_ plan: PickDragPlan, snapshot: LoadedSnapshot, _ done: @escaping (Result<(CGPoint, CGPoint), CLIPickListError>) -> Void) {
        guard snapshot.source == "web" else { done(.success(plan.appPoints())); return }
        guard let page = webPage(for: snapshot) else {
            done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.noFront.error"))))
            return
        }
        webPoint(page, plan.source) { [self] from in
            guard case .success(let start) = from else { done(from.map { ($0, $0) }); return }
            guard let target = plan.target else {
                done(.success((start, CGPoint(x: start.x + plan.offset.dx, y: start.y + plan.offset.dy))))
                return
            }
            webPoint(page, target) { to in done(to.map { (start, $0) }) }
        }
    }

    /// A page element's screen point, from the extension (the same point a real click uses).
    private func webPoint(_ page: PickWebPage, _ entry: TargetEntry, _ done: @escaping (Result<CGPoint, CLIPickListError>) -> Void) {
        page.act("element.locate", ["id": entry.cli.id], element: entry.cli, fallbackKey: "cli.pick.err.webActFailed.error") { [self] reply in
            onMain {
                switch reply {
                case .failure(let err): done(.failure(err))
                case .success(let dict):
                    guard let point = PickWebActivation(dict).realClick else {
                        done(.failure(CLIPickListError(code: "NOT_PICKABLE",
                                                       reason: Self.cliMsg("cli.pick.err.webNoClickPoint.error", ["id": entry.cli.id]))))
                        return
                    }
                    done(.success(point))
                }
            }
        }
    }

    /// A drop point on no screen is refused before anything is pressed.
    package func offScreen(_ point: CGPoint) -> CLIPickListError? {
        let all = screens()
        guard !all.isEmpty, !all.contains(where: { $0.contains(point) }) else { return nil }
        return CLIPickListError(code: "BAD_VALUE", reason: Self.cliMsg("cli.go.err.dragOffScreen.error",
                                                                      ["x": Int(point.x.rounded()), "y": Int(point.y.rounded())]))
    }

    package func panOf(point: CGPoint, in window: CGRect) -> Double {
        panOf(PickRect(left: point.x, top: point.y, width: 0, height: 0), in: window)
    }

    package func recordDragDiagnostic(snapshot: LoadedSnapshot, tier: AgentTier, plan: PickDragPlan, outcome: String) {
        recordDiagnostic(snapshot: snapshot, tier: tier, action: "drag", element: plan.source.cli, outcome: outcome)
    }

    /// The app's window moved or changed while the drag waits: the source and the target found again and drawn where
    /// they are now; either one gone refuses it.
    package func dragRefresh(_ session: ActiveSession, updated: LoadedSnapshot) {
        func find(_ entry: TargetEntry) -> TargetEntry? {
            updated.entries.first { ($0.axIdentity != nil && $0.axIdentity == entry.axIdentity) || $0.cli.id == entry.cli.id }
        }
        let (plan, guide): (PickDragPlan, Bool?)
        switch session.kind {
        case let .dragPending(p): (plan, guide) = (p, nil)
        case let .confirmDrag(p, g): (plan, guide) = (p, g)
        default: return
        }
        var moved = plan
        guard let source = find(plan.source) else {
            finishActive(.refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.elementGoneConfirm.error"), otherElement: nil))
            return
        }
        moved.source = source
        if let target = plan.target {
            guard let found = find(target) else {
                finishActive(.refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.elementGoneConfirm.error"), otherElement: nil))
                return
            }
            moved.target = found
        }
        active?.snapshot = updated
        active?.kind = guide.map { .confirmDrag(plan: moved, guide: $0) } ?? .dragPending(plan: moved)
        showDrag(token: session.token, snapshot: updated, plan: moved, asks: guide, stepProgress: session.stepProgress)
    }

    // MARK: What the person sees

    /// The header's step line: from which element to which (or how far).
    package static func dragStep(_ plan: PickDragPlan) -> PickStepFact {
        let to = plan.target.map(\.cli.label) ?? "+\(Int(plan.offset.dx)),\(Int(plan.offset.dy))"
        return .drag(from: plan.source.cli.label, to: to)
    }

    /// The target's box for the highlight: the element, or a small square around the point an offset lands on.
    package static func dragTargetRect(_ plan: PickDragPlan) -> PickRect {
        if let target = plan.target { return target.rect }
        let to = plan.appPoints().to
        return PickRect(left: to.x - 12, top: to.y - 12, width: 24, height: 24)
    }

    /// `direct` (`asks` nil): the source, the target and the arrow, no question. `confirm` / `guide`: the same, with the
    /// bar asking (✕ lets it go).
    package func showDrag(token: Int, snapshot: LoadedSnapshot, plan: PickDragPlan, asks guide: Bool?,
                  stepProgress: (step: Int, total: Int)? = nil, cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil) {
        let summary = PickStepLine.of(Self.dragStep(plan))
        let body = plan.why.flatMap { $0.isEmpty ? nil : "\(summary)\n\($0)" } ?? summary
        let color = highlightColor()
        var web: [String: Any] = [
            "keepGeneration": true, "onlyIds": [plan.source.cli.id] + (plan.target.map { [$0.cli.id] } ?? []),
            "selectedId": plan.source.cli.id, "candidates": plan.target.map { [$0.cli.id] } ?? [String](),
            "arrow": plan.target.map { ["from": plan.source.cli.id, "to": $0.cli.id] as [String: Any] }
                ?? ["from": plan.source.cli.id, "dx": plan.offset.dx, "dy": plan.offset.dy],
            "color": color,
        ]
        var bar: PickBar?, bubble: PickBubble?
        if let guide {
            let title = Self.bubbleTitle(guide: guide)
            web["bubble"] = ["title": title, "text": body, "targetId": plan.source.cli.id]
            bubble = PickBubble(title: title, text: body, target: plan.source.rect, pulse: true)
            let (approveKey, denyKey) = choiceKeyIds()
            let barTitle = titled(L10n.t(guide ? "app.agentPick.bar.guide.title" : "app.agentPick.bar.confirm.title"), stepProgress: stepProgress)
            let approveWord = L10n.t("app.agentPick.bar.approve.action")
            let denyWord = L10n.t(guide ? "app.agentPick.bar.exit.action" : "app.agentPick.bar.deny.action")
            web["bar"] = ["title": barTitle, "hints": [[approveKey, approveWord], [denyKey, denyWord]], "label": summary]
            web["pulse"] = true
            bar = PickBar(title: barTitle, hints: [.init(role: .confirm, word: approveWord), .init(role: .back, word: denyWord)],
                          label: summary, anchor: snapshot.window, swapConfirm: swapConfirm())
        } else {
            web["hideBar"] = true
        }
        let asks = guide != nil
        let points = plan.appPoints()
        let arrow = PickArrow(from: points.from, to: points.to)
        let source = plan.source.rect, target = Self.dragTargetRect(plan)
        let what = PickAnnouncement(token: token, kind: .act, pid: snapshot.pid, source: snapshot.source, target: plan.source.rect,
                                    asks: asks, step: Self.dragStep(plan), why: plan.why, other: target)
        announce(what, snapshot: snapshot, cue: cue, web: web,
                 native: { [bar, bubble] in $0.show([source], selected: 0, color: color, bar: bar, bubble: bubble, candidates: [target], pulse: asks, arrow: arrow) },
                 settleAnnouncement(token, then: then))
    }
}

// MARK: `dsctl go` `d` (the run's entry; the run itself is state/PickScriptRun.swift)

extension PickScriptRun {
    /// `d SRC DST|+DX,DY [speed]`: both ends found like any `go` target, then the drag as one step of the single path.
    package func drag(_ step: CLIPickRunStep, source: GoTarget, end: GoDragEnd, speed: GoDragSpeed) {
        withTarget(source, step: step) { [self] sourceId, snapshot in
            guard let from = entry(sourceId, in: snapshot, step: step) else { return }
            switch end {
            case let .offset(dx, dy):
                beginDrag(step, PickDragPlan(source: from, target: nil, offset: Vector(dx: Double(dx), dy: Double(dy)), speed: speed), snapshot)
            case .target(let target):
                withTarget(target, step: step) { [self] targetId, snapshot in
                    guard let to = entry(targetId, in: snapshot, step: step) else { return }
                    // A name read the screen again: the source as that read has it.
                    let source = snapshot.entries.first { $0.cli.id == from.cli.id } ?? from
                    beginDrag(step, PickDragPlan(source: source, target: to, speed: speed), snapshot)
                }
            }
        }
    }

    private func entry(_ id: String, in snapshot: LoadedSnapshot, step: CLIPickRunStep) -> TargetEntry? {
        if let found = snapshot.entries.first(where: { $0.cli.id == id }) { return found }
        fail(step, "STALE_ELEMENT", AgentPickService.cliMsg("cli.pick.err.elementStaleGen.error", ["id": id]))
        return nil
    }

    private func beginDrag(_ step: CLIPickRunStep, _ plan: PickDragPlan, _ snapshot: LoadedSnapshot) {
        var plan = plan
        plan.why = why(step)
        // ○ during the drag: the run's stop is read at every step, and the drag is cancelled there.
        plan.stopAsked = { [weak self] in self?.pendingStop }
        stepInFlight = true
        let token = service.allocateToken()
        let progress = (step: step.index, total: total)
        let stepDone: (CLIPickOutcome) -> Void = { [self] in stepFinished(step, $0) }
        service.active = AgentPickService.ActiveSession(token: token, snapshot: snapshot, tier: nil, kind: .preparing, noRefresh: true,
                                                        stepProgress: progress, directLeadOverride: stepLead,
                                                        onProgress: onProgress, done: stepDone)
        service.beginDrag(token: token, plan: plan, against: snapshot, stepProgress: progress, directLeadOverride: stepLead,
                          onProgress: onProgress, done: stepDone)
    }
}
