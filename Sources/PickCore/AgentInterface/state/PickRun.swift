// PICK-EGO state: the single execution path — perform, read back, delta.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package struct ActionExecInfo {
        package var fallback: Bool
        package var fallbackReason: String?
        package var focused: Bool
        package var fillStatus: String? = nil
        package var valuePreview: String? = nil
        /// What the adapter said about how the action went, in words (`CLIPickElement.actionNotes`).
        package var notes: [String] = []
    }

    package func applyExecInfo(_ el: CLIPickElement, info: ActionExecInfo) -> CLIPickElement {
        var copy = el
        if let fs = info.fillStatus { copy.fillStatus = fs }
        if let vp = info.valuePreview { copy.valuePreview = vp }
        copy.actionNotes = info.notes
        return copy
    }

    /// Reconciles the acted element's `valuePreview` and `fillStatus` against the final settled post-action snapshot
    /// (`after`) so the outcome summary and the screen diff share one single settled source of truth and never contradict.
    package static func reconcileActedElement(
        _ base: CLIPickElement,
        action: String,
        text: String?,
        verifyFill: Bool,
        before: CLIPickSnapshot,
        after: CLIPickSnapshot
    ) -> CLIPickElement {
        func findMatch(in list: [CLIPickElement]) -> CLIPickElement? {
            if let nid = base.nodeIdentity, let byId = list.first(where: { $0.nodeIdentity == nid }) {
                return byId
            }
            return list.first(where: { $0.id == base.id })
        }
        guard let live = findMatch(in: after.elements) else { return base }
        var reconciled = base
        reconciled.valuePreview = live.valuePreview
        reconciled.fullValue = live.fullValue
        reconciled.state = live.state
        reconciled.focused = live.focused
        if verifyFill, (action == "fill" || action == "insert"), let text {
            let prev = findMatch(in: before.elements)
            if live.valuePreview != nil || prev?.valuePreview != nil || live.fullValue != nil {
                let isSecure = live.valuePreview == "••••" || prev?.valuePreview == "••••"
                let expectedPreview = CLIPickElement.maskedValuePreview(text, secure: isSecure)
                let beforePreview = prev?.valuePreview
                let afterPreview = live.valuePreview
                if action == "fill" {
                    if afterPreview == expectedPreview {
                        reconciled.fillStatus = "exact"
                    } else if expectedPreview != beforePreview && afterPreview == beforePreview {
                        reconciled.fillStatus = "unchanged"
                    } else {
                        reconciled.fillStatus = "transformed"
                    }
                } else {
                    if !text.isEmpty && afterPreview == beforePreview && live.fullValue == prev?.fullValue {
                        reconciled.fillStatus = "unchanged"
                    } else if text.isEmpty || isSecure || live.fullValue?.contains(text) == true || afterPreview?.contains(text) == true {
                        reconciled.fillStatus = "exact"
                    } else {
                        reconciled.fillStatus = "transformed"
                    }
                }
            }
        }
        return reconciled
    }

    package func deliverActedOutcome(
        tier: AgentTier,
        before: LoadedSnapshot,
        actedElement: CLIPickElement,
        action: String,
        text: String?,
        info: ActionExecInfo,
        noRefresh: Bool,
        stopped: String? = nil,
        done: ((CLIPickOutcome) -> Void)?
    ) {
        deliverActWithDelta(
            before: before,
            actedElement: actedElement,
            action: action,
            text: text,
            verifyFill: tier != .guide,
            noRefresh: noRefresh,
            stopped: stopped,
            buildWithElement: { settledEl, delta in
                .acted(
                    tier: tier,
                    element: settledEl ?? actedElement,
                    action: action,
                    text: text,
                    fallback: info.fallback,
                    fallbackReason: info.fallbackReason,
                    focused: info.focused,
                    delta: delta
                )
            },
            done: done
        )
    }

    package func deliverActWithDelta(
        before: LoadedSnapshot,
        actedElement: CLIPickElement? = nil,
        noRefresh: Bool,
        stopped: String? = nil,
        build: @escaping (CLIPickDelta?) -> CLIPickOutcome,
        done: ((CLIPickOutcome) -> Void)?
    ) {
        deliverActWithDelta(before: before, actedElement: actedElement, action: nil, text: nil, verifyFill: false,
                            noRefresh: noRefresh, stopped: stopped, buildWithElement: { _, delta in build(delta) }, done: done)
    }

    package func deliverActWithDelta(
        before: LoadedSnapshot,
        actedElement: CLIPickElement?,
        action: String?,
        text: String?,
        verifyFill: Bool,
        noRefresh: Bool,
        stopped: String? = nil,
        buildWithElement: @escaping (CLIPickElement?, CLIPickDelta?) -> CLIPickOutcome,
        done: ((CLIPickOutcome) -> Void)?
    ) {
        // F1: stopped after the action was done: said as done, and that it was not read back because of the stop.
        if let stopped {
            done?(buildWithElement(actedElement, .notReadBack(stopped)))
            return
        }
        guard !noRefresh else {
            done?(buildWithElement(actedElement, nil))
            return
        }
        let readBack = PickReadBack(before: before, beforeCLI: toCLISnapshot(before), acted: actedElement, action: action,
                                    text: text, verifyFill: verifyFill)
        let reply: (CLIPickElement?, CLIPickDelta?) -> Void = { done?(buildWithElement($0, $1)) }
        let run: () -> Void = { [self] in readBackOnce(readBack, reply) }
        if timing.postActSettleDelay <= 0 { run() } else { after(timing.postActSettleDelay, run) }
    }

    /// The app to read after an action: the front app unless it is DS Control; a web page's browser otherwise.
    package func readBackTarget(_ before: LoadedSnapshot) -> AppRef? {
        if let front = frontmost(), front.pid != ownPid, front.bundle != Configuration.selfApp { return front }
        return before.source == "web" ? (before.pid, before.bundle, before.appName) : nil
    }

    package func readBackOnce(_ readBack: PickReadBack, _ reply: @escaping (CLIPickElement?, CLIPickDelta?) -> Void) {
        guard let front = readBackTarget(readBack.before) else {
            reply(readBack.acted, .notReadBack(Self.cliMsg("cli.pick.readBack.noTarget.status")))
            return
        }
        captureFresh(front: front, forceRefresh: true) { [self] result in
            let after: CLIPickSnapshot
            switch result {
            case .failure(let err): reply(readBack.acted, .notReadBack(err.reason)); return
            case .success(let snap): after = snap
            }
            let (element, delta) = readBack.evaluate(after)
            let stillMutating = cached?.domMutating == true || axSource?.isMutating == true
            // When live settle is enabled (`postActSettleDelay > 0`) or DOM/AX is actively mutating, perform one settled
            // re-read whenever the initial read hasn't reflected the popover/route/input update yet.
            guard readBack.looksUnsettled(element, delta), stillMutating || timing.postActSettleDelay > 0,
                  timing.postActRetryDelay > 0 else {
                reply(element, delta)
                return
            }
            self.after(timing.postActRetryDelay) { [self] in
                guard let again = readBackTarget(readBack.before) else { reply(element, delta); return }
                captureFresh(front: again, forceRefresh: true) { second in
                    if case .success(let secondCLI) = second {
                        let (secondEl, secondDelta) = readBack.evaluate(secondCLI)
                        reply(secondEl, secondDelta)
                    } else {
                        reply(element, delta)
                    }
                }
            }
        }
    }

    /// After the direct tier's delay: held while the person works (PickRelease), then performed.
    package func performDirectNow(token: Int, _ proof: Announced) {
        guard let session = active, session.token == token, case let .directPending(entry, _, _, _) = session.kind else { return }
        releaseElementAction(session, entry: entry) { [self] in performDirectReleased(token: token, proof) }
    }

    /// The direct act itself, on the session's element as it is now (a window move while it was held redraws it).
    package func performDirectReleased(token: Int, _ proof: Announced) {
        guard let session = active, session.token == token,
              case let .directPending(entry, action, text, _) = session.kind else { return }
        let keepLinger = timing.directLinger > 0 && session.stepProgress == nil
        active?.kind = .executing
        executeElementAction(proof, snapshot: session.snapshot, entry: entry, action: action, text: text, keepWebOverlay: keepLinger) { [self] result in
            guard let current = active, current.token == token else { return }
            switch result {
            case .failure(let err):
                clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
                active = nil
                recordDiagnostic(snapshot: current.snapshot, tier: .direct, action: action, element: entry.cli, outcome: err.code)
                session.done?(.refused(code: err.code, reason: err.reason, otherElement: nil))
            case .success(let info):
                let stopped = stoppedAfterAct(current)
                recordDiagnostic(snapshot: current.snapshot, tier: .direct, action: action, element: entry.cli,
                                 outcome: stopped != nil ? "acted-stopped" : (info.fallback ? "acted-fallback" : "acted"), detail: info.fallbackReason)
                endDirect(current, linger: keepLinger && stopped == nil)
                deliverActedOutcome(tier: .direct, before: session.snapshot, actedElement: applyExecInfo(entry.cli, info: info), action: action,
                                    text: text, info: info, noRefresh: session.noRefresh, stopped: stopped, done: session.done)
            }
        }
    }

    /// After a direct act: the ring lingers a moment (no one waits on it), or goes now.
    package func endDirect(_ current: ActiveSession, linger: Bool) {
        guard linger else {
            if current.snapshot.source == "app" || current.stop != nil { clearActiveVisuals(snapshot: current.snapshot, kind: current.kind) }
            active = nil
            return
        }
        active?.kind = .directLingering
        active?.done = nil
        after(timing.directLinger) { [self] in
            guard let lingering = active, lingering.token == current.token, case .directLingering = lingering.kind else { return }
            clearActiveVisuals(snapshot: lingering.snapshot, kind: lingering.kind)
            active = nil
        }
    }

    // MARK: Action Execution (AX & Web, Including `fill` and `insert`)

    package func executeElementAction(
        _ proof: Announced,
        snapshot: LoadedSnapshot,
        entry: TargetEntry,
        action: String,
        text: String?,
        keepWebOverlay: Bool,
        _ done: @escaping (Result<ActionExecInfo, CLIPickListError>) -> Void
    ) {
        // The proof is this session's: an announcement for another call cannot carry this one.
        guard active?.token == proof.token else {
            done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.noHighlight.error"))))
            return
        }
        if snapshot.source == "web" {
            performWeb(proof, snapshot: snapshot, entry: entry, action: action, text: text, keepWebOverlay: keepWebOverlay, done)
            return
        }

        guard let ax = axSource, let identity = entry.axIdentity else {
            done(.failure(CLIPickListError(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.axElementGone.error"))))
            return
        }
        if action == "fill" || action == "insert" {
            let mode: PickTextMode = action == "insert" ? .insert : .fill
            let rejected = CLIPickListError(code: "UNSUPPORTED_ACTION",
                                            reason: Self.cliMsg("cli.pick.err.elementRejectedInput.error", ["action": action]))
            ax.enterText(proof, text ?? "", mode: mode, identity: identity) { [self] outcome in
                onMain { [self] in
                    done(axActResult(outcome, entry: entry, snapshot: snapshot, textEntry: true,
                                     goneKey: "cli.pick.err.elementGoneInput.error", rejected: rejected))
                }
            }
            return
        }

        guard let axAction = PickElement.Action(rawValue: action) else {
            done(.failure(CLIPickListError(code: "UNSUPPORTED_ACTION", reason: Self.cliMsg("cli.pick.err.unsupportedAction.error", ["action": action]))))
            return
        }
        let rejected = action == "menu"
            ? CLIPickListError(code: "MENU_NOT_OPENED", reason: Self.cliMsg("cli.pick.err.menuNotOpened.error", [
                "id": entry.cli.id, "kind": entry.cli.kind, "label": PickFacts.name(entry.cli.label),
            ]))
            : CLIPickListError(code: "UNSUPPORTED_ACTION", reason: Self.cliMsg("cli.pick.err.elementRejectedAction.error", ["action": action]))
        ax.performAction(proof, axAction, identity: identity) { [self] outcome in
            onMain { [self] in
                done(axActResult(outcome, entry: entry, snapshot: snapshot, textEntry: false,
                                 goneKey: "cli.pick.err.elementGoneBeforeAct.error", rejected: rejected))
            }
        }
    }
}

/// What an action's read back compares: the read before, the acted element, and what was asked.
package struct PickReadBack {
    package var before: AgentPickService.LoadedSnapshot
    package var beforeCLI: CLIPickSnapshot
    package var acted: CLIPickElement?
    package var action: String?
    package var text: String?
    package var verifyFill: Bool

    package func evaluate(_ after: CLIPickSnapshot) -> (CLIPickElement?, CLIPickDelta) {
        let settled = acted.map {
            AgentPickService.reconcileActedElement($0, action: action ?? "", text: text, verifyFill: verifyFill, before: beforeCLI, after: after)
        }
        return (settled, CLIPickDelta.compute(before: beforeCLI, after: after, actedElement: settled))
    }

    /// Nothing visible changed yet, or a typed value is not in the field yet.
    package func looksUnsettled(_ element: CLIPickElement?, _ delta: CLIPickDelta) -> Bool {
        let empty = !delta.pageChanged && delta.added.isEmpty && delta.removedCount == 0 && delta.changed.isEmpty
            && delta.notices.isEmpty && !delta.targetAlreadySelected
        let inputPending = verifyFill && (action == "fill" || action == "insert") && !(text ?? "").isEmpty
            && element?.fillStatus == "unchanged"
        return empty || inputPending
    }
}

extension AgentPickService {
    // MARK: One scroll step (the pages are paced by `PickScrollPages`)

    /// One announced scroll step: a page step answers how far it moved (and any fallback); a native step is sent
    /// and answers nil (measured later from the read back).
    /// `area` (`--in`): a page scrolls that box only; an app gets the wheel over that element, which the system gives
    /// to the nearest scroll area around it (AXScrollArea). Nil: the page, or the window's centre.
    package func scrollStep(_ proof: Announced, snapshot: LoadedSnapshot, dx: Double, dy: Double, area: TargetEntry? = nil,
                    _ done: @escaping (Result<(dx: Double, dy: Double, fallback: String?)?, CLIPickListError>) -> Void) {
        guard snapshot.source == "web" else {
            let point = area.map { CGPoint(x: $0.rect.left + $0.rect.width / 2, y: $0.rect.top + $0.rect.height / 2) }
            nativeScroll(proof, dx, dy, point ?? CGPoint(x: snapshot.window.midX, y: snapshot.window.midY))
            done(.success(nil))
            return
        }
        webScrollStep(proof, snapshot: snapshot, dx: dx, dy: dy, within: area?.cli.id) { done($0.map { Optional($0) }) }
    }

    // MARK: Bringing the target forward (an action too: announced by `announceActivation`)

    /// The announced bring-forward itself: asked for once (and once more, stronger, when the live activator is wired),
    /// then answered by the front-app notification or the deadline.
    package func bringForward(_ proof: Announced, target: AppRef, id: Int) {
        guard activateApp(proof, target.pid) else { settleActivation(id, ok: false); return }
        guard pendingActivation?.id == id else { return }
        if frontmost()?.pid == target.pid { settleActivation(id, ok: true); return }
        if let escalate = escalateActivation {
            after(0.14) { [self] in
                guard pendingActivation?.id == id else { return }
                _ = escalate(proof, target.pid)
            }
        }
        after(max(0.05, timing.activationTimeout)) { [self] in
            onMain { self.settleActivation(id, ok: self.frontmost()?.pid == target.pid) }
        }
    }
}
