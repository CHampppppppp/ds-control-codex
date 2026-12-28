// PICK-EGO state: the current Agent session, the queue behind the person's own selection layer, tokens, timeouts.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package enum ActiveKind {
        case preparing
        case executing
        case directPending(entry: TargetEntry, action: String, text: String?, why: String?)
        case directLingering
        case confirm(entry: TargetEntry, action: String, text: String?, why: String?)
        case guide(candidates: [String], action: String, text: String?, why: String, selectedIndex: Int)
        case scrolling(request: CLIPickScrollRequest)
        /// Keys, typed text or clipboard text (state/PickInputs.swift): about to go (`direct`), or asked.
        case inputPending(request: CLIPickInputRequest)
        case confirmInput(request: CLIPickInputRequest, why: String?)
        case guideInput(request: CLIPickInputRequest, why: String)
        /// GO-6 (state/PickDrags.swift): a drag about to go (`direct`), or asked (`confirm`, `guide`).
        case dragPending(plan: PickDragPlan)
        case confirmDrag(plan: PickDragPlan, guide: Bool)
    }

    package struct ActiveSession {
        package var token: Int
        package var snapshot: LoadedSnapshot
        /// Nil while preparing: the tier is known once the snapshot is checked.
        package var tier: AgentTier?
        package var kind: ActiveKind
        package var noRefresh: Bool = false
        package var stepProgress: (step: Int, total: Int)? = nil
        package var directLeadOverride: Double? = nil
        package var onProgress: ((String) -> Void)? = nil
        package var done: ((CLIPickOutcome) -> Void)?
        /// Set once the person has been shown what is about to happen; nothing is performed without it.
        package var announced: Announced? = nil
        /// F1: a stop (takeover, stillness, cancel, app change) that arrived while an act was performing. The act's
        /// own reply then says it was done and then stopped, never "No action taken".
        package var stop: (code: String, reason: String)? = nil
        /// F1: set by a performer with steps of its own (a scroll): a stop goes to it, and it answers with how far it got.
        package var onInterrupt: ((String, String) -> Void)? = nil
    }

    package enum QueuedPayload {
        case act(CLIPickActRequest)
        case scroll(CLIPickScrollRequest)
        case input(CLIPickInputRequest)

        package var why: String? {
            switch self {
            case .act(let request): return request.why
            case .scroll(let request): return request.why
            case .input(let request): return request.why
            }
        }
    }

    package struct QueuedRequest {
        package var token: Int
        package var payload: QueuedPayload
        package var snapshotAtEnqueue: LoadedSnapshot
        package var onProgress: ((String) -> Void)? = nil
        package var done: (CLIPickOutcome) -> Void
    }

    package func webDidEmitEvent(peer: Int, event: String, data: [String: Any]) {
        onMain { [self] in
            guard event == "hints.closed" else { return }
            let key = (data["reason"] as? String) == "tab-changed"
                ? "cli.pick.err.tabChanged.error"
                : "cli.pick.err.pageHid.error"
            if let session = active, session.snapshot.source == "web", session.snapshot.webPeer == peer {
                interruptActive(code: "STALE_ELEMENT", reason: Self.cliMsg(key))
            } else if let abort = scriptAbort {
                abort("STALE_ELEMENT", Self.cliMsg(key))
            }
        }
    }

    // MARK: Acting (`direct` / `confirm` / `guide`), Text Input, Page Scrolling, Queueing, & Cancellation

    package var hasActiveSession: Bool {
        if queued != nil || scriptAbort != nil { return true }
        if let active {
            if case .directLingering = active.kind { return false }
            return true
        }
        return false
    }

    package func checkStillnessAllowed(_ done: (CLIPickOutcome) -> Void) -> Bool {
        guard stillnessGuard?.checkAllowed() != false else {
            done(.refused(code: "CONTROLLER_STILL", reason: Self.cliMsg("cli.pick.err.controllerStill.error"), otherElement: nil))
            return false
        }
        return true
    }

    package func handleControllerStillnessBlocked() {
        onMain { [self] in
            let reason = Self.cliMsg("cli.pick.err.controllerStill.error")
            if let q = queued {
                queued = nil
                clearQueueBanner(snapshot: q.snapshotAtEnqueue)
                q.done(.refused(code: "CONTROLLER_STILL", reason: reason, otherElement: nil))
            }
            interruptActive(code: "CONTROLLER_STILL", reason: reason)
            scriptAbort?("CONTROLLER_STILL", reason)
        }
    }

    package func pickCancel() -> Bool {
        if let q = queued {
            queued = nil
            clearQueueBanner(snapshot: q.snapshotAtEnqueue)
            q.done(.refused(code: "DECLINED", reason: Self.cliMsg("cli.pick.err.cancelled.error"), otherElement: nil))
            return true
        }
        let reason = Self.cliMsg("cli.pick.err.cancelled.error")
        // A held action is not performed; a bring-forward held is answered here (a session's below).
        let heldAnswered = stopHold(code: "DECLINED", reason: reason)
        guard let act = active, act.done != nil || act.onInterrupt != nil else {
            guard let abort = scriptAbort else { return heldAnswered }
            abort("DECLINED", reason)
            return true
        }
        interruptActive(code: "DECLINED", reason: reason)
        scriptAbort?("DECLINED", reason)
        return true
    }

    package func checkNotBusyOrClearLinger(_ done: (CLIPickOutcome) -> Void) -> Bool {
        if scriptAbort != nil {
            done(.refused(code: "BUSY", reason: Self.cliMsg("cli.pick.err.busyActive.error"), otherElement: nil))
            return false
        }
        if let existing = active {
            if case .directLingering = existing.kind {
                clearActiveVisuals(snapshot: existing.snapshot, kind: existing.kind)
                active = nil
            } else {
                done(.refused(code: "BUSY", reason: Self.cliMsg("cli.pick.err.busyActive.error"), otherElement: nil))
                return false
            }
        }
        if queued != nil {
            done(.refused(code: "BUSY", reason: Self.cliMsg("cli.pick.err.busyQueued.error"), otherElement: nil))
            return false
        }
        return true
    }

    package func preparingSnapshot(front: (pid: ProcessID, bundle: String?, name: String?)) -> LoadedSnapshot {
        LoadedSnapshot(
            pid: front.pid,
            bundle: front.bundle,
            appName: front.name,
            source: isBrowser(front.bundle) ? "web" : "app",
            webPeer: isBrowser(front.bundle) ? webBridge?.peer(forApp: front.pid) : nil,
            webTabId: nil,
            webViewport: nil,
            domain: nil,
            pageTitle: nil,
            pageURL: nil,
            generation: 0,
            window: .zero,
            entries: [],
            capturedAt: now()
        )
    }

    package func finishPreparing(token: Int, outcome: CLIPickOutcome) {
        guard let current = active, current.token == token else { return }
        active = nil
        current.done?(outcome)
    }

    package func userLayerDidClose() {
        onMain { [self] in
            guard let q = queued else { return }
            queued = nil
            clearQueueBanner(snapshot: q.snapshotAtEnqueue)
            guard checkStillnessAllowed(q.done) else { return }

            guard let front = frontmost(), front.pid == q.snapshotAtEnqueue.pid, front.bundle == q.snapshotAtEnqueue.bundle else {
                q.done(.refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.appChangedUserLayer.error"), otherElement: nil))
                return
            }

            let prepToken = allocateToken()
            active = ActiveSession(token: prepToken, snapshot: q.snapshotAtEnqueue, tier: nil, kind: .preparing, done: q.done)
            captureFresh(front: front, forceRefresh: true) { [self] refreshed in
                guard self.active?.token == prepToken else { return }
                guard case .success = refreshed, let fresh = self.cached else {
                    self.finishPreparing(token: prepToken, outcome: .refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.afterUserLayerUnpickable.error"), otherElement: nil))
                    return
                }
                if fresh.source == "web", fresh.pageURL != q.snapshotAtEnqueue.pageURL {
                    self.finishPreparing(token: prepToken, outcome: .refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.afterUserLayerNavigated.error"), otherElement: nil))
                    return
                }

                switch q.payload {
                case .scroll(let scrollReq):
                    self.beginScroll(token: prepToken, request: scrollReq, against: fresh, onProgress: q.onProgress, done: q.done)

                case .input(let inputReq):
                    self.beginInput(token: prepToken, request: inputReq, against: fresh, onProgress: q.onProgress, done: q.done)

                case .act(let actReq):
                    self.resumeQueuedAct(q, actReq, token: prepToken, fresh: fresh)
                }
            }
        }
    }

    /// A queued act after the person left the selection layer: its handles mapped onto the fresh read, by exact
    /// identity only (never fuzzy coordinates that could hit an adjacent button).
    package func resumeQueuedAct(_ q: QueuedRequest, _ actReq: CLIPickActRequest, token: Int, fresh: LoadedSnapshot) {
        var remapped = actReq
        remapped.useFocusedInput = false
        if actReq.useFocusedInput {
            guard let focused = fresh.entries.first(where: { $0.cli.focused && $0.cli.kind == "input" }) else {
                finishPreparing(token: token, outcome: .refused(code: "NO_FOCUSED_INPUT", reason: Self.cliMsg("cli.pick.noFocusedInput.error"), otherElement: nil))
                return
            }
            remapped.ids = [focused.cli.id]
        } else {
            switch Self.remapQueuedIds(actReq.ids, from: q.snapshotAtEnqueue, onto: fresh) {
            case .failure(let err):
                finishPreparing(token: token, outcome: .refused(code: err.code, reason: err.reason, otherElement: nil))
                return
            case .success(let ids):
                remapped.ids = ids
            }
        }
        beginAct(token: token, request: remapped, against: fresh, skipInitialRefresh: true, onProgress: q.onProgress, done: q.done)
    }

    package static func remapQueuedIds(_ ids: [String], from old: LoadedSnapshot, onto fresh: LoadedSnapshot) -> Result<[String], CLIPickListError> {
        var mapped: [String] = []
        for oldId in ids {
            guard let oldEntry = old.entries.first(where: { $0.cli.id == oldId }) else {
                return .failure(CLIPickListError(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.elementMissing.error", ["id": oldId])))
            }
            if let axId = oldEntry.axIdentity, let exact = fresh.entries.first(where: { $0.axIdentity == axId }) {
                mapped.append(exact.cli.id)
            } else if fresh.source == "web", fresh.generation == old.generation,
                      let exact = fresh.entries.first(where: { $0.cli.id == oldId }) {
                mapped.append(exact.cli.id)
            } else {
                return .failure(CLIPickListError(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.elementChangedUserLayer.error", ["id": oldId])))
            }
        }
        return .success(mapped)
    }

    // MARK: Live AX Window Refresh (Moves / Resizes While Waiting)

    package func axDidRefresh(_ fresh: PickSnapshot) {
        // `dsctl go` waits for the first change after a line (state/PickScriptRun.swift `next(after:settle:)`).
        if !axChangeWaiters.isEmpty {
            let waiting = axChangeWaiters
            axChangeWaiters.removeAll()
            waiting.forEach { $0() }
        }
        guard let session = active, session.snapshot.source == "app", session.snapshot.pid == fresh.pid else { return }
        let updated = refreshAXSnapshot(base: session.snapshot, fresh: fresh)
        cached = updated

        switch session.kind {
        case .preparing, .executing, .directLingering, .scrolling:
            break

        case let .inputPending(req):
            active?.snapshot = updated
            showDirectInput(token: session.token, snapshot: updated, request: req, why: req.why)

        case let .confirmInput(req, why):
            active?.snapshot = updated
            showInputPrompt(token: session.token, snapshot: updated, request: req, why: why, isGuide: false)

        case let .guideInput(req, why):
            active?.snapshot = updated
            showInputPrompt(token: session.token, snapshot: updated, request: req, why: why, isGuide: true)

        case .dragPending, .confirmDrag:
            dragRefresh(session, updated: updated)

        case let .directPending(entry, action, text, why):
            guard let nextEntry = updated.entries.first(where: {
                ($0.axIdentity != nil && $0.axIdentity == entry.axIdentity) || $0.cli.id == entry.cli.id
            }) else {
                finishActive(.refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.elementGoneBeforeAct.error"), otherElement: nil))
                return
            }
            active?.snapshot = updated
            active?.kind = .directPending(entry: nextEntry, action: action, text: text, why: why)
            showDirect(token: session.token, snapshot: updated, entry: nextEntry, action: action, text: text, why: why)

        case let .confirm(entry, action, text, why):
            guard let nextEntry = updated.entries.first(where: {
                ($0.axIdentity != nil && $0.axIdentity == entry.axIdentity) || $0.cli.id == entry.cli.id
            }) else {
                finishActive(.refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.elementGoneConfirm.error"), otherElement: nil))
                return
            }
            active?.snapshot = updated
            active?.kind = .confirm(entry: nextEntry, action: action, text: text, why: why)
            showConfirm(token: session.token, snapshot: updated, entry: nextEntry, action: action, text: text, why: why)

        case let .guide(candidates, action, text, why, selectedIndex):
            guard !updated.entries.isEmpty else {
                finishActive(.refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.noElementsLeft.error"), otherElement: nil))
                return
            }
            let prevEntry = session.snapshot.entries.indices.contains(selectedIndex) ? session.snapshot.entries[selectedIndex] : nil
            let currentIdx = prevEntry.flatMap { prev in
                updated.entries.firstIndex(where: { ($0.axIdentity != nil && $0.axIdentity == prev.axIdentity) || $0.cli.id == prev.cli.id })
            }
            let (snappedIdx, _) = PickRules.snap(
                updated.entries.map(\.rect),
                current: currentIdx,
                viewport: PickRect(updated.window),
                lastCenter: prevEntry?.rect.center
            )
            let nextIdx = snappedIdx ?? 0
            active?.snapshot = updated
            active?.kind = .guide(candidates: candidates, action: action, text: text, why: why, selectedIndex: nextIdx)
            drawGuide(token: session.token, snapshot: updated, candidates: candidates, action: action, text: text, why: why, selectedIndex: nextIdx, openWeb: false)
        }
    }

    // MARK: Repeating Attention Loop, Timeout, & Cleanup

    package func allocateToken() -> Int {
        defer { nextToken += 1 }
        return nextToken
    }

    package func scheduleTimeout(token: Int) {
        after(timing.requestTimeout) { [self] in
            if let q = self.queued, q.token == token {
                self.queued = nil
                self.clearQueueBanner(snapshot: q.snapshotAtEnqueue)
                q.done(.refused(code: "TIMEOUT", reason: Self.cliMsg("cli.pick.err.timeoutQueue.error"), otherElement: nil))
                return
            }
            // Only a question times out: an action already going (a drag holding the button) answers for itself.
            if let act = self.active, act.token == token, act.done != nil {
                if case .executing = act.kind { return }
                self.finishActive(.refused(code: "TIMEOUT", reason: Self.cliMsg("cli.pick.err.timeoutConfirm.error"), otherElement: nil))
            }
        }
    }

    /// Repeats the triple-knock attention cue ("噔噔噔" + pause + "噔噔噔") until the human resolves or cancels the prompt.
    package func startAskReminderLoop(token: Int) {
        guard timing.askRepeatInterval > 0 else { return }
        let interval = timing.askRepeatInterval
        after(interval) { [self] in
            guard let current = self.active, current.token == token, current.done != nil else { return }
            switch current.kind {
            case let .confirm(entry, _, _, _):
                self.cue(.ask, self.panForEntry(entry, in: current.snapshot))
                self.startAskReminderLoop(token: token)
            case let .guide(_, _, _, _, selectedIndex):
                let pan = current.snapshot.entries.indices.contains(selectedIndex)
                    ? self.panForEntry(current.snapshot.entries[selectedIndex], in: current.snapshot)
                    : 0
                self.cue(.ask, pan)
                self.startAskReminderLoop(token: token)
            case .confirmInput, .guideInput:
                self.cue(.ask, 0)
                self.startAskReminderLoop(token: token)
            case let .confirmDrag(plan, _):
                self.cue(.ask, self.panForEntry(plan.source, in: current.snapshot))
                self.startAskReminderLoop(token: token)
            case .preparing, .executing, .directPending, .directLingering, .scrolling, .inputPending, .dragPending:
                break
            }
        }
    }

    /// F1: one place for a takeover, stillness stop, cancel or lost page/app. Before anything was performed it is a
    /// refusal; once an act is performing, the act finishes and its reply says it was done and then stopped; a scroll
    /// with steps sent answers with how far it got. A ring lingering after a finished act just goes out.
    package func interruptActive(code: String, reason: String) {
        guard let session = active else { return }
        if case .directLingering = session.kind {
            clearActiveVisuals(snapshot: session.snapshot, kind: session.kind)
            active = nil
            return
        }
        if let interrupt = session.onInterrupt {
            active?.onInterrupt = nil
            interrupt(code, reason)
            return
        }
        if case .executing = session.kind {
            active?.stop = (code, reason)
            clearActiveVisuals(snapshot: session.snapshot, kind: session.kind)
            return
        }
        finishActive(.refused(code: code, reason: reason, otherElement: nil))
    }

    /// The words of a stop that came while the act was performing (the act was done; it was not read back).
    package func stoppedAfterAct(_ session: ActiveSession) -> String? {
        session.stop.map { Self.cliMsg("cli.pick.stoppedAfterAct.status", ["reason": $0.reason]) }
    }

    package func finishActive(_ outcome: CLIPickOutcome) {
        guard let session = active else { return }
        active = nil
        speech.stop()
        clearActiveVisuals(snapshot: session.snapshot, kind: session.kind)
        session.done?(outcome)
    }

    package func clearActiveVisuals(snapshot: LoadedSnapshot, kind: ActiveKind) {
        speech.stop()
        if snapshot.source == "web" {
            webPage(for: snapshot)?.upkeep("hints.close")
        } else {
            overlay?.hide()
        }
    }
}
