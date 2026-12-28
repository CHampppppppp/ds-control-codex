// PICK-EGO state: one `dsctl pick run` or `dsctl go` in progress. Each step goes through the single path (beginAct /
// beginScroll in PickRun); this object only keeps the run's place, checks the environment between steps and builds the
// report.
//
// `dsctl go` (GO-3) walks line by line, as far as it gets: a wrong line fails only
// itself (the lines before it ran), a `~` line's failure is noted and passed over, a line that changes nothing (`s w z
// ?`) gets no reaction time, and after a line that changes something the run waits for the first accessibility change
// (at most `GoRegistry.settleSeconds`). ○ stops it after the line in hand (`STOPPED_BY_PERSON`); a locked screen stops
// it at once (`SCREEN_LOCKED`, state/PickScreenLock.swift).
//
// The small state machine (GO-4, §五) is in state/PickGoMachine.swift: its structures arrive as jumps between the
// steps, and each step that does something still goes through `run` below, exactly as a line written on its own.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class PickScriptRun {
    package typealias LoadedSnapshot = AgentPickService.LoadedSnapshot
    package typealias TargetEntry = AgentPickService.TargetEntry

    package let service: AgentPickService
    package let request: CLIPickRunRequest
    package let baseSnapshot: LoadedSnapshot
    package let onProgress: ((String) -> Void)?
    package let done: (CLIPickOutcome) -> Void
    package let initialAxById: [String: Int]
    package let stepDelay: Double?

    package var currentSnapshot: LoadedSnapshot
    package var completed: [CLIPickRunStepResult] = []
    package var finished = false
    package var currentStepIdx = 0
    /// An act or scroll step has been handed to the single path and has not answered yet.
    package var stepInFlight = false
    /// F1: a stop that came while a step was performing; the step answers first (what it really did), then the run stops.
    package var pendingStop: (code: String, reason: String)?
    /// `dsctl go`: the generation the Agent last read, for a line that names an element by its index (`7`).
    package let agentGeneration: Int
    /// `dsctl go`: what happened to the lines so far.
    package var detail = CLIGoDetail()
    /// `dsctl go` `?`: the read the next look's changes are counted from.
    package var isGo: Bool { request.go != nil }
    /// GO-4: loops, rules, limits and the trace (state/PickGoMachine.swift).
    package var machine = GoMachine()
    /// GO-5: lines that changed something so far (their place on the speed curve), and the reaction time of the one
    /// in hand (state/PickGoFeel.swift).
    package var paced = 0
    package var goLead = GoPace.floor

    package var total: Int { request.steps.count }

    package init(service: AgentPickService, request: CLIPickRunRequest, baseSnapshot: LoadedSnapshot, agentGeneration: Int? = nil,
         onProgress: ((String) -> Void)?, done: @escaping (CLIPickOutcome) -> Void) {
        self.service = service
        self.request = request
        self.baseSnapshot = baseSnapshot
        self.agentGeneration = agentGeneration ?? baseSnapshot.generation
        self.onProgress = onProgress
        self.done = done
        initialAxById = Dictionary(uniqueKeysWithValues: baseSnapshot.entries.compactMap { e in e.axIdentity.map { (e.cli.id, $0) } })
        stepDelay = service.effectiveStepDelay(override: request.stepDelay)
        currentSnapshot = baseSnapshot
    }

    package func start() {
        service.scriptAbort = { [weak self] code, reason in self?.abort(code: code, reason: reason) }
        if isGo {
            service.scriptPersonStop = { [weak self] in self?.stopByPerson() }
            beginFeel()   // GO-5: go-start, the tier's light (state/PickGoRunFeel.swift)
        }
        runStep(0)
    }

    // MARK: Ending

    package func abort(code: String, reason: String) {
        guard !finished, let step = currentStepIdx < total ? request.steps[currentStepIdx] : request.steps.last else { return }
        // A locked screen does not wait for the step in hand: its input is already shut (Desktop.submit), and the
        // person is not there to see the rest of it.
        if stepInFlight, code != AgentPickService.screenLockedCode { pendingStop = (code, reason); return }
        if let current = service.active {
            service.clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
            service.active = nil
        }
        finish(failure: CLIPickRunFailure(step: step.index, raw: step.raw, code: code, reason: reason),
               noRefresh: code == AgentPickService.screenLockedCode)
    }

    /// ○ during a `go` run: the line in hand finishes, then the run stops before the next one.
    package func stopByPerson() {
        guard !finished else { return }
        _ = service.cue(.deny, 0)
        abort(code: "STOPPED_BY_PERSON", reason: AgentPickService.cliMsg("cli.go.err.stoppedByPerson.error"))
    }

    /// The step that performed answered; a stop that came meanwhile ends the run at the next step.
    package func stopIfAsked(after step: CLIPickRunStep) -> Bool {
        guard let stop = pendingStop else { return false }
        guard step.index < total, !(isGo && machine.inRule == nil && step.index >= mainSteps) else { finish(failure: nil); return true }
        let next = request.steps[step.index]
        finish(failure: CLIPickRunFailure(step: next.index, raw: next.raw, code: stop.code, reason: stop.reason))
        return true
    }

    package func fail(_ step: CLIPickRunStep, _ code: String, _ reason: String, other: CLIPickElement? = nil) {
        failed(step, CLIPickRunFailure(step: step.index, raw: step.raw, code: code, reason: reason, otherElement: other))
    }

    /// The step's `why`: a `go` line's is the one written above it; a `pick run` line's its own, else the call's.
    package func why(_ step: CLIPickRunStep) -> String? { step.why ?? request.why }

    /// Why a step was not done, for the strip. `name`: the element it could not tell, or not find.
    package static func miss(_ step: CLIPickRunStep?, _ failure: CLIPickRunFailure, name: String?) -> PickMiss {
        switch step?.kind {
        case .refuse: return PickMiss(PickMiss.badLine, name: "\(step?.line ?? failure.step)")
        case .fail(let text): return PickMiss(PickMiss.programFailed, name: text)
        default: return PickMiss(failure.code, name: name)
        }
    }

    /// A step failed: the run ends there, except a `go` line marked `~`, which is noted and passed over.
    package func failed(_ step: CLIPickRunStep, _ failure: CLIPickRunFailure, name: String? = nil) {
        guard !finished else { return }
        guard isGo, step.optional else { finish(failure: failure, name: name); return }
        stepInFlight = false
        service.presence?.stepEnded(.skipped(Self.miss(step, failure, name: name)), why: why(step))
        detail.skipped.append(CLIGoSkip(line: step.line, raw: step.raw, code: failure.code, reason: failure.reason))
        _ = service.cue(.goSkip, service.goFeel?.lastPan ?? 0)   // GO-5: a soft empty beat
        if stopIfAsked(after: step) { return }
        next(after: step, settle: false)
    }

    /// Every run ends here, so this is where the step it stopped on ends on the strip; the run's own reply adds no row.
    package func finish(failure: CLIPickRunFailure?, name: String? = nil, noRefresh: Bool = false) {
        guard !finished else { return }
        if let failure {
            let step = request.steps.first { $0.index == failure.step }
            service.presence?.stepEnded(.failed(Self.miss(step, failure, name: name)), why: step.flatMap(why) ?? request.why)
        }
        if isGo, request.go?.structured == true { detail.trace = machineTrace() }
        finished = true
        if isGo { endFeel(failure) }   // GO-5: go-done or go-break, and the light
        service.scriptAbort = nil
        service.scriptPersonStop = nil
        service.axChangeWaiters.removeAll()
        let remaining = failure.map { request.steps.dropFirst($0.step).map(\.raw) } ?? []
        let total = total, completed = completed
        let goDetail = isGo ? detail : nil
        // A locked screen is not read (a line that ended on it, a drag cancelled by it, included).
        let locked = noRefresh || failure?.code == AgentPickService.screenLockedCode
        service.deliverActWithDelta(before: baseSnapshot, noRefresh: locked || request.noRefresh, build: { delta in
            .ran(CLIPickRunReport(totalSteps: total, completed: completed, failure: failure, remaining: remaining, delta: delta, go: goDetail))
        }, done: done)
    }

    // MARK: Steps

    package func runStep(_ idx: Int) {
        // `go`: the program ends with its own steps; the rules' bodies after them run only when a rule fires.
        let end = isGo && machine.inRule == nil ? mainSteps : total
        guard !finished, idx < end else {
            if !finished { finish(failure: nil) }
            return
        }
        currentStepIdx = idx
        let step = request.steps[idx]
        // GO-4: the limits, the structures and the rules come first; a step that does something then goes on as below.
        if isGo, !machineLetsRun(step, at: idx) { return }
        if isGo { paceAndFeel(step, at: idx) }   // GO-5
        // The person using the computer does not stop the run: each step's action waits for them to be still
        // (PickHold) right before it is performed.
        verifyEnvironment(for: step) { [self] verified in
            guard !finished else { return }
            currentSnapshot = verified
            run(step)
        }
    }

    package func run(_ step: CLIPickRunStep) {
        switch step.kind {
        case let .act(ids, action, text):
            guard let resolved = resolveIds(ids, step: step) else { return }
            act(step, ids: resolved, action: action, text: text, snapshot: currentSnapshot)
        case let .focusedInput(action, text):
            refreshStepSnapshot(for: step) { [self] fresh in
                guard let focused = fresh.entries.first(where: { $0.cli.focused && $0.cli.kind == "input" }) else {
                    fail(step, "NO_FOCUSED_INPUT", AgentPickService.cliMsg("cli.pick.noFocusedInput.error"))
                    return
                }
                act(step, ids: [focused.cli.id], action: action, text: text, snapshot: fresh)
            }
        case let .scroll(direction, pages, within):
            scroll(step, direction: direction, pages: pages, within: within)
        case let .input(input):
            self.input(step, input)
        case let .find(kind, label, action, text, position, state):
            refreshStepSnapshot(for: step) { [self] fresh in
                let query = PickFindQuery(kind: kind, label: label, position: position, state: state)
                guard let match = uniqueMatch(query, in: fresh, step: step) else { return }
                act(step, ids: [match.cli.id], action: action, text: text, snapshot: fresh)
            }
        case let .wait(kind, label, timeout, position, state):
            poll(step, PickFindQuery(kind: kind, label: label, position: position, state: state), timeout: timeout, elapsed: 0)
        case let .target(target, action, text):
            withTarget(target, step: step) { [self] id, snapshot in act(step, ids: [id], action: action, text: text, snapshot: snapshot) }
        case let .waitFor(target, timeout):
            waitFor(target, step: step, timeout: timeout)
        case let .scrollIn(direction, pages, within):
            guard let within else { scroll(step, direction: direction, pages: pages, within: nil); return }
            withTarget(within, step: step) { [self] id, _ in scroll(step, direction: direction, pages: pages, within: id) }
        case let .drag(source, end, speed):
            drag(step, source: source, end: end, speed: speed)   // GO-6: state/PickDrags.swift
        case let .pause(milliseconds):
            if isGo { service.goLight(.waiting(true)) }
            service.after(Double(milliseconds) / 1000) { [self] in
                guard !finished else { return }
                if isGo { service.goLight(.waiting(false)) }
                lineDone(step, tier: nil)
            }
        case .look:
            look(step)
        case let .stop(text):
            detail.done.append(step.line)
            detail.stoppedByProgram = step.line
            detail.stopText = text
            finish(failure: nil)
        case let .fail(text):
            fail(step, "PROGRAM_FAILED", text)
        case let .refuse(code, reason, hint):
            failed(step, CLIPickRunFailure(step: step.index, raw: step.raw, code: code, reason: reason, hint: hint))
        case .branch, .jump, .loop, .loopEnd, .ruleEnd:
            control(step, at: currentStepIdx)
        }
    }

    // MARK: `dsctl go` lines

    /// The element a `go` line names: an index of the generation the Agent read, a full id, or exactly one by name.
    package func withTarget(_ target: GoTarget, step: CLIPickRunStep, _ proceed: @escaping (String, LoadedSnapshot) -> Void) {
        if let id = target.elementID(lastGeneration: agentGeneration) {
            // Not in this read: the single path looks for it once more (PickIdResolve) before refusing it as stale.
            let resolved = mappedId(id) ?? id
            proceed(resolved, currentSnapshot)
            return
        }
        guard case let .name(name) = target else { return }
        refreshStepSnapshot(for: step) { [self] fresh in
            guard let match = uniqueMatch(Self.query(name), in: fresh, step: step) else { return }
            proceed(match.cli.id, fresh)
        }
    }

    /// An id of the base read in the current one (an app element keeps its AX identity across reads).
    package func mappedId(_ id: String) -> String? {
        if currentSnapshot.entries.contains(where: { $0.cli.id == id }) { return id }
        guard let axId = initialAxById[id] else { return nil }
        return currentSnapshot.entries.first(where: { $0.axIdentity == axId })?.cli.id
    }

    package static func query(_ name: GoName) -> PickFindQuery {
        PickFindQuery(kind: name.kind ?? "", label: name.label, position: name.position, state: nil)
    }

    /// `w T [SEC]`: a name waits for exactly one match; an id waits for that element to be listed.
    package func waitFor(_ target: GoTarget, step: CLIPickRunStep, timeout: Double) {
        if case let .name(name) = target {
            poll(step, Self.query(name), timeout: timeout, elapsed: 0)
            return
        }
        guard let id = target.elementID(lastGeneration: agentGeneration) else { return }
        pollElement(step, id: id, timeout: timeout, elapsed: 0)
    }

    package func pollElement(_ step: CLIPickRunStep, id: String, timeout: Double, elapsed: Double) {
        let interval = max(0.05, service.timing.waitPollInterval)
        if elapsed <= 0 {
            let known = (baseSnapshot.entries + currentSnapshot.entries).first { $0.cli.id == id }?.cli.label
            service.announceWait(for: known.flatMap { $0.isEmpty ? nil : $0 }, snapshot: currentSnapshot, why: why(step))
        }
        waitBeat(elapsed: elapsed, interval: interval)
        refreshStepSnapshot(for: step) { [self] _ in
            if mappedId(id) != nil {
                service.presence?.stepEnded(.done(nil))
                waitOver(found: true)
                lineDone(step, tier: nil)
            } else if elapsed + interval > timeout + 1e-9 {
                waitOver(found: false)
                fail(step, "TIMEOUT", AgentPickService.cliMsg("cli.go.err.waitElementTimeout.error", ["id": id]))
            } else {
                service.after(interval) { [self] in pollElement(step, id: id, timeout: timeout, elapsed: elapsed + interval) }
            }
        }
    }

    /// `?`: what changed since the run began, read now, into the reply; the run goes on.
    package func look(_ step: CLIPickRunStep) {
        _ = service.cue(.goLook, service.goFeel?.lastPan ?? 0)   // GO-5: the shutter
        guard let front = service.readBackTarget(baseSnapshot) else {
            detail.looks.append(CLIGoLook(line: step.line, delta: nil, failure: AgentPickService.cliMsg("cli.pick.readBack.noTarget.status")))
            lineDone(step, tier: nil)
            return
        }
        service.captureFresh(front: front, forceRefresh: true) { [self] result in
            service.onMain { [self] in
                guard !finished else { return }
                switch result {
                case .success:
                    if let fresh = service.cached {
                        if fresh.pid == baseSnapshot.pid { currentSnapshot = fresh }
                        let delta = CLIPickDelta.compute(before: service.toCLISnapshot(baseSnapshot), after: service.toCLISnapshot(fresh))
                        detail.looks.append(CLIGoLook(line: step.line, delta: delta))
                    }
                case .failure(let err):
                    detail.looks.append(CLIGoLook(line: step.line, delta: nil, failure: err.reason))
                }
                lineDone(step, tier: nil)
            }
        }
    }

    /// A line that did not go through the single path (a wait, a pause, a look) is done.
    package func lineDone(_ step: CLIPickRunStep, tier: AgentTier?) {
        guard !finished else { return }
        if let tier { completed.append(CLIPickRunStepResult(step: step.index, raw: step.raw, tier: tier, action: "wait", element: nil)) }
        detail.done.append(step.line)
        if stopIfAsked(after: step) { return }
        next(after: step, settle: false)
    }

    /// Handles of the base read mapped onto the current one (an app element keeps its AX identity across reads).
    package func resolveIds(_ ids: [String], step: CLIPickRunStep) -> [String]? {
        var resolved: [String] = []
        for id in ids {
            if currentSnapshot.entries.contains(where: { $0.cli.id == id }) {
                resolved.append(id)
            } else if let axId = initialAxById[id], let match = currentSnapshot.entries.first(where: { $0.axIdentity == axId }) {
                resolved.append(match.cli.id)
            } else {
                fail(step, "STALE_ELEMENT", AgentPickService.cliMsg("cli.pick.err.elementStaleGen.error", ["id": id]))
                return nil
            }
        }
        return resolved
    }

    /// One match, or the run ends saying none or which ones.
    package func uniqueMatch(_ query: PickFindQuery, in snapshot: LoadedSnapshot, step: CLIPickRunStep) -> TargetEntry? {
        let matches = AgentPickService.findMatches(query, in: snapshot)
        if matches.count == 1 { return matches[0] }
        if matches.isEmpty {
            failed(step, CLIPickRunFailure(step: step.index, raw: step.raw, code: "NOT_FOUND", reason: AgentPickService.notFoundReason(query)),
                   name: query.label)
        } else {
            failed(step, AgentPickService.ambiguousFailure(step: step, query: query, matches: matches, go: isGo), name: query.label)
        }
        return nil
    }

    package func poll(_ step: CLIPickRunStep, _ query: PickFindQuery, timeout: Double, elapsed: Double) {
        let interval = max(0.05, service.timing.waitPollInterval)
        if elapsed <= 0 { service.announceWait(for: query.label, snapshot: currentSnapshot, why: why(step)) }
        waitBeat(elapsed: elapsed, interval: interval)
        refreshStepSnapshot(for: step) { [self] fresh in
            let matches = AgentPickService.findMatches(query, in: fresh)
            if matches.count == 1 {
                service.presence?.stepEnded(.done(nil))
                waitOver(found: true)
                let tier = service.permissions.resolve(bundle: fresh.bundle, domain: fresh.domain).effective
                completed.append(CLIPickRunStepResult(step: step.index, raw: step.raw, tier: tier, action: "wait", element: matches[0].cli))
                detail.done.append(step.line)
                if !stopIfAsked(after: step) { advance(tier: tier, after: step) }
            } else if matches.count > 1 {
                waitOver(found: false)
                failed(step, AgentPickService.ambiguousFailure(step: step, query: query, matches: matches, go: isGo), name: query.label)
            } else if elapsed + interval > timeout + 1e-9 {
                waitOver(found: false)
                fail(step, "TIMEOUT", query.kind.isEmpty
                     ? AgentPickService.cliMsg("cli.go.err.waitTimeout.error", ["label": query.label])
                     : AgentPickService.cliMsg("cli.pick.err.waitTimeout.error", ["kind": query.kind, "label": query.label]))
            } else {
                service.after(interval) { [self] in poll(step, query, timeout: timeout, elapsed: elapsed + interval) }
            }
        }
    }

    package func act(_ step: CLIPickRunStep, ids: [String], action: String, text: String?, snapshot: LoadedSnapshot) {
        stepInFlight = true
        let token = service.allocateToken()
        let progress = (step: step.index, total: total)
        let stepDone: (CLIPickOutcome) -> Void = { [self] in stepFinished(step, $0) }
        service.active = AgentPickService.ActiveSession(
            token: token, snapshot: snapshot, tier: nil, kind: .preparing, noRefresh: true,
            stepProgress: progress, directLeadOverride: stepLead, onProgress: onProgress, done: stepDone)
        let actReq = CLIPickActRequest(ids: ids, action: action, text: text, useFocusedInput: false,
                                       why: why(step), agent: request.agent, noRefresh: true)
        // The page was checked just before (page.status); an app step gets the same live probe as a single act.
        service.beginAct(token: token, request: actReq, against: snapshot, skipInitialRefresh: snapshot.source == "web",
                         stepProgress: progress, directLeadOverride: stepLead, onProgress: onProgress, done: stepDone)
    }

    package func scroll(_ step: CLIPickRunStep, direction: String, pages: Int, within: String?) {
        stepInFlight = true
        let token = service.allocateToken()
        let progress = (step: step.index, total: total)
        let scrollReq = CLIPickScrollRequest(direction: direction, pages: pages, why: why(step), agent: request.agent,
                                             within: within)
        let stepDone: (CLIPickOutcome) -> Void = { [self] in stepFinished(step, $0) }
        // `go`: scrolling changes nothing, so it gets no reaction time (§二 5).
        let lead = isGo ? 0 : stepDelay
        service.active = AgentPickService.ActiveSession(token: token, snapshot: currentSnapshot, tier: nil, kind: .preparing,
                                                        stepProgress: progress, directLeadOverride: lead,
                                                        onProgress: onProgress, done: stepDone)
        service.beginScroll(token: token, request: scrollReq, against: currentSnapshot, stepProgress: progress,
                            directLeadOverride: lead, onProgress: onProgress, done: stepDone)
    }

    /// Keys, typed text or clipboard text as one step: the same announcement, tier and hold as on its own.
    package func input(_ step: CLIPickRunStep, _ input: CLIPickInput) {
        stepInFlight = true
        let token = service.allocateToken()
        let progress = (step: step.index, total: total)
        let inputReq = CLIPickInputRequest(input: input, why: why(step), agent: request.agent, noRefresh: true)
        let stepDone: (CLIPickOutcome) -> Void = { [self] in stepFinished(step, $0) }
        service.active = AgentPickService.ActiveSession(token: token, snapshot: currentSnapshot, tier: nil, kind: .preparing, noRefresh: true,
                                                        stepProgress: progress, directLeadOverride: stepLead,
                                                        onProgress: onProgress, done: stepDone)
        service.beginInput(token: token, request: inputReq, against: currentSnapshot, stepProgress: progress,
                           directLeadOverride: stepLead, onProgress: onProgress, done: stepDone)
    }

    /// A step's reply: acted or scrolled moves on; a refusal ends the run with it.
    package func stepFinished(_ step: CLIPickRunStep, _ outcome: CLIPickOutcome) {
        guard !finished else { return }
        stepInFlight = false
        // The same end a single act's reply gives; one that failed ends in `failed` or `finish`, with the run.
        if let end = PickStepEnd.of(outcome), end.missed == nil { service.presence?.stepEnded(end) }
        switch outcome {
        case let .acted(tier, el, action, _, _, _, _, _):
            completed.append(CLIPickRunStepResult(step: step.index, raw: step.raw, tier: tier, action: action, element: el))
            detail.done.append(step.line)
            if !stopIfAsked(after: step) { advance(tier: tier, after: step) }
        case let .scrolled(tier, _, _, _, _, _, _):
            if let latest = service.cached { currentSnapshot = latest }
            completed.append(CLIPickRunStepResult(step: step.index, raw: step.raw, tier: tier, action: "scroll", element: nil))
            detail.done.append(step.line)
            if !stopIfAsked(after: step) { advance(tier: tier, after: step) }
        case let .sent(tier, input, sent, delta):
            // Keys stopped part way (the app changed, a stop): the run stops there and says how many went.
            if case .keys(let combos) = input, sent < combos.count {
                fail(step, "CHANGED_BY_PERSON", AgentPickService.cliMsg("cli.pick.run.keysStopped.error", [
                    "sent": sent, "count": combos.count, "reason": delta?.readBackFailure ?? "",
                ]))
                return
            }
            completed.append(CLIPickRunStepResult(step: step.index, raw: step.raw, tier: tier, action: input.word, element: nil))
            detail.done.append(step.line)
            if !stopIfAsked(after: step) { advance(tier: tier, after: step) }
        case let .scrolledInterrupted(report):
            if let latest = service.cached { currentSnapshot = latest }
            guard let code = report.stopCode else {
                completed.append(CLIPickRunStepResult(step: step.index, raw: step.raw, tier: report.tier, action: "scroll", element: nil))
                detail.done.append(step.line)
                if !stopIfAsked(after: step) { advance(tier: report.tier, after: step) }
                return
            }
            // The step scrolled part way, then stopped: the run stops there and says how far it got.
            let reason = AgentPickService.cliMsg("cli.pick.run.scrollStopped.error", [
                "done": report.pagesDone, "asked": report.pagesAsked, "reason": report.stoppedBy ?? code,
            ])
            fail(step, code, reason)
        case let .refused(code, reason, other, _):
            fail(step, code, reason, other: other)
        case let .ran(report):
            // A step never answers with a whole run; say so rather than skip it.
            fail(step, report.failure?.code ?? "NOT_PICKABLE", report.failure?.reason ?? step.raw)
        }
    }

    package func advance(tier: AgentTier, after step: CLIPickRunStep) {
        guard !finished else { return }
        if isGo { next(after: step, settle: !step.kind.readOnly); return }
        currentStepIdx += 1
        if currentStepIdx >= total {
            finish(failure: nil)
            return
        }
        let gap = tier == .direct ? max(0, service.timing.scriptStepGap) : 0
        if gap <= 0 { runStep(currentStepIdx); return }
        service.after(gap) { [self] in
            guard !finished else { return }
            runStep(currentStepIdx)
        }
    }

    /// `go`: the next line, at once after a line that changed nothing; after one that did, at the first
    /// accessibility change or `GoRegistry.settleSeconds`, whichever comes first.
    package func next(after step: CLIPickRunStep, settle: Bool) {
        guard !finished else { return }
        currentStepIdx = step.index
        if currentStepIdx >= total {
            finish(failure: nil)
            return
        }
        guard settle else { runStep(currentStepIdx); return }
        var moved = false
        // Held strongly: between lines nothing else keeps the run alive (the waiters are cleared when it finishes).
        let go: () -> Void = { [self] in
            guard !moved else { return }
            moved = true
            guard !finished else { return }
            runStep(currentStepIdx)
        }
        service.axChangeWaiters.append(go)
        service.after(GoRegistry.settleSeconds, go)
    }

    // MARK: Between steps

    package func refreshStepSnapshot(for step: CLIPickRunStep, _ proceed: @escaping (LoadedSnapshot) -> Void) {
        guard !finished else { return }
        guard let front = service.frontmost(), front.pid == baseSnapshot.pid, front.bundle == baseSnapshot.bundle else {
            fail(step, "STALE_ELEMENT", AgentPickService.cliMsg("cli.pick.err.appChangedRun.error"))
            return
        }
        service.captureFresh(front: front, forceRefresh: true) { [self] res in
            service.onMain { [self] in
                guard !finished else { return }
                guard case .success = res, let fresh = service.cached else {
                    fail(step, "NOT_PICKABLE", AgentPickService.cliMsg("cli.pick.err.noFront.error"))
                    return
                }
                if let tab = baseSnapshot.webTabId, fresh.webTabId != tab {
                    fail(step, "STALE_ELEMENT", AgentPickService.cliMsg("cli.pick.err.tabChangedRun.error"))
                    return
                }
                currentSnapshot = fresh
                proceed(fresh)
            }
        }
    }

    package func verifyEnvironment(for step: CLIPickRunStep, _ proceed: @escaping (LoadedSnapshot) -> Void) {
        guard !finished else { return }
        guard service.stillnessGuard?.checkAllowed() != false else {
            fail(step, "CONTROLLER_STILL", AgentPickService.cliMsg("cli.pick.err.controllerStill.error"))
            return
        }
        guard let front = service.frontmost(), front.pid == baseSnapshot.pid, front.bundle == baseSnapshot.bundle else {
            fail(step, "STALE_ELEMENT", AgentPickService.cliMsg("cli.pick.err.appChangedRun.error"))
            return
        }
        guard let page = service.webPage(for: currentSnapshot) else { proceed(currentSnapshot); return }
        page.read("page.status", fallbackKey: "cli.pick.err.tabReadFailed.error") { [self] reply in
            service.onMain { [self] in
                guard !finished else { return }
                switch reply {
                case .failure(let err): fail(step, err.code, err.reason)
                case .success(let status): pageChecked(step, status: status, proceed)
                }
            }
        }
    }

    /// The page still is the run's tab; its URL and title are brought up to date.
    package func pageChecked(_ step: CLIPickRunStep, status: [String: Any], _ proceed: (LoadedSnapshot) -> Void) {
        if let tab = baseSnapshot.webTabId, let live = (status["tabId"] as? NSNumber)?.intValue, live != tab {
            fail(step, "STALE_ELEMENT", AgentPickService.cliMsg("cli.pick.err.tabChangedRun.error"))
            return
        }
        if let url = status["url"] as? String, url != currentSnapshot.pageURL {
            currentSnapshot.pageURL = url
            currentSnapshot.domain = Configuration.Agent.host(fromPageURL: url)
        }
        if let title = status["title"] as? String { currentSnapshot.pageTitle = title }
        proceed(currentSnapshot)
    }
}

/// `find` / `wait` step's target description.
package struct PickFindQuery {
    package var kind: String
    package var label: String
    package var position: String?
    package var state: String?
}

extension AgentPickService {
    package func startScriptExecution(request: CLIPickRunRequest, baseSnapshot: LoadedSnapshot, agentGeneration: Int? = nil,
                              onProgress: ((String) -> Void)?, done: @escaping (CLIPickOutcome) -> Void) {
        PickScriptRun(service: self, request: request, baseSnapshot: baseSnapshot, agentGeneration: agentGeneration,
                      onProgress: onProgress, done: done).start()
    }

    /// Exact label first, then a label that contains it, then a value that does; within kind, position and state.
    package static func findMatches(_ query: PickFindQuery, in snap: LoadedSnapshot) -> [TargetEntry] {
        let needle = query.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // An empty kind (`go` names without one) matches every kind.
        var byKind = query.kind.isEmpty ? snap.entries : snap.entries.filter { $0.cli.kind.lowercased() == query.kind.lowercased() }
        if let position = query.position?.lowercased(), !position.isEmpty {
            byKind = byKind.filter { $0.cli.position.lowercased() == position }
        }
        if let state = query.state?.lowercased(), !state.isEmpty {
            byKind = state == "focused" ? byKind.filter(\.cli.focused) : byKind.filter { ($0.cli.state ?? "").lowercased() == state }
        }
        let exact = byKind.filter { $0.cli.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle }
        if !exact.isEmpty { return exact }
        let byLabel = byKind.filter { $0.cli.label.lowercased().contains(needle) }
        if !byLabel.isEmpty { return byLabel }
        return byKind.filter { ($0.cli.valuePreview ?? "").lowercased().contains(needle) }
    }

    /// No element matches: the kind is named when the line named one.
    package static func notFoundReason(_ query: PickFindQuery) -> String {
        query.kind.isEmpty ? cliMsg("cli.go.err.notFound.error", ["label": query.label])
            : cliMsg("cli.pick.err.notFound.error", ["kind": query.kind, "label": query.label])
    }

    package static func ambiguousFailure(step: CLIPickRunStep, query: PickFindQuery, matches: [TargetEntry], go: Bool = false) -> CLIPickRunFailure {
        let shown = Array(matches.prefix(5).map(\.cli))
        if go { return goAmbiguousFailure(step: step, query: query, matches: matches, shown: shown) }
        let summary = shown.map { el -> String in
            var meta = el.position
            if let st = el.state, !st.isEmpty { meta += ", \(st)" }
            if el.focused { meta += ", focused" }
            return "\(el.id) \"\(AgentPickService.labelOrUnnamed(el.label))\" (\(meta))"
        }
        let first = shown[0]
        let escaped = (first.label.isEmpty ? query.label : first.label).replacingOccurrences(of: "\"", with: "\\\"")
        let disambig = first.focused ? "--state focused" : "--position \(first.position)"
        let reason = cliMsg("cli.pick.err.ambiguousWithList.error", [
            "count": matches.count, "kind": query.kind, "label": query.label,
            "candidates": summary.joined(separator: "; "), "example": "find \(query.kind) \"\(escaped)\" \(disambig) press",
        ])
        return CLIPickRunFailure(step: step.index, raw: step.raw, code: "AMBIGUOUS_TARGET", reason: reason, candidates: shown)
    }

    /// `go`: the candidates as the Agent would write them next (their ids, which never miss).
    package static func goAmbiguousFailure(step: CLIPickRunStep, query: PickFindQuery, matches: [TargetEntry], shown: [CLIPickElement]) -> CLIPickRunFailure {
        let summary = shown.map { el in "\(el.id) \(el.kind) \"\(labelOrUnnamed(el.label))\" (\(el.position))" }
        let reason = cliMsg("cli.go.err.ambiguous.error", [
            "count": matches.count, "label": query.label, "candidates": summary.joined(separator: "; "),
        ])
        return CLIPickRunFailure(step: step.index, raw: step.raw, code: "AMBIGUOUS_TARGET", reason: reason, candidates: shown,
                                 hint: cliMsg("cli.go.ambiguous.hint", ["id": shown.first?.id ?? ""]))
    }
}
