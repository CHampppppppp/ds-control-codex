import Foundation

/// GO-3: `dsctl go`, the program from standard input. It is parsed here
/// (`GoParser`), sent to the App as the run's steps line by line, and answered in the run's own shape (`PickDescriber.go`).
/// The App walks it as far as it gets (state/PickScriptRun.swift in ds-pad).
package enum CLIGo {
    static let commands: [CLICommand] = [
        .act("go", usage(), options: ["--app"], most: 0, changesConfig: false, screenAct: true) { c, done in
            try run(c, done: done)
        },
    ]

    /// What stands before and after a program. PowerShell has no here-document, and Windows PowerShell sends every
    /// character outside ASCII as `?` until it is told otherwise.
    package static func around(on system: KeyCatalog.System = .current) -> (begin: String, end: String) {
        system == .win ? (AgentDoor.utf8 + "\n@'", "'@ | dsctl go") : ("dsctl go <<'EOF'", "EOF")
    }
    package static func usage(on system: KeyCatalog.System = .current) -> String {
        "dsctl go [--app A]  " + (system == .win ? "after  @'⏎ … ⏎'@ |" : "<<'EOF' … EOF")
    }
    /// Said with it on Windows, where an Agent may also have Git's shell.
    package static let windowsNote = "(this is PowerShell, which has no `<<'EOF'`: keep the first line, or every character outside ASCII arrives as `?`, and keep `@'` and `'@` at the start of their lines; only in Git Bash write `dsctl go <<'EOF'` … `EOF`)"

    static func run(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard let lines = call.request.lines else {
            throw CLIProblem("USAGE", subject: "go", [L10n.t("cli.go.noInput.error"), CLIHelp.usageLine("go")])
        }
        let (program, steps, plan) = prepare(lines: lines)
        if steps.isEmpty, let failure = program.failure {
            // Nothing to run (only comments, or nothing at all): said in the run's shape, without asking the App.
            let report = CLIPickRunReport(totalSteps: 0, completed: [], failure: CLIPickRunFailure(
                step: 1, raw: failure.raw, code: failure.code, reason: failure.reason, hint: failure.hint))
            let only = [CLIPickRunStep(index: 1, raw: failure.raw, kind: .refuse(code: failure.code, reason: failure.reason, hint: failure.hint),
                                       line: failure.line)]
            done(PickDescriber.go(.ran(report), plan: plan, steps: only))
            return
        }
        let service = try call.service(CLIPickService.self, for: L10n.t("cli.pick.what.label"))
        let request = CLIPickRunRequest(steps: steps, agent: call.request.agent, app: call.args.app, go: plan)
        CLIPick.sharingPage(service, done, locked: { PickDescriber.goRefused($0, plan: plan, steps: steps) }) { answer in
            service.pickRun(request, onProgress: call.onProgress) { outcome in
                L10n.using(CLIEngine.language) { answer(PickDescriber.go(outcome, plan: plan, steps: steps)) }
            }
        }
    }

    /// The numbers of the written lines (not blank, not comments), as the parser counts them.
    package static func writtenLines(_ lines: [String]) -> [Int] {
        lines.enumerated().compactMap { offset, raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.isEmpty || line.hasPrefix("#") ? nil : offset + 1
        }
    }

    /// The program as the run's steps, in written order. The structures of the small state machine (GO-4) become
    /// jumps between the steps (`branch`, `jump`, `loop`, `loopEnd`); the rules' bodies follow the program's own steps,
    /// each closed by `ruleEnd`. The line written wrong comes last of the program's own steps, as a step that fails.
    package static func steps(_ program: GoProgram) -> [CLIPickRunStep] { compile(program).steps }

    /// The steps, and the plan that goes with them.
    package static func compile(_ program: GoProgram, writtenLines: [Int] = []) -> (steps: [CLIPickRunStep], plan: CLIGoPlan) {
        var steps: [CLIPickRunStep] = []
        var structured = false
        @discardableResult
        func add(line: Int, raw: String, optional: Bool = false, why: String? = nil, _ kind: CLIPickRunStepKind) -> Int {
            steps.append(CLIPickRunStep(index: steps.count + 1, raw: raw, kind: kind, why: why, line: line, optional: optional))
            return steps.count - 1
        }
        func emit(_ statements: [GoStatement]) {
            for statement in statements {
                let line = statement.line, raw = statement.raw, why = statement.why
                switch statement.kind {
                case .action(let action):
                    add(line: line, raw: raw, optional: statement.optional, why: why, kind(action))
                case .stop(let text):
                    add(line: line, raw: raw, why: why, .stop(text))
                case .fail(let text):
                    add(line: line, raw: raw, why: why, .fail(text))
                case let .ifBlock(condition, then, otherwise, elseLine, _):
                    structured = true
                    let branch = add(line: line, raw: raw, why: why, .branch(condition, otherwise: 0))
                    emit(then)
                    if let otherwise {
                        let jump = add(line: elseLine ?? line, raw: "else", .jump(to: 0))
                        steps[branch].kind = .branch(condition, otherwise: steps.count)
                        emit(otherwise)
                        steps[jump].kind = .jump(to: steps.count)
                    } else {
                        steps[branch].kind = .branch(condition, otherwise: steps.count)
                    }
                case let .repeatBlock(rounds, body, endLine):
                    structured = true
                    loop(line: line, raw: raw, why: why, .times(rounds), body: body, endLine: endLine)
                case let .untilBlock(condition, rounds, body, endLine):
                    structured = true
                    loop(line: line, raw: raw, why: why, .until(condition, rounds: rounds), body: body, endLine: endLine)
                case .rule:
                    structured = true   // after the program's own steps
                }
            }
        }
        func loop(line: Int, raw: String, why: String?, _ loop: CLIGoLoop, body: [GoStatement], endLine: Int) {
            let head = add(line: line, raw: raw, why: why, .loop(loop, exit: 0))
            emit(body)
            add(line: endLine, raw: "end", .loopEnd(head: head))
            steps[head].kind = .loop(loop, exit: steps.count)
        }

        emit(program.statements)
        if let failure = program.failure, failure.line > 0 {
            add(line: failure.line, raw: failure.raw, .refuse(code: failure.code, reason: failure.reason, hint: failure.hint))
        }
        let mainSteps = steps.count
        var rules: [CLIGoRule] = []
        for statement in program.rules {
            guard case let .rule(condition, body, endLine) = statement.kind else { continue }
            rules.append(CLIGoRule(line: statement.line, raw: statement.raw, condition: condition, start: steps.count))
            emit(body)
            add(line: endLine, raw: "end", .ruleEnd)
        }
        return (steps, CLIGoPlan(writtenLines: writtenLines, rules: rules, mainSteps: mainSteps, structured: structured))
    }

    /// `dsctl go`'s text, read: the program, its steps and its plan.
    package static func prepare(lines: [String]) -> (program: GoProgram, steps: [CLIPickRunStep], plan: CLIGoPlan) {
        let program = GoParser.parse(lines: lines)
        let compiled = compile(program, writtenLines: writtenLines(lines))
        return (program, compiled.steps, compiled.plan)
    }

    static func kind(_ action: GoAction) -> CLIPickRunStepKind {
        switch action {
        case let .element(target, action, text): return .target(target, action: action, text: text)
        case .input(let input): return .input(input)
        case let .drag(source, end, speed): return .drag(source, to: end, speed: speed)
        case let .scroll(direction, pages, within): return .scrollIn(direction: direction, pages: pages, within: within)
        case let .wait(target, timeout): return .waitFor(target, timeout: timeout)
        case .pause(let ms): return .pause(milliseconds: ms)
        case .look: return .look
        }
    }
}
