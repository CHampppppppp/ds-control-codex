// PICK-EGO state: which app an Agent call is about — the sticky target, `--app`, the front app, activation.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package func frontmostDidChange() {
        let current = frontmost()
        let currentPid = current?.pid
        if let current, current.pid != ownPid, current.bundle != Configuration.selfApp {
            if let prev = lastObservedFront, prev.pid != current.pid {
                previousApp = prev
            }
            lastObservedFront = current
        }
        // A bring-forward in progress is answered here, by the system's notification (no polling).
        if let pending = pendingActivation, currentPid == pending.pid {
            settleActivation(pending.id, ok: true)
            return
        }
        if let cached, cached.source == "app", cached.pid != currentPid, cached.pid != pinnedApp?.pid, active == nil {
            axSource?.close()
        }
        // A held action is checked once more when it is released: the person may come back meanwhile.
        if let hold, hold.isLive() { return }
        if let active {
            if let expected = activatingTargetPid, currentPid == expected { return }
            guard currentPid != active.snapshot.pid else { return }
            let err = appChanged("cli.pick.err.appChanged.error")
            interruptActive(code: err.code, reason: err.reason)
            return
        }
        if let abort = scriptAbort {
            let err = appChanged("cli.pick.err.appChangedRun.error")
            abort(err.code, err.reason)
        }
    }

    /// The front app changed under a session: the person switched it (`CHANGED_BY_PERSON`, the reply then says what
    /// they changed) when they were using the computer just now; otherwise the read is stale.
    private func appChanged(_ key: String) -> CLIPickListError {
        guard personIsActive else { return CLIPickListError(code: "STALE_ELEMENT", reason: Self.cliMsg(key)) }
        let app = frontmost().map(displayName) ?? Self.cliMsg("cli.pick.appUnnamed.label")
        return Self.changedByPerson(Self.cliMsg("cli.pick.changed.app.label", ["app": app]))
    }

    // MARK: Target Resolution (Sticky Pin & `--app` Support)

    package func isSelfApp(_ app: AppRef) -> Bool {
        app.pid == ownPid || app.bundle == Configuration.selfApp
    }

    package func candidateRunningApps() -> [AppRef] {
        var seen = Set<ProcessID>()
        var out: [AppRef] = []
        if let front = frontmost(), !isSelfApp(front) {
            seen.insert(front.pid)
            out.append(front)
        }
        for app in runningApps() where !isSelfApp(app) && !seen.contains(app.pid) {
            seen.insert(app.pid)
            out.append(app)
        }
        return out
    }

    package func isAppStillRunning(_ target: AppRef) -> Bool {
        if frontmost()?.pid == target.pid { return true }
        if runningApps().contains(where: { $0.pid == target.pid }) { return true }
        if isBrowser(target.bundle), webBridge?.peer(forApp: target.pid) != nil { return true }
        return false
    }

    package func makeAppRef(_ app: AppRef) -> CLIPickAppRef {
        CLIPickAppRef(
            pid: app.pid,
            name: displayName(app),
            bundle: app.bundle,
            isWebBridge: isBrowser(app.bundle) && webBridge?.peer(forApp: app.pid) != nil
        )
    }

    /// `--app` / `pick target <app>`: a running app by bundle id or name, case-insensitively. Exact first, then one
    /// that contains the words; more than one refuses with the candidates. No built-in alias table (no app is special).
    package func matchApp(query rawQuery: String) -> Result<AppRef, CLIPickListError> {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = query.lowercased()
        if lower == "previous" || lower == "prev" {
            if let prev = previousApp, isAppStillRunning(prev) {
                return .success(prev)
            }
            return .failure(CLIPickListError(code: "NOT_FOUND", reason: Self.cliMsg("cli.pick.err.noPreviousApp.error")))
        }
        let candidates = candidateRunningApps()
        let keys: (AppRef) -> [String] = { [$0.bundle?.lowercased() ?? "", $0.name?.lowercased() ?? ""] }
        let exact = candidates.filter { keys($0).contains(lower) }
        let partial = candidates.filter { app in keys(app).contains { !$0.isEmpty && $0.contains(lower) } }
        for found in [exact, partial] where !found.isEmpty {
            if found.count == 1 { return .success(found[0]) }
            let names = found.map(displayName).joined(separator: ", ")
            return .failure(CLIPickListError(code: "AMBIGUOUS_TARGET", reason: Self.cliMsg("cli.pick.err.appAmbiguous.error", ["query": query, "matches": names])))
        }
        let available = candidates.prefix(12).map(displayName).joined(separator: ", ")
        return .failure(CLIPickListError(code: "NOT_FOUND", reason: Self.cliMsg("cli.pick.err.appNotFound.error", ["query": query, "running": available])))
    }

    /// The words the reply adds when `--app <query>` was not the bound app's own name or bundle id: which app it is.
    package func appMatchNote(query: String?, bound: AppRef) -> String? {
        guard let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else { return nil }
        let lower = query.lowercased()
        if bound.name?.lowercased() == lower || bound.bundle?.lowercased() == lower { return nil }
        return Self.cliMsg("cli.pick.appMatched.status", ["query": query, "app": displayName(bound)])
    }

    package func resolveTarget(appQuery: String?, forScroll: Bool = false) -> Result<(app: AppRef, pinned: Bool), CLIPickListError> {
        if let appQuery, !appQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return matchApp(query: appQuery).map { ($0, false) }
        }
        if let pinned = pinnedApp {
            if isAppStillRunning(pinned) {
                return .success((pinned, true))
            }
            let name = displayName(pinned)
            pinnedApp = nil
            return .failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.pinnedExited.error", ["app": name])))
        }
        guard let front = frontmost() else {
            let key = forScroll ? "cli.pick.err.selfOrNoneScroll.error" : "cli.pick.err.noFront.error"
            return .failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg(key)))
        }
        guard !isSelfApp(front) else {
            let key = forScroll ? "cli.pick.err.selfOrNoneScroll.error" : "cli.pick.err.selfFront.error"
            return .failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg(key)))
        }
        return .success((front, false))
    }

    /// The name the person reads for an app.
    package func displayName(_ app: AppRef) -> String {
        app.name ?? app.bundle ?? Self.cliMsg("cli.pick.appPid.label", ["pid": app.pid])
    }

    /// One bring-forward waiting for the system to report the app in front.
    package struct PendingActivation {
        package let id: Int
        package let pid: ProcessID
        package let name: String
        package let done: (Result<Void, CLIPickListError>) -> Void
    }

    /// Ensures `target` is frontmost before performing a UI action (click / fill / scroll / run). Instant when it already
    /// is. Otherwise the bring-forward is announced (glow pulse, cue, log line; never silent), asked for once, and
    /// answered by the front-app notification (`frontmostDidChange`). Two one-shot timers only: the escalation to
    /// LaunchServices for the live activator, and the deadline `timing.activationTimeout`. No polling. `why`: the call's.
    package func ensureFrontmost(target: AppRef, why: String? = nil, onProgress: ((String) -> Void)? = nil, _ done: @escaping (Result<Void, CLIPickListError>) -> Void) {
        if frontmost()?.pid == target.pid {
            done(.success(()))
            return
        }
        if let stale = pendingActivation { settleActivation(stale.id, ok: false) }
        activationSerial += 1
        let id = activationSerial
        pendingActivation = PendingActivation(id: id, pid: target.pid, name: displayName(target), done: done)
        activatingTargetPid = target.pid
        announceActivation(target, why: why) { [self] announced in
            guard pendingActivation?.id == id else { return }
            switch announced {
            case .failure(let err): settleActivation(id, ok: false, error: err)
            case .success(let proof): releaseActivation(proof, target: target, id: id, onProgress: onProgress)
            }
        }
    }

    /// The bring-forward waits while the person works, like every Agent action; a takeover or cancel meanwhile
    /// refuses it (it has no session to answer for it).
    private func releaseActivation(_ proof: Announced, target: AppRef, id: Int, onProgress: ((String) -> Void)?) {
        let live = { [weak self] in self?.pendingActivation?.id == id }
        let stop: (String, String) -> Void = { [weak self] code, reason in
            self?.settleActivation(id, ok: false, error: CLIPickListError(code: code, reason: reason))
        }
        releaseWhenStill(isLive: live, onProgress: onProgress, onStop: stop) { [self] end in
            guard pendingActivation?.id == id else { return }
            if case .released = end, let away = controllerStillAllows(controllerVerdict(app: target)) {
                settleActivation(id, ok: false, error: away)
                return
            }
            switch end {
            case .released: bringForward(proof, target: target, id: id)
            case .busy: settleActivation(id, ok: false, error: Self.personBusy())
            }
        }
    }

    /// Ends bring-forward `id` (a later one, or one already ended, is left alone).
    package func settleActivation(_ id: Int, ok: Bool, error: CLIPickListError? = nil) {
        guard let pending = pendingActivation, pending.id == id else { return }
        pendingActivation = nil
        activatingTargetPid = nil
        if ok {
            presence?.stepEnded(.done(nil))
            pending.done(.success(()))
        } else {
            pending.done(.failure(error ?? CLIPickListError(code: "ACTIVATE_FAILED",
                                                            reason: Self.cliMsg("cli.pick.err.activateFailed.error", ["app": pending.name]))))
        }
    }

    /// `dsctl pick target [<app> | clear]`. Binding an app (not a browser read through the extension) switches its
    /// accessibility tree on once (`prepare`, the adapter's only writer outside actions) and the reply says what it did.
    package func pickTarget(query: String?, clear: Bool, _ done: @escaping (Result<CLIPickTargetInfo, CLIPickListError>) -> Void) {
        onMain { [self] in
            var bound: AppRef?
            if clear {
                pinnedApp = nil
            } else if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                switch matchApp(query: query) {
                case .failure(let err):
                    done(.failure(err))
                    return
                case .success(let matched):
                    pinnedApp = matched
                    bound = matched
                }
            }
            if let pinned = pinnedApp, !isAppStillRunning(pinned) {
                pinnedApp = nil
            }
            guard let bound, pinnedApp?.pid == bound.pid, !isBrowser(bound.bundle), let ax = axSource else {
                done(.success(targetInfo(prepared: nil)))
                return
            }
            ax.prepare(pid: bound.pid) { [self] result in
                onMain { done(.success(self.targetInfo(prepared: Self.prepared(result)))) }
            }
        }
    }

    package func targetInfo(prepared: CLIPickPrepared?) -> CLIPickTargetInfo {
        let front = frontmost().flatMap { isSelfApp($0) ? nil : makeAppRef($0) }
        let prev = previousApp.flatMap { isAppStillRunning($0) && !isSelfApp($0) ? makeAppRef($0) : nil }
        return CLIPickTargetInfo(pinned: pinnedApp.map(makeAppRef), frontmost: front, previous: prev,
                                 running: candidateRunningApps().map(makeAppRef), prepared: prepared)
    }

    package static func prepared(_ result: PickPrepareResult) -> CLIPickPrepared {
        switch result {
        case .notNeeded: return .notNeeded
        case .alreadyDone: return .alreadyDone
        case .switched(let accepted): return accepted ? .switched : .refused
        }
    }
}
