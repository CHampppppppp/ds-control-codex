import Foundation

/// `dsctl pick run <file|->`: every line is read and checked before any step runs. A line uses the command line's own
/// grammar (`PickSteps`), without the leading `dsctl pick`.
extension CLIPick {
    private static let scriptUsage = "pick run"

    /// All steps of a script, or the first line that is wrong (`Line N: reason`); empty and over-long scripts refused.
    package static func parseScriptLines(_ lines: [String], defaultWhy: String? = nil) throws -> [CLIPickRunStep] {
        var steps: [CLIPickRunStep] = []
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            do {
                guard let step = try scriptStep(splitScriptTokens(line), defaultWhy: defaultWhy) else { continue }
                steps.append(CLIPickRunStep(index: steps.count + 1, raw: line, kind: step.kind, why: step.why))
            } catch let problem as CLIProblem {
                throw CLIProblem(problem.code, subject: "line \(index + 1)", [
                    L10n.t("cli.pick.run.lineError.error", ["line": index + 1, "error": problem.lines.first ?? CLIHelp.usageLine(scriptUsage)]),
                    CLIHelp.usageLine(scriptUsage),
                ])
            }
        }
        guard !steps.isEmpty else {
            throw PickSteps.refuse("USAGE", scriptUsage, L10n.t("cli.pick.run.noSteps.error"), usage: scriptUsage)
        }
        guard steps.count <= PickRegistry.maxScriptSteps else {
            throw PickSteps.refuse("TOO_LONG", scriptUsage, L10n.t("cli.pick.run.tooManySteps.error", [
                "max": PickRegistry.maxScriptSteps, "count": steps.count,
            ]), usage: scriptUsage)
        }
        return steps
    }

    /// One line's step and its `--why` (the script's own when the line has none); nil for a line with no words.
    static func scriptStep(_ tokens: [String], defaultWhy: String?) throws -> (kind: CLIPickRunStepKind, why: String?)? {
        var words: [String] = []
        var why = defaultWhy
        var within: String?
        var i = 0
        while i < tokens.count {
            let option = tokens[i]
            guard option == "--why" || option == PickRegistry.scrollAreaOption else { words.append(option); i += 1; continue }
            guard i + 1 < tokens.count else { throw CLIProblem("USAGE", [CLIHelp.usageLine(scriptUsage)]) }
            if option == "--why" { why = try PickSteps.why(tokens[i + 1], usage: scriptUsage) } else { within = try PickSteps.within(tokens[i + 1], usage: scriptUsage) }
            i += 2
        }
        guard let first = words.first else { return nil }
        if within != nil, first.lowercased() != "scroll" {
            throw PickSteps.refuse("USAGE", PickRegistry.scrollAreaOption,
                                   L10n.t("cli.pick.run.inOnlyScroll.error", ["option": PickRegistry.scrollAreaOption]), usage: scriptUsage)
        }
        let rest = Array(words.dropFirst())
        if PickVocabulary.isElementID(first) {
            let step = try PickSteps.act(words, usage: scriptUsage)
            return (.act(ids: step.ids, action: step.action, text: step.text), why)
        }
        if PickVocabulary.isMalformedElementID(first) { throw PickSteps.badID(first, usage: scriptUsage) }
        if let input = try PickSteps.input(words, usage: scriptUsage) { return (.input(input), why) }
        switch first.lowercased() {
        case let action where PickRegistry.textActions.contains(action):
            let text = try PickSteps.inputText(rest.joined(separator: " "), action: action, usage: scriptUsage)
            return (.focusedInput(action: action, text: text), why)
        case "scroll":
            let step = try PickSteps.scroll(rest, usage: scriptUsage)
            return (.scroll(direction: step.direction, pages: step.pages, within: within), why)
        case "find":
            let target = try PickSteps.target(rest, timeout: false, malformed: "cli.pick.run.badFind.error", usage: scriptUsage)
            let step = try PickSteps.actionAndText(target.rest, usage: scriptUsage)
            return (.find(kind: target.kind, label: target.label, action: step.action, text: step.text, position: target.position, state: target.state), why)
        case "wait":
            let target = try PickSteps.target(rest, timeout: true, malformed: "cli.pick.run.badWait.error", usage: scriptUsage)
            if let extra = target.rest.first { throw PickSteps.refuse("USAGE", extra, L10n.t("cli.pick.run.badWait.error"), usage: scriptUsage) }
            return (.wait(kind: target.kind, label: target.label, timeout: target.timeout ?? PickRegistry.defaultWaitTimeout,
                          position: target.position, state: target.state), why)
        default:
            throw PickSteps.extraWord(first, usage: scriptUsage)
        }
    }

    /// Splits one script line into words: single and double quotes, backslash escapes inside double quotes, and `#`
    /// outside a word starts a comment.
    package static func splitScriptTokens(_ line: String) throws -> [String] {
        var tokens: [String] = []
        var cur = ""
        var inToken = false
        var quote: Character? = nil
        var escaped = false
        for ch in line {
            if escaped {
                cur.append(ch)
                escaped = false
            } else if let q = quote {
                if ch == "\\" && q == "\"" { escaped = true } else if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
                inToken = true
            } else if ch.isWhitespace {
                if inToken { tokens.append(cur) }
                cur = ""
                inToken = false
            } else if ch == "#" && !inToken {
                break
            } else {
                cur.append(ch)
                inToken = true
            }
        }
        if quote != nil || escaped { throw CLIProblem("USAGE", [CLIHelp.usageLine(scriptUsage)]) }
        if inToken { tokens.append(cur) }
        return tokens
    }
}
