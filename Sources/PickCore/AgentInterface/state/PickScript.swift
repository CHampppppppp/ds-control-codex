import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// PICK-AGENT W4.3: paced multi-step script runner (`dsctl pick run <file|->`), enforcing all 6 safety invariants:
/// 1. Preflight validation before step 1 (no partial start on invalid ID/action).
/// 2. Per-step frontmost/tab/URL/tier re-check (domain upgrade from `direct` -> `confirm`/`guide` never bypassed).
/// 3. Exact 1-match semantics for `find`/`wait` (0 -> `NOT_FOUND`/`TIMEOUT`, >=2 -> `AMBIGUOUS_TARGET`).
/// 4. Fail-fast with full completed/failed/remaining report + fresh post-run Delta.
/// 5. Exclusive session lock (`BUSY`), `Create + Options` takeover, and `dsctl pick cancel`.
/// 6. Hard-bounded human reaction window (`>= 0.25 s`) for `direct`-tier steps, acts and scrolls alike.
extension AgentPickService {
    package func pickRun(_ request: CLIPickRunRequest, _ done: @escaping (CLIPickOutcome) -> Void) {
        pickRun(request, onProgress: nil, done)
    }

    package func pickRun(_ request: CLIPickRunRequest, onProgress: ((String) -> Void)?, _ reply: @escaping (CLIPickOutcome) -> Void) {
        let asked = request.go.map { "go \($0.total) lines" } ?? "\(request.steps.count) steps"
        let recorded = recording(.run, asked: asked, reply)
        onMain { [self] in
            guard let target = admit(appQuery: request.app, forScroll: false, recorded) else { return }
            // `go`: an index (`7`) is of the generation the Agent last read, whatever the run reads first.
            let agentGeneration = cached?.generation
            let done = noting(appMatchNote(query: request.app, bound: target), recorded)
            // Pure side-effect-free preflight BEFORE switching windows: the id count per step always; explicit `<id>`
            // handles and actions too when a fresh read of `target` is at hand.
            if let failed = Self.preflightIdCounts(request.steps) { done(failed); return }
            if let snap = cached, snap.pid == target.pid, snap.bundle == target.bundle,
               now().timeIntervalSince(snap.capturedAt) <= timing.snapshotTTL {
                if let failed = Self.preflightExplicitScriptSteps(request.steps, against: snap) {
                    done(failed)
                    return
                }
            }

            ensureFrontmost(target: target, why: request.steps.first?.why ?? request.why, onProgress: onProgress) { [self] actRes in
                if case .failure(let err) = actRes {
                    done(.refused(code: err.code, reason: err.reason, otherElement: nil))
                    return
                }
                self.beginPickRun(request: request, front: target, agentGeneration: agentGeneration, onProgress: onProgress, done: done)
            }
        }
    }

    /// More ids in one step than `PickRegistry.maxIdsPerAction`: the run does not start.
    package static func preflightIdCounts(_ steps: [CLIPickRunStep]) -> CLIPickOutcome? {
        for step in steps {
            guard case let .act(ids, _, _) = step.kind, ids.count > PickRegistry.maxIdsPerAction else { continue }
            let msg = cliMsg("cli.pick.err.preflightFailed.error", ["step": step.index, "reason": cliMsg("cli.pick.err.maxThreeIds.error")])
            return .refused(code: "TIER_POLICY", reason: msg, otherElement: nil)
        }
        return nil
    }

    package static func preflightExplicitScriptSteps(_ steps: [CLIPickRunStep], against baseSnapshot: LoadedSnapshot) -> CLIPickOutcome? {
        if let tooMany = preflightIdCounts(steps) { return tooMany }
        for step in steps {
            if case let .act(ids, action, _) = step.kind {
                for id in ids {
                    guard let found = baseSnapshot.entries.first(where: { $0.cli.id == id }) else {
                        let reason = Self.cliMsg("cli.pick.err.elementStaleGen.error", ["id": id])
                        return .refused(code: "STALE_ELEMENT", reason: Self.cliMsg("cli.pick.err.preflightFailed.error", ["step": step.index, "reason": reason]), otherElement: nil)
                    }
                    if let rejected = PickPreflight.validateEntryAction(found, action: action) {
                        return .refused(code: rejected.code, reason: Self.cliMsg("cli.pick.err.preflightFailed.error", ["step": step.index, "reason": rejected.reason]), otherElement: nil)
                    }
                }
            }
        }
        return nil
    }

    package func beginPickRun(request: CLIPickRunRequest, front: AppRef, agentGeneration: Int? = nil, onProgress: ((String) -> Void)?,
                      done: @escaping (CLIPickOutcome) -> Void) {
            let ensureSnapshot: (@escaping (Result<LoadedSnapshot, CLIPickListError>) -> Void) -> Void = { [self] finish in
                if let cached, cached.pid == front.pid, cached.bundle == front.bundle,
                   now().timeIntervalSince(cached.capturedAt) <= timing.snapshotTTL {
                    finish(.success(cached))
                    return
                }
                captureFresh(front: front, forceRefresh: true) { [self] result in
                    switch result {
                    case .failure(let err): finish(.failure(err))
                    case .success:
                        if let snap = self.cached {
                            finish(.success(snap))
                        } else {
                            finish(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.noFront.error"))))
                        }
                    }
                }
            }

            // Lock immediately during preflight capture to prevent concurrent entry
            let initToken = allocateToken()
            active = ActiveSession(token: initToken, snapshot: preparingSnapshot(front: front), tier: nil, kind: .preparing, onProgress: onProgress, done: done)

            ensureSnapshot { [self] snapResult in
                self.onMain {
                    guard self.active?.token == initToken else { return }
                    self.active = nil
                    switch snapResult {
                    case .failure(let err):
                        done(.refused(code: err.code, reason: err.reason, otherElement: nil))
                    case .success(let baseSnapshot):
                        // Invariant 1: Preflight all explicit `<id>` steps against `baseSnapshot` BEFORE step 1 runs.
                        if let failed = Self.preflightExplicitScriptSteps(request.steps, against: baseSnapshot) {
                            done(failed)
                            return
                        }
                        self.startScriptExecution(request: request, baseSnapshot: baseSnapshot, agentGeneration: agentGeneration,
                                                  onProgress: onProgress, done: done)
                    }
                }
            }
    }
}
