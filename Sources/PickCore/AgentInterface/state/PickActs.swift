// PICK-EGO state: an Agent act or scroll request, from intake to the tier's session (direct / confirm / guide).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package func emitWaitProgress(_ onProgress: ((String) -> Void)?, kind: String, snapshot: LoadedSnapshot, stepProgress: (step: Int, total: Int)? = nil) {
        guard let onProgress else { return }
        let targetName = snapshot.appName ?? snapshot.bundle ?? Self.cliMsg("cli.pick.appUnnamed.label")
        let (approveKey, denyKey) = choiceKeys()
        let timeoutSec = max(1, Int(timing.requestTimeout.rounded()))
        let prefix = stepProgress.map { "[\($0.step)/\($0.total)] " } ?? ""
        let msg: String
        switch kind {
        case "queued":
            msg = Self.cliMsg("cli.pick.progress.queued.status", ["target": targetName, "timeout": timeoutSec])
        case "guide":
            msg = Self.cliMsg("cli.pick.progress.guide.status", ["target": targetName, "approve": approveKey, "decline": denyKey, "timeout": timeoutSec])
        default:
            msg = Self.cliMsg("cli.pick.progress.confirm.status", ["target": targetName, "approve": approveKey, "decline": denyKey, "timeout": timeoutSec])
        }
        onProgress(prefix + msg)
    }

    package func pickAct(_ request: CLIPickActRequest, _ done: @escaping (CLIPickOutcome) -> Void) {
        pickAct(request, onProgress: nil, done)
    }

    package func pickAct(_ request: CLIPickActRequest, onProgress: ((String) -> Void)?, _ reply: @escaping (CLIPickOutcome) -> Void) {
        let recorded = recording(.act, asked: "\(request.action) \(request.ids.joined(separator: ","))", reply)
        onMain { [self] in
            guard let target = admit(appQuery: request.app, forScroll: false, recorded) else { return }
            let done = noting(appMatchNote(query: request.app, bound: target), recorded)
            if request.useFocusedInput {
                actOnFocusedInput(request, target: target, onProgress: onProgress, done)
                return
            }
            // Stage 1 & Stage 2: Pure side-effect-free snapshot + policy + handle preflight BEFORE any window switch!
            guard let cached, cached.pid == target.pid, cached.bundle == target.bundle else {
                done(Self.noSnapshot(for: target))
                return
            }
            let tier = permissions.resolve(bundle: cached.bundle, domain: cached.domain).effective
            if let refused = PickPreflight.tierRefusal(request, tier: tier) { done(refused); return }
            // An id the last list left out is resolved live once (PickIdResolve) before the checker answers.
            resolveUnlisted(request.ids, in: cached) { [self] resolved, note in
                let done = noting(note, done)
                if let refused = PickPreflight.act(request, tier: tier, against: resolved) { done(refused); return }
                actChecked(request, target: target, snapshot: resolved, onProgress: onProgress, done)
            }
        }
    }

    /// The request passed the checker against `snapshot`: queue behind the person's layer, or bring the target forward
    /// and begin.
    private func actChecked(_ request: CLIPickActRequest, target: AppRef, snapshot: LoadedSnapshot,
                            onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
            // Non-preemptive queueing (Requirement 17): if the user is currently in the selection layer, wait cleanly!
            if enqueueIfUserLayerOpen(.act(request), snapshot: snapshot, onProgress: onProgress, done) { return }
            // Stage 3: Bring verified target app to front, then Stage 4: execute & compute delta
            ensureFrontmost(target: target, why: request.why, onProgress: onProgress) { [self] actRes in
                if case .failure(let err) = actRes { done(.refused(code: err.code, reason: err.reason, otherElement: nil)); return }
                guard let live = self.cached, live.pid == target.pid, live.bundle == target.bundle else {
                    done(Self.noSnapshot(for: target))
                    return
                }
                let token = allocateToken()
                active = ActiveSession(token: token, snapshot: live, tier: nil, kind: .preparing, onProgress: onProgress, done: done)
                beginAct(token: token, request: request, against: live, skipInitialRefresh: false, onProgress: onProgress, done: done)
            }
    }

    /// `dsctl pick fill <text>` / `insert <text>`: the focused input of a fresh read is the target.
    package func actOnFocusedInput(_ request: CLIPickActRequest, target: AppRef, onProgress: ((String) -> Void)?,
                           _ done: @escaping (CLIPickOutcome) -> Void) {
        // Preflight a known tier's `--why` before activating.
        if knownTierNeedsWhy(target: target, why: request.why) { done(Self.needsWhy()); return }
        frontAndRead(target, payload: .act(request), onProgress: onProgress, done) { [self] token, fresh in
            guard let focused = fresh.entries.first(where: { $0.cli.focused && $0.cli.kind == "input" }) else {
                finishPreparing(token: token, outcome: .refused(code: "NO_FOCUSED_INPUT", reason: Self.cliMsg("cli.pick.noFocusedInput.error"), otherElement: nil))
                return
            }
            var resolved = request
            resolved.ids = [focused.cli.id]
            resolved.useFocusedInput = false
            beginAct(token: token, request: resolved, against: fresh, skipInitialRefresh: true, onProgress: onProgress, done: done)
        }
    }

    package func pickScroll(_ request: CLIPickScrollRequest, _ done: @escaping (CLIPickOutcome) -> Void) {
        pickScroll(request, onProgress: nil, done)
    }

    package func pickScroll(_ request: CLIPickScrollRequest, onProgress: ((String) -> Void)?, _ reply: @escaping (CLIPickOutcome) -> Void) {
        let recorded = recording(.scroll, asked: "\(request.direction) \(request.pages)" + (request.within.map { " --in \($0)" } ?? ""), reply)
        onMain { [self] in
            guard let target = admit(appQuery: request.app, forScroll: true, recorded) else { return }
            let done = noting(appMatchNote(query: request.app, bound: target), recorded)
            frontAndRead(target, payload: .scroll(request), onProgress: onProgress, done) { [self] token, fresh in
                beginScroll(token: token, request: request, against: fresh, onProgress: onProgress, done: done)
            }
        }
    }

    // MARK: Shared admission

    /// Not busy, a target app, the controller here when the target needs it, and not held still: or the call is
    /// answered here.
    package func admit(appQuery: String?, forScroll: Bool, _ done: (CLIPickOutcome) -> Void) -> AppRef? {
        guard checkScreenOpen(done), checkNotBusyOrClearLinger(done) else { return nil }
        switch resolveTarget(appQuery: appQuery, forScroll: forScroll) {
        case .failure(let err):
            done(.refused(code: err.code, reason: err.reason, otherElement: nil))
            return nil
        case .success(let resolved):
            guard checkControllerHere(resolved.app, done), checkStillnessAllowed(done) else { return nil }
            return resolved.app
        }
    }

    /// F10: the reply names the app `--app` was bound to when the words were not its own name.
    package func noting(_ note: String?, _ done: @escaping (CLIPickOutcome) -> Void) -> (CLIPickOutcome) -> Void {
        guard let note else { return done }
        return { outcome in
            switch outcome {
            case .acted(let tier, var el, let action, let text, let fallback, let reason, let focused, let delta):
                el.actionNotes.append(note)
                done(.acted(tier: tier, element: el, action: action, text: text, fallback: fallback, fallbackReason: reason,
                            focused: focused, delta: delta))
            case .scrolled(let tier, let direction, let pages, let dx, let dy, let atEdge, var snap):
                snap?.readNotes.insert(note, at: 0)
                done(.scrolled(tier: tier, direction: direction, pages: pages, dx: dx, dy: dy, atEdge: atEdge, snapshot: snap))
            case .scrolledInterrupted(var report):
                report.snapshot?.readNotes.insert(note, at: 0)
                done(.scrolledInterrupted(report))
            case .sent(let tier, let input, let sent, var delta):
                delta?.notices.insert(note, at: 0)
                done(.sent(tier: tier, input: input, sent: sent, delta: delta))
            case .ran(var report):
                report.delta?.notices.insert(note, at: 0)
                done(.ran(report))
            case .refused(let code, let reason, let other, let delta):
                done(.refused(code: code, reason: Self.cliMsg("cli.pick.withAppNote.error", ["reason": reason, "note": note]),
                              otherElement: other, delta: delta))
            }
        }
    }

    /// The tier is known without switching windows (an app, or a page already read) and it is `guide` without `--why`.
    package func knownTierNeedsWhy(target: AppRef, why: String?) -> Bool {
        let knownDomain = (cached?.pid == target.pid && cached?.bundle == target.bundle) ? cached?.domain : nil
        guard !isBrowser(target.bundle) || knownDomain != nil else { return false }
        let tier = permissions.resolve(bundle: target.bundle, domain: knownDomain).effective
        return tier == .guide && (why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
    }

    package static func needsWhy() -> CLIPickOutcome {
        .refused(code: "NEEDS_WHY", reason: cliMsg("cli.pick.err.whyRequiredGuide.error"), otherElement: nil)
    }

    package static func noSnapshot(for target: AppRef) -> CLIPickOutcome {
        .refused(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.noSnapshotForApp.error", ["app": target.name ?? target.bundle ?? cliMsg("cli.pick.appUnnamed.label")]), otherElement: nil)
    }

    /// The person is in the selection layer: the call waits its turn (banner, cue, progress, timeout).
    package func enqueueIfUserLayerOpen(_ payload: QueuedPayload, snapshot: LoadedSnapshot, onProgress: ((String) -> Void)?,
                                _ done: @escaping (CLIPickOutcome) -> Void) -> Bool {
        guard isUserLayerOpen() else { return false }
        let token = allocateToken()
        queued = QueuedRequest(token: token, payload: payload, snapshotAtEnqueue: snapshot, onProgress: onProgress, done: done)
        showQueueBanner(snapshot: snapshot)
        cue(.queued, 0)
        emitWaitProgress(onProgress, kind: "queued", snapshot: snapshot)
        scheduleTimeout(token: token)
        return true
    }

    /// Target to the front, a preparing session, one fresh read; then `then(token, fresh)` (or the call waits in the
    /// queue when the person opened the selection layer meanwhile).
    package func frontAndRead(_ target: AppRef, payload: QueuedPayload, onProgress: ((String) -> Void)?,
                      _ done: @escaping (CLIPickOutcome) -> Void, then: @escaping (Int, LoadedSnapshot) -> Void) {
        ensureFrontmost(target: target, why: payload.why, onProgress: onProgress) { [self] actRes in
            if case .failure(let err) = actRes { done(.refused(code: err.code, reason: err.reason, otherElement: nil)); return }
            let token = allocateToken()
            active = ActiveSession(token: token, snapshot: preparingSnapshot(front: target), tier: nil, kind: .preparing, onProgress: onProgress, done: done)
            captureFresh(front: target, forceRefresh: true) { [self] result in
                guard active?.token == token else { return }
                if case .failure(let err) = result {
                    finishPreparing(token: token, outcome: .refused(code: err.code, reason: err.reason, otherElement: nil))
                    return
                }
                guard let fresh = cached else {
                    finishPreparing(token: token, outcome: .refused(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.windowUnreadable.error"), otherElement: nil))
                    return
                }
                if isUserLayerOpen() {
                    active = nil
                    _ = enqueueIfUserLayerOpen(payload, snapshot: fresh, onProgress: onProgress, done)
                    return
                }
                then(token, fresh)
            }
        }
    }

    package func beginScroll(
        token: Int,
        request: CLIPickScrollRequest,
        against snapshot: LoadedSnapshot,
        stepProgress: (step: Int, total: Int)? = nil,
        directLeadOverride: Double? = nil,
        onProgress: ((String) -> Void)? = nil,
        done: @escaping (CLIPickOutcome) -> Void
    ) {
        if let id = request.within, scrollArea(for: request, in: snapshot) == nil {
            finishPreparing(token: token, outcome: Self.unknownScrollArea(id))
            return
        }
        // Scrolling changes nothing (PickRegistry: read-only steps): it never asks, whatever the tier of the target.
        let trimmedWhy = request.why?.trimmingCharacters(in: .whitespacesAndNewlines)
        if controllerVerdict(snapshot) == .away {
            let err = PickPreflight.controllerAway()
            finishPreparing(token: token, outcome: .refused(code: err.code, reason: err.reason, otherElement: nil))
            return
        }

        active = ActiveSession(token: token, snapshot: snapshot, tier: .direct, kind: .scrolling(request: request), stepProgress: stepProgress,
                               directLeadOverride: directLeadOverride, onProgress: onProgress, done: done)
        startDirectScroll(token: token, request: request, snapshot: snapshot, why: trimmedWhy, lead: directLeadOverride ?? timing.directLead)
    }

    /// F4: a direct scroll goes the acts' way: the announce cue with the highlight, the tier's reaction delay, the
    /// hold while the person works, then the pages. Only the takeover chord held before anything shows refuses at once.
    package func startDirectScroll(token: Int, request: CLIPickScrollRequest, snapshot: LoadedSnapshot, why: String?, lead: Double) {
        if Self.takeoverChord.isSubset(of: lastButtons) {
            cue(.takeover, 0)
            recordScrollDiagnostic(snapshot: snapshot, tier: .direct, request: request, outcome: "takeover")
            finishPreparing(token: token, outcome: .refused(code: "TAKEOVER", reason: Self.cliMsg("cli.pick.err.takeover.error"), otherElement: nil))
            return
        }
        showDirectScroll(token: token, snapshot: snapshot, request: request, why: why, cue: (.act, panForScroll(request.direction))) { [self] proof in
            let go = { [self] in
                guard let session = active, session.token == token, case .scrolling = session.kind else { return }
                // Held while the person works; checked again after a wait (PickRelease).
                releaseScroll(token: token, snapshot: snapshot, area: scrollArea(for: request, in: snapshot), refuse: { [self] err in
                    recordScrollDiagnostic(snapshot: snapshot, tier: .direct, request: request, outcome: err.code)
                    finishActive(.refused(code: err.code, reason: err.reason, otherElement: nil))
                }) { [self] in
                    performScrollPages(proof, token: token, tier: .direct, snapshot: snapshot, request: request, done: session.done ?? { _ in })
                }
            }
            if lead <= 0 { go() } else { after(lead) { go() } }
        }
    }
}
