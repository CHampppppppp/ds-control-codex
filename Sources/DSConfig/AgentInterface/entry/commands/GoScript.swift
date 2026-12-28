import Foundation

/// `dsctl go`: reads a program, one action per line. Parsing only; the run is
/// GO-3.
///
/// - A line whose first character is `#` is a comment; blank lines are skipped. On a line without text to the end, a
///   word starting with `#` begins a comment too. Text to the end of the line (`f`, `i`, `t`, `c`, `why`, `stop`,
///   `fail`, `app`, `page`) is taken as written, `#` included.
/// - A wrong line stops the reading there: everything before it is kept (`GoProgram.statements`), the line is the
///   program's `failure`. A block that is open at that line is dropped whole.
/// - Element actions, keys, typed text and the clipboard reuse `PickSteps`, so they accept and refuse what
///   `dsctl pick` does.
package enum GoParser {
    package static let usage = "go"

    /// Parses the text from standard input.
    package static func parse(_ text: String) -> GoProgram {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return parse(lines: normalized.components(separatedBy: "\n"))
    }

    /// A block being read: its opening line and what it has so far.
    private struct Frame {
        enum Kind { case ifBlock(GoCondition), repeatBlock(Int), untilBlock(GoCondition, Int), rule(GoCondition) }
        var kind: Kind
        var word: String
        var line: Int
        var raw: String
        var why: String?
        var body: [GoStatement] = []
        var otherwise: [GoStatement]?
        var elseLine: Int?
    }

    package static func parse(lines: [String]) -> GoProgram {
        var program = GoProgram()
        var top: [GoStatement] = []
        var stack: [Frame] = []
        var ruleCount = 0
        // From a `why` line on, in written order, until the next one.
        var why: String?
        var stopped = false

        func append(_ statement: GoStatement) {
            if stack.isEmpty { top.append(statement); return }
            if stack[stack.count - 1].otherwise != nil { stack[stack.count - 1].otherwise!.append(statement) }
            else { stack[stack.count - 1].body.append(statement) }
        }

        for (offset, rawLine) in lines.enumerated() {
            let raw = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty || raw.hasPrefix("#") { continue }
            program.lineCount += 1
            if stopped { continue }
            let number = offset + 1
            do {
                guard program.lineCount <= GoRegistry.maxLines else {
                    throw problem("TOO_LONG", nil, "cli.go.tooManyLines.error", ["max": GoRegistry.maxLines],
                                  hint: L10n.t("cli.go.tooManyLines.hint"))
                }
                var scanner = GoLineScanner(raw)
                let optional = scanner.take(GoRegistry.optionalMark)
                let line = try readLine(&scanner)
                switch line {
                case .action(let action):
                    append(GoStatement(line: number, raw: raw, optional: optional, why: why, kind: .action(action)))
                case .why(let text):
                    try notOptional(optional, "why")
                    why = text
                case .stop(let text):
                    try notOptional(optional, "stop")
                    append(GoStatement(line: number, raw: raw, why: why, kind: .stop(text)))
                case .fail(let text):
                    try notOptional(optional, "fail")
                    append(GoStatement(line: number, raw: raw, why: why, kind: .fail(text)))
                case .open(let kind, let word):
                    try notOptional(optional, word)
                    if case .rule = kind {
                        guard stack.isEmpty else { throw problem("BAD_RULE", word, "cli.go.ruleNotTop.error", [:], shape: "on") }
                        ruleCount += 1
                        guard ruleCount <= GoRegistry.maxRules else {
                            throw problem("TOO_MANY_RULES", word, "cli.go.tooManyRules.error", ["max": GoRegistry.maxRules], shape: "on")
                        }
                    }
                    let isLoop: Bool
                    switch kind { case .repeatBlock, .untilBlock: isLoop = true; default: isLoop = false }
                    if isLoop, stack.contains(where: { if case .rule = $0.kind { return true } else { return false } }) {
                        throw problem("BAD_RULE", word, "cli.go.ruleNesting.error", ["word": word], shape: "on")
                    }
                    stack.append(Frame(kind: kind, word: word, line: number, raw: raw, why: why))
                case .otherwise:
                    try notOptional(optional, "else")
                    guard let last = stack.last, case .ifBlock = last.kind, last.otherwise == nil else {
                        throw problem("STRAY_ELSE", "else", "cli.go.strayElse.error", [:], shape: "if")
                    }
                    stack[stack.count - 1].otherwise = []
                    stack[stack.count - 1].elseLine = number
                case .end:
                    try notOptional(optional, "end")
                    guard let frame = stack.popLast() else { throw problem("STRAY_END", "end", "cli.go.strayEnd.error", [:], shape: "end") }
                    let kind: GoStatementKind
                    switch frame.kind {
                    case .ifBlock(let cond):
                        kind = .ifBlock(cond, then: frame.body, otherwise: frame.otherwise, elseLine: frame.elseLine, endLine: number)
                    case .repeatBlock(let rounds): kind = .repeatBlock(rounds: rounds, body: frame.body, endLine: number)
                    case .untilBlock(let cond, let rounds): kind = .untilBlock(cond, rounds: rounds, body: frame.body, endLine: number)
                    case .rule(let cond): kind = .rule(cond, body: frame.body, endLine: number)
                    }
                    append(GoStatement(line: frame.line, raw: frame.raw, why: frame.why, kind: kind))
                }
            } catch let error as CLIProblem {
                program.failure = failure(error, line: number, raw: raw)
                stopped = true
            } catch {
                program.failure = GoFailure(line: number, raw: raw, code: "USAGE", reason: String(describing: error), hint: shapeHint("target"))
                stopped = true
            }
        }

        if !stopped, let open = stack.last {
            program.failure = GoFailure(line: open.line, raw: open.raw, code: "UNCLOSED_BLOCK", subject: open.word,
                                        reason: L10n.t("cli.go.unclosed.error", ["word": open.word]),
                                        hint: L10n.t("cli.go.unclosed.hint"))
        }
        if program.lineCount == 0 {
            program.failure = GoFailure(line: 0, raw: "", code: "USAGE", reason: L10n.t("cli.go.empty.error"), hint: shapeHint("p"))
        }
        program.statements = top
        return program
    }

    // MARK: One line

    private enum Line {
        case action(GoAction)
        case why(String)
        case stop(String?)
        case fail(String)
        case open(Frame.Kind, String)
        case otherwise
        case end
    }

    private static func readLine(_ s: inout GoLineScanner) throws -> Line {
        // A target alone is a press: `7`, `3:7`, `"保存"`, `button "保存" @tr`.
        if s.peekChar() == "\"" || startsTarget(s) {
            let target = try readTarget(&s, verb: "p")
            try s.finish(shape: "p")
            return .action(.element(target, action: PickRegistry.defaultAction, text: nil))
        }
        guard let word = s.word() else { throw problem("USAGE", "~", "cli.go.missingVerb.error", [:], shape: "p") }
        let verb = word.lowercased()
        if let action = GoRegistry.elementVerbs[verb] {
            let target = try readTarget(&s, verb: verb)
            if PickRegistry.textActions.contains(action) {
                let text = try pick(verb) { try PickSteps.inputText(s.rest(), action: verb, usage: usage) }
                return .action(.element(target, action: action, text: text))
            }
            try s.finish(shape: verb)
            return .action(.element(target, action: action, text: nil))
        }
        switch verb {
        case "t":
            let text = try pick(verb) { try PickSteps.inputText(s.rest(), action: verb, usage: usage) }
            if text.contains("\t") {
                throw CLIProblem("BAD_VALUE", subject: verb, [L10n.t("cli.pick.type.oneLine.error"), L10n.t("cli.pick.type.oneLine.hint")])
            }
            return .action(.input(.type(text)))
        case "k":
            var combos: [String] = []
            while let combo = s.word() { combos.append(combo) }
            return .action(.input(try pick(verb) { try PickSteps.keys(combos, usage: usage) }))
        case "c":
            return .action(.input(try pick(verb) { try PickSteps.clipboardText(s.rest(), usage: usage) }))
        case "d": return .action(try readDrag(&s))
        case "s": return .action(try readScroll(&s))
        case "w":
            let target = try readTarget(&s, verb: verb)
            var timeout = PickRegistry.defaultWaitTimeout
            if let value = s.word() {
                let range = PickRegistry.waitTimeoutRange
                guard let seconds = PickVocabulary.seconds(value), range.contains(seconds) else {
                    throw problem("BAD_VALUE", value, "cli.go.badSeconds.error",
                                  ["min": String(range.lowerBound), "max": String(range.upperBound)], shape: verb)
                }
                timeout = seconds
            }
            try s.finish(shape: verb)
            return .action(.wait(target, timeout: timeout))
        case "z":
            guard let value = s.word() else { throw problem("USAGE", verb, "cli.go.badPause.error", ["max": GoRegistry.maxPauseMS], shape: verb) }
            guard let ms = Int(value), (1...GoRegistry.maxPauseMS).contains(ms) else {
                throw problem("BAD_VALUE", value, "cli.go.badPause.error", ["max": GoRegistry.maxPauseMS], shape: verb)
            }
            try s.finish(shape: verb)
            return .action(.pause(milliseconds: ms))
        case "?":
            try s.finish(shape: verb)
            return .action(.look)
        case "why":
            let text = try lineText(&s, verb: verb, required: true)!
            guard text.count <= PickRegistry.maxWhyChars else {
                throw problem("TOO_LONG", verb, "cli.pick.whyTooLong.error", ["max": PickRegistry.maxWhyChars], shape: verb)
            }
            return .why(text)
        case "stop": return .stop(try lineText(&s, verb: verb, required: false))
        case "fail": return .fail(try lineText(&s, verb: verb, required: true)!)
        case "if":
            let (cond, _) = try readCondition(&s, verb: verb, countAllowed: false)
            return .open(.ifBlock(cond), verb)
        case "until":
            let (cond, rounds) = try readCondition(&s, verb: verb, countAllowed: true)
            return .open(.untilBlock(cond, rounds ?? GoRegistry.defaultUntilRounds), verb)
        case "on":
            let (cond, _) = try readCondition(&s, verb: verb, countAllowed: false)
            return .open(.rule(cond), verb)
        case "repeat":
            guard let value = s.word() else { throw problem("USAGE", verb, "cli.go.badRounds.error", ["max": GoRegistry.maxRounds], shape: verb) }
            let rounds = try readRounds(value, verb: verb)
            try s.finish(shape: verb)
            return .open(.repeatBlock(rounds), verb)
        case "else":
            try s.finish(shape: verb)
            return .otherwise
        case "end":
            try s.finish(shape: verb)
            return .end
        default:
            if PickVocabulary.isMalformedElementID(word) || isMalformedIndex(word) {
                throw problem("USAGE", word, "cli.pick.badElementId.error", ["id": word], shape: "target")
            }
            throw CLIProblem("BAD_VERB", subject: word, [
                L10n.t("cli.go.badVerb.error", ["word": word]),
                L10n.t("cli.go.verbs.hint", ["list": GoRegistry.listed(GoRegistry.verbs)]),
            ])
        }
    }

    // MARK: Targets

    /// The next word starts a target: an id, a short index, or a kind followed by a quoted name.
    private static func startsTarget(_ s: GoLineScanner) -> Bool {
        var probe = s
        guard let word = probe.peekWord() else { return false }
        if isIndex(word) || PickVocabulary.isElementID(word) { return true }
        if PickVocabulary.word(word, in: PickRegistry.kinds) != nil {
            _ = probe.word()
            return probe.peekChar() == "\""
        }
        return false
    }

    private static func isIndex(_ word: String) -> Bool {
        guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(word) else { return false }
        return String(n) == word
    }

    private static func isMalformedIndex(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy { $0.isASCII && $0.isNumber } && !isIndex(word)
    }

    /// `7`, `3:7`, `"name"`, `kind "name"`, each name with an optional `@cell`.
    private static func readTarget(_ s: inout GoLineScanner, verb: String) throws -> GoTarget {
        if s.peekChar() == "\"" { return .name(try readName(&s, kind: nil, verb: verb)) }
        guard let word = s.word() else {
            throw problem("USAGE", verb, "cli.go.missingTarget.error", ["verb": verb], shape: verb)
        }
        if isIndex(word) { return .index(Int(word)!) }
        if PickVocabulary.isElementID(word) { return .element(word) }
        if PickVocabulary.isMalformedElementID(word) || isMalformedIndex(word) {
            throw problem("USAGE", word, "cli.pick.badElementId.error", ["id": word], shape: "target")
        }
        if let kind = PickVocabulary.word(word, in: PickRegistry.kinds), s.peekChar() == "\"" {
            return .name(try readName(&s, kind: kind, verb: verb))
        }
        throw CLIProblem("BAD_TARGET", subject: word, [
            L10n.t("cli.go.badTarget.error", ["word": word]),
            L10n.t("cli.go.quote.hint", ["word": word]),
        ])
    }

    /// A quoted name (the scanner is at the quote) and an optional `@cell`.
    private static func readName(_ s: inout GoLineScanner, kind: String?, verb: String) throws -> GoName {
        guard let quoted = try s.quoted() else { throw problem("USAGE", verb, "cli.go.missingTarget.error", ["verb": verb], shape: verb) }
        let label = quoted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { throw problem("USAGE", "\"\"", "cli.go.emptyName.error", [:], shape: "target") }
        guard label.count <= GoRegistry.maxNameChars else {
            throw problem("TOO_LONG", nil, "cli.go.nameTooLong.error", ["max": GoRegistry.maxNameChars], shape: "target")
        }
        var name = GoName(kind: kind, label: label)
        if let word = s.peekWord(), word.hasPrefix("@") {
            _ = s.word()
            guard let position = GoRegistry.positions[String(word.dropFirst()).lowercased()] else {
                throw CLIProblem("BAD_VALUE", subject: word, [
                    L10n.t("cli.go.badPosition.error", ["word": word]),
                    L10n.t("cli.go.positions.hint", ["list": GoRegistry.positionCells.map { "@" + $0 }.joined(separator: " ")]),
                ])
            }
            name.position = position
        }
        return name
    }

    // MARK: Drag and scroll

    private static func readDrag(_ s: inout GoLineScanner) throws -> GoAction {
        let source = try readTarget(&s, verb: "d")
        let end: GoDragEnd
        if let word = s.peekWord(), word.hasPrefix("+") || word.hasPrefix("-") {
            _ = s.word()
            end = try readOffset(word)
        } else {
            guard s.peekWord() != nil || s.peekChar() == "\"" else {
                throw problem("USAGE", "d", "cli.go.missingTarget.error", ["verb": "d"], shape: "d")
            }
            let target = try readTarget(&s, verb: "d")
            guard target != source else { throw problem("BAD_VALUE", nil, "cli.go.dragSame.error", [:], shape: "d") }
            end = .target(target)
        }
        var speed = GoDragSpeed.standard
        if let word = s.word() {
            guard let chosen = GoDragSpeed(rawValue: word.lowercased()) else {
                throw CLIProblem("BAD_VALUE", subject: word, [
                    L10n.t("cli.go.badSpeed.error", ["word": word]),
                    L10n.t("cli.go.speeds.hint", ["list": GoRegistry.listed(GoDragSpeed.allCases.map(\.rawValue))]),
                ])
            }
            speed = chosen
        }
        try s.finish(shape: "d")
        return .drag(source, to: end, speed: speed)
    }

    /// `+DX,DY` (each may carry its own sign: `+-30,10`), or `-DX,DY`.
    private static func readOffset(_ word: String) throws -> GoDragEnd {
        let body = word.hasPrefix("+") ? String(word.dropFirst()) : word
        let parts = body.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let dx = Int(parts[0]), let dy = Int(parts[1]) else {
            throw problem("BAD_VALUE", word, "cli.go.badOffset.error", ["word": word], shape: "d")
        }
        guard abs(dx) <= GoRegistry.maxDragOffset, abs(dy) <= GoRegistry.maxDragOffset else {
            throw problem("BAD_VALUE", word, "cli.go.offsetTooFar.error", ["max": GoRegistry.maxDragOffset], shape: "d")
        }
        guard dx != 0 || dy != 0 else { throw problem("BAD_VALUE", word, "cli.go.dragSame.error", [:], shape: "d") }
        return .offset(dx: dx, dy: dy)
    }

    /// `s [u|d|l|r] [N] [in T]`.
    private static func readScroll(_ s: inout GoLineScanner) throws -> GoAction {
        var direction = PickRegistry.scrollDirections[0]
        var pages = 1
        var within: GoTarget?
        var next = s.word()
        if let word = next, Int(word) == nil, word.lowercased() != GoRegistry.scrollAreaWord {
            guard let named = GoRegistry.scrollDirections[word.lowercased()] else {
                throw CLIProblem("BAD_VALUE", subject: word, [
                    L10n.t("cli.go.badDirection.error", ["word": word]),
                    L10n.t("cli.go.directions.hint", ["list": "u d l r"]),
                ])
            }
            direction = named
            next = s.word()
        }
        if let word = next, Int(word) != nil {
            guard let n = Int(word), (1...PickRegistry.maxScrollPages).contains(n) else {
                throw problem("BAD_VALUE", word, "cli.pick.badPages.error", ["max": PickRegistry.maxScrollPages], shape: "s")
            }
            pages = n
            next = s.word()
        }
        if let word = next, word.lowercased() == GoRegistry.scrollAreaWord {
            within = try readTarget(&s, verb: "s")
            next = s.word()
        }
        if let extra = next { throw problem("USAGE", extra, "cli.pick.extraWord.error", ["word": extra], shape: "s") }
        return .scroll(direction: direction, pages: pages, within: within)
    }

    // MARK: Conditions

    /// A condition and, when `countAllowed`, a trailing round count (`until "完成" 30`).
    private static func readCondition(_ s: inout GoLineScanner, verb: String, countAllowed: Bool) throws -> (GoCondition, Int?) {
        let condition: GoCondition
        var rounds: Int?
        let shape = verb
        if s.take(GoRegistry.notMark) {
            guard s.peekChar() == "\"" || startsTarget(s) else {
                throw problem("BAD_VALUE", "!", "cli.go.notNeedsName.error", [:], shape: "cond")
            }
            guard case .name(let name) = try readTarget(&s, verb: verb) else {
                throw problem("BAD_VALUE", "!", "cli.go.notNeedsName.error", [:], shape: "cond")
            }
            condition = .notShown(name)
        } else if s.peekChar() == "\"" || startsTarget(s) {
            let target = try readTarget(&s, verb: verb)
            if case .name(let name) = target {
                condition = .shown(name)
            } else {
                guard let word = s.word() else { throw problem("USAGE", verb, "cli.go.missingState.error", [:], shape: "cond") }
                guard let state = PickVocabulary.word(word, in: PickRegistry.states) else {
                    throw CLIProblem("BAD_VALUE", subject: word, [
                        L10n.t("cli.go.badState.error", ["word": word]),
                        L10n.t("cli.go.states.hint", ["list": GoRegistry.listed(PickRegistry.states)]),
                    ])
                }
                condition = .state(target, state)
            }
        } else if let word = s.peekWord()?.lowercased(), word == GoRegistry.appWord || word == GoRegistry.pageWord {
            _ = s.word()
            var text: String
            if s.peekChar() == "\"" {
                text = (try s.quoted() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                text = s.rest()
                // `until app Xcode 30`: a last whole number is the round count; quote a name that ends in one.
                if countAllowed, let space = text.lastIndex(where: \.isWhitespace), Int(text[text.index(after: space)...]) != nil {
                    rounds = try readRounds(String(text[text.index(after: space)...]), verb: verb)
                    text = String(text[..<space]).trimmingCharacters(in: .whitespaces)
                }
            }
            guard !text.isEmpty else { throw problem("USAGE", word, "cli.go.missingText.error", ["verb": word], shape: "cond") }
            guard text.count <= GoRegistry.maxConditionChars else {
                throw problem("TOO_LONG", word, "cli.pick.textTooLong.error", ["max": GoRegistry.maxConditionChars], shape: "cond")
            }
            condition = word == GoRegistry.appWord ? .app(text) : .page(text)
        } else {
            let word = s.peekWord() ?? verb
            let key = s.peekWord() == nil ? "cli.go.missingCondition.error" : "cli.go.badCondition.error"
            throw CLIProblem(s.peekWord() == nil ? "USAGE" : "BAD_VALUE", subject: word, [
                L10n.t(key, ["word": word, "verb": verb]), shapeHint("cond"),
            ])
        }
        if rounds == nil, countAllowed, let word = s.word() { rounds = try readRounds(word, verb: verb) }
        try s.finish(shape: shape)
        return (condition, rounds)
    }

    private static func readRounds(_ word: String, verb: String) throws -> Int {
        guard let n = Int(word), (1...GoRegistry.maxRounds).contains(n) else {
            throw problem("BAD_VALUE", word, "cli.go.badRounds.error", ["max": GoRegistry.maxRounds], shape: verb)
        }
        return n
    }

    // MARK: Helpers

    /// Text to the end of the line for `why`, `stop`, `fail`.
    private static func lineText(_ s: inout GoLineScanner, verb: String, required: Bool) throws -> String? {
        let text = s.rest()
        if text.isEmpty {
            if required { throw problem("USAGE", verb, "cli.go.missingText.error", ["verb": verb], shape: verb) }
            return nil
        }
        guard text.count <= GoRegistry.maxConditionChars || verb == "why" else {
            throw problem("TOO_LONG", verb, "cli.pick.textTooLong.error", ["max": GoRegistry.maxConditionChars], shape: verb)
        }
        return text
    }

    private static func notOptional(_ optional: Bool, _ word: String) throws {
        if optional { throw problem("USAGE", "~", "cli.go.optionalOnlyActions.error", ["word": word], shape: word) }
    }

    /// Runs a `PickSteps` check, putting the verb's shape where it would name `pick`'s usage line.
    private static func pick<T>(_ verb: String, _ body: () throws -> T) throws -> T {
        do { return try body() } catch var problem as CLIProblem {
            if problem.lines.count < 2 || problem.lines[1] == CLIHelp.usageLine(usage) {
                problem.lines = [problem.lines.first ?? "", shapeHint(verb)]
            }
            throw problem
        }
    }

    static func problem(_ code: String, _ subject: String?, _ key: String, _ values: [String: Any], shape: String? = nil,
                        hint: String? = nil) -> CLIProblem {
        CLIProblem(code, subject: subject, [L10n.t(key, values), hint ?? shapeHint(shape ?? "target")])
    }

    static func shapeHint(_ name: String) -> String {
        L10n.t("cli.go.shape.hint", ["shape": GoRegistry.shapes[name] ?? name])
    }

    private static func failure(_ problem: CLIProblem, line: Int, raw: String) -> GoFailure {
        GoFailure(line: line, raw: raw, code: problem.code, subject: problem.subject, reason: problem.lines.first ?? problem.code,
                  hint: problem.lines.count > 1 ? problem.lines[1] : shapeHint("target"))
    }
}

/// Reads one line left to right: words, quoted names, and the text to the end of the line.
struct GoLineScanner {
    private let chars: [Character]
    private var i = 0

    init(_ line: String) { chars = Array(line) }

    private mutating func skipSpaces() { while i < chars.count, chars[i].isWhitespace { i += 1 } }

    /// The next character after spaces, without taking it.
    mutating func peekChar() -> Character? {
        skipSpaces()
        return i < chars.count ? chars[i] : nil
    }

    /// Takes `mark` when it is the next character.
    mutating func take(_ mark: Character) -> Bool {
        guard peekChar() == mark else { return false }
        i += 1
        return true
    }

    /// The next run of non-space characters; nil at the end or at a `#` comment.
    mutating func word() -> String? {
        guard let first = peekChar(), first != "#" else { return nil }
        let start = i
        while i < chars.count, !chars[i].isWhitespace { i += 1 }
        return String(chars[start..<i])
    }

    mutating func peekWord() -> String? {
        var probe = self
        return probe.word()
    }

    /// A double-quoted string when the next character is `"`: `\"` and `\\` inside; an unclosed quote is an error.
    mutating func quoted() throws -> String? {
        guard peekChar() == "\"" else { return nil }
        i += 1
        var out = ""
        while i < chars.count {
            let ch = chars[i]
            i += 1
            if ch == "\\", i < chars.count, chars[i] == "\"" || chars[i] == "\\" {
                out.append(chars[i])
                i += 1
            } else if ch == "\"" {
                return out
            } else {
                out.append(ch)
            }
        }
        throw GoParser.problem("USAGE", "\"", "cli.go.unclosedQuote.error", [:], shape: "target")
    }

    /// Everything left, as written (trailing spaces trimmed); the line is used up.
    mutating func rest() -> String {
        skipSpaces()
        let text = String(chars[i...]).trimmingCharacters(in: .whitespaces)
        i = chars.count
        return text
    }

    /// Nothing but a comment may follow.
    mutating func finish(shape: String) throws {
        if let extra = word() { throw GoParser.problem("USAGE", extra, "cli.pick.extraWord.error", ["word": extra], shape: shape) }
    }
}
