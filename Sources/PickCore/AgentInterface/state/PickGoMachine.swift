// GO-4: the small state machine of `dsctl go`.
//
// The structures arrive as jumps between the run's steps (`CLIGo.compile`): `branch` (`if`), `jump` (`else`), `loop` /
// `loopEnd` (`repeat`, `until`) and `ruleEnd` (the end of an `on` rule's body, which follows the program's own steps).
// Conditions are read off the element table the run keeps up to date (the same refresh a line naming an element by
// name gets); nothing else is read. Before every step that does something, the rules are checked; a rule that holds
// runs its body first, then the run comes back to that step and checks again.
//
// A step the machine runs is the same step as a line written on its own: it goes through `run` in PickScriptRun, with
// the same tier, the same check before it and the same feel. Nothing here has a feel of its own.
//
// Limits (`GoRegistry`): actions performed, the whole run's time, how often each rule fires, and a loop round that
// changed nothing on screen (`NO_PROGRESS`).
import DSConfig
import Foundation
import DSBase
import DSProtocol
import DSRuntime
import PAL

/// What the machine keeps while a program runs.
package struct GoMachine {
    /// When the program's first step began.
    package var startedAt: Date?
    /// Steps that did something (actions, scrolls, waits, pauses, looks), loops and rules included.
    package var actions = 0
    /// Loop head → rounds begun since the loop was last entered.
    package var rounds: [Int: Int] = [:]
    /// Loop head → the screen as the current round began.
    package var prints: [Int: String] = [:]
    /// A loop's `end` is sending the run back to this head (a new round, not a new entry).
    package var returningTo: Int?
    /// Rule (by its place in the plan) → times it fired.
    package var fires: [Int: Int] = [:]
    /// A rule's body is running: which rule, and the step it fired before.
    package var inRule: (rule: Int, resume: Int)?
    /// The rules were checked for this step and none held: it runs now.
    package var rulesClearFor: Int?
    /// Loop head → its trace.
    package var loops: [Int: CLIGoLoopTrace] = [:]
}

/// A condition, read off the element table.
package enum GoTruth {
    case holds(Bool)
    case failed(CLIPickRunFailure)
}

extension PickScriptRun {
    /// The program's own steps; the rules' bodies come after them.
    package var mainSteps: Int { request.go?.mainSteps ?? total }
    package var rules: [CLIGoRule] { request.go?.rules ?? [] }

    /// Before a step: the run's limits, the structures, then the rules. True: the step does something and runs now.
    package func machineLetsRun(_ step: CLIPickRunStep, at idx: Int) -> Bool {
        let now = service.now()
        let started = machine.startedAt ?? now
        machine.startedAt = started
        if now.timeIntervalSince(started) > GoRegistry.maxRunSeconds {
            stopMachine(step, "TIME_LIMIT", AgentPickService.cliMsg("cli.go.err.timeLimit.error", ["max": Int(GoRegistry.maxRunSeconds)]),
                        hint: AgentPickService.cliMsg("cli.go.limit.hint"))
            return false
        }
        if step.kind.isControl {
            control(step, at: idx)
            return false
        }
        switch step.kind {
        case .stop, .fail, .refuse: return true
        default: break
        }
        if machine.inRule == nil, !rules.isEmpty, machine.rulesClearFor != idx {
            checkRules(before: step, at: idx)
            return false
        }
        machine.rulesClearFor = nil
        if machine.actions >= GoRegistry.maxActions {
            stopMachine(step, "TOO_MANY_ACTIONS", AgentPickService.cliMsg("cli.go.err.tooManyActions.error", ["max": GoRegistry.maxActions]),
                        hint: AgentPickService.cliMsg("cli.go.limit.hint"))
            return false
        }
        machine.actions += 1
        return true
    }

    /// The machine stops the run on this step; a `~` on it does not pass it over.
    package func stopMachine(_ step: CLIPickRunStep, _ code: String, _ reason: String, hint: String?) {
        finish(failure: CLIPickRunFailure(step: step.index, raw: step.raw, code: code, reason: reason, hint: hint))
    }

    // MARK: Structures

    package func control(_ step: CLIPickRunStep, at idx: Int) {
        switch step.kind {
        case let .jump(to):
            runStep(to)
        case let .branch(condition, otherwise):
            refreshStepSnapshot(for: step) { [self] fresh in
                switch truth(condition, in: fresh, step: step) {
                case .failed(let failure): finish(failure: failure)
                case .holds(let yes): runStep(yes ? idx + 1 : otherwise)
                }
            }
        case let .loop(loop, exit):
            loopHead(step, at: idx, loop, exit: exit)
        case let .loopEnd(head):
            machine.returningTo = head
            runStep(head)
        case .ruleEnd:
            guard let rule = machine.inRule else { runStep(idx + 1); return }
            machine.inRule = nil
            runStep(rule.resume)
        default:
            runStep(idx + 1)
        }
    }

    /// A loop's head, on entry and after every round: the condition, the rounds, and whether the round changed anything.
    package func loopHead(_ step: CLIPickRunStep, at idx: Int, _ loop: CLIGoLoop, exit: Int) {
        let returning = machine.returningTo == idx
        machine.returningTo = nil
        let word = step.raw.split(separator: " ").first.map(String.init) ?? step.raw
        if !returning {
            machine.rounds[idx] = 0
            machine.prints[idx] = nil
            var trace = machine.loops[idx] ?? CLIGoLoopTrace(line: step.line, word: word)
            trace.met = false
            machine.loops[idx] = trace
        }
        refreshStepSnapshot(for: step) { [self] fresh in
            let print = Self.fingerprint(fresh)
            if case let .until(condition, _) = loop {
                switch truth(condition, in: fresh, step: step) {
                case .failed(let failure):
                    finish(failure: failure)
                    return
                case .holds(true):
                    machine.loops[idx]?.met = true
                    runStep(exit)
                    return
                case .holds(false):
                    break
                }
            }
            let done = machine.rounds[idx] ?? 0
            if case .times = loop, done >= loop.rounds {
                runStep(exit)
                return
            }
            if returning, machine.prints[idx] == print {
                stopMachine(step, "NO_PROGRESS", AgentPickService.cliMsg("cli.go.err.noProgress.error", ["round": done]),
                            hint: AgentPickService.cliMsg("cli.go.noProgress.hint"))
                return
            }
            if done >= loop.rounds {
                stopMachine(step, "NOT_MET", AgentPickService.cliMsg("cli.go.err.notMet.error", ["rounds": done]),
                            hint: AgentPickService.cliMsg("cli.go.notMet.hint"))
                return
            }
            machine.rounds[idx] = done + 1
            machine.prints[idx] = print
            machine.loops[idx]?.rounds += 1
            runStep(idx + 1)
        }
    }

    // MARK: Rules

    /// Before a step that does something: the first rule that holds runs its body, then the step is checked again.
    package func checkRules(before step: CLIPickRunStep, at idx: Int) {
        refreshStepSnapshot(for: step) { [self] fresh in
            for (i, rule) in rules.enumerated() {
                switch truth(rule.condition, in: fresh, step: step) {
                case .failed(let failure):
                    finish(failure: failure)
                    return
                case .holds(false):
                    continue
                case .holds(true):
                    let fired = machine.fires[i] ?? 0
                    guard fired < GoRegistry.maxRuleFires else {
                        stopMachine(step, "RULE_LIMIT", AgentPickService.cliMsg("cli.go.err.ruleLimit.error", [
                            "rule": rule.raw, "line": rule.line, "max": GoRegistry.maxRuleFires,
                        ]), hint: AgentPickService.cliMsg("cli.go.ruleLimit.hint"))
                        return
                    }
                    machine.fires[i] = fired + 1
                    machine.inRule = (i, idx)
                    runStep(rule.start)
                    return
                }
            }
            machine.rulesClearFor = idx
            runStep(idx)
        }
    }

    // MARK: Conditions

    /// A condition, read off this read of the screen. A state of an element named by name needs exactly one match.
    package func truth(_ condition: GoCondition, in snapshot: LoadedSnapshot, step: CLIPickRunStep) -> GoTruth {
        switch condition {
        case .shown(let name):
            return .holds(!AgentPickService.findMatches(Self.query(name), in: snapshot).isEmpty)
        case .notShown(let name):
            return .holds(AgentPickService.findMatches(Self.query(name), in: snapshot).isEmpty)
        case let .state(target, state):
            let entry: TargetEntry?
            if let id = target.elementID(lastGeneration: agentGeneration) {
                let mapped = mappedId(id) ?? id
                entry = snapshot.entries.first { $0.cli.id == mapped }
            } else if case let .name(name) = target {
                let query = Self.query(name)
                let matches = AgentPickService.findMatches(query, in: snapshot)
                if matches.count > 1 {
                    return .failed(AgentPickService.ambiguousFailure(step: step, query: query, matches: matches, go: true))
                }
                entry = matches.first
            } else {
                entry = nil
            }
            guard let entry else { return .holds(false) }
            if state == "focused" { return .holds(entry.cli.focused) }
            return .holds((entry.cli.state ?? "").lowercased() == state.lowercased())
        case .app(let name):
            let wanted = name.lowercased()
            let names = [snapshot.appName, snapshot.bundle].compactMap { $0?.lowercased() }
            return .holds(names.contains { $0 == wanted || $0.contains(wanted) })
        case .page(let text):
            let wanted = text.lowercased()
            let page = [snapshot.pageTitle, snapshot.pageURL].compactMap { $0?.lowercased() }
            return .holds(page.contains { $0.contains(wanted) })
        }
    }

    /// The screen as one string: two equal prints mean nothing on screen changed (element, value, state, focus, place).
    package static func fingerprint(_ snapshot: LoadedSnapshot) -> String {
        var parts = [snapshot.pageURL ?? "", snapshot.pageTitle ?? ""]
        for entry in snapshot.entries {
            let el = entry.cli
            parts.append([el.kind, el.label, el.state ?? "", el.focused ? "focused" : "", el.valuePreview ?? "", "\(entry.rect)"]
                .joined(separator: "\u{1F}"))
        }
        return parts.joined(separator: "\u{1E}")
    }

    // MARK: Trace

    package func machineTrace() -> CLIGoTrace {
        CLIGoTrace(
            actions: machine.actions,
            loops: machine.loops.values.sorted { $0.line < $1.line },
            rules: rules.enumerated().map { i, rule in CLIGoRuleTrace(line: rule.line, raw: rule.raw, fires: machine.fires[i] ?? 0) },
            resumeLine: machine.inRule.map { request.steps[$0.resume].line })
    }
}
