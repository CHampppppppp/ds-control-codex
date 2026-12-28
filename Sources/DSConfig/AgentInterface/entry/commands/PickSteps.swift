import Foundation

/// One step grammar for `dsctl pick …` and for every line of `pick run`: element ids + action + text, scroll direction
/// + pages, `find` / `wait` targets with `--position` / `--state` / `--timeout`, `--why`, and seconds. The command
/// line and the script call the same functions, so they accept and refuse the same words.
///
/// Each refusal is a `CLIProblem` whose first line is the reason and whose second line is the next step (a list of the
/// right words, or the usage line of `usage`). A script keeps the first line and puts its line number in front.
package enum PickSteps {
    package struct Target: Equatable {
        package var kind: String
        package var label: String
        package var position: String?
        package var state: String?
        package var timeout: Double?
        /// Words after the target that are not one of its options (the action and text of `find`).
        package var rest: [String]
    }

    static func refuse(_ code: String, _ subject: String?, _ reason: String, usage: String, hint: String? = nil) -> CLIProblem {
        CLIProblem(code, subject: subject, [reason, hint ?? CLIHelp.usageLine(usage)])
    }

    static func extraWord(_ word: String, usage: String) -> CLIProblem {
        refuse("USAGE", word, L10n.t("cli.pick.extraWord.error", ["word": word]), usage: usage)
    }

    static func badID(_ word: String, usage: String) -> CLIProblem {
        refuse("USAGE", word, L10n.t("cli.pick.badElementId.error", ["id": word]), usage: usage)
    }

    // MARK: Acting on elements

    /// `<id>… [action [text]]`: leading ids (repeats dropped), then the action and its text.
    package static func act(_ words: [String], usage: String) throws -> (ids: [String], action: String, text: String?) {
        var ids: [String] = []
        var i = 0
        while i < words.count, PickVocabulary.isElementID(words[i]) {
            if !ids.contains(words[i]) { ids.append(words[i]) }
            i += 1
        }
        if i < words.count, PickVocabulary.isMalformedElementID(words[i]) { throw badID(words[i], usage: usage) }
        let (action, text) = try actionAndText(Array(words[i...]), usage: usage)
        return (ids, action, text)
    }

    /// `[action [text]]`: `press` when empty; the remaining words are the text of `fill` / `insert`, and refused after
    /// any other action.
    package static func actionAndText(_ words: [String], usage: String) throws -> (action: String, text: String?) {
        guard let first = words.first else { return (PickRegistry.defaultAction, nil) }
        guard let action = PickVocabulary.word(first, in: PickRegistry.actions) else {
            throw refuse("BAD_ACTION", first, L10n.t("cli.pick.badAction.error", ["action": first]), usage: usage,
                         hint: L10n.t("cli.pick.actions.hint", ["list": PickRegistry.listed(PickRegistry.actions)]))
        }
        let rest = words.dropFirst()
        if PickRegistry.textActions.contains(action) {
            return (action, try inputText(rest.joined(separator: " "), action: action, usage: usage))
        }
        if let extra = rest.first { throw extraWord(extra, usage: usage) }
        return (action, nil)
    }

    /// Text to enter: line ends made `\n`, not empty, not too long, no control characters but newline and tab.
    package static func inputText(_ raw: String, action: String, usage: String) throws -> String {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !text.isEmpty else {
            throw refuse("USAGE", action, L10n.t("cli.pick.missingText.error", ["action": action]), usage: usage)
        }
        guard text.count <= PickRegistry.maxInputChars else {
            throw refuse("TOO_LONG", action, L10n.t("cli.pick.textTooLong.error", ["max": PickRegistry.maxInputChars]), usage: usage)
        }
        let control = text.unicodeScalars.contains { $0 != "\n" && $0 != "\t" && CharacterSet.controlCharacters.contains($0) }
        if control { throw refuse("BAD_VALUE", action, L10n.t("cli.pick.textInvalid.error"), usage: usage) }
        return text
    }

    // MARK: Keys, typed text and the clipboard

    /// `<combo>…`: one to `PickRegistry.maxKeyCombos` combinations, each some modifiers and one key (`cmd+shift+z`,
    /// `return`). Names are `dsctl keyboard`'s, and the usual other spellings (`enter`, `esc`, `alt`). A shortcut the
    /// system answers itself is refused (`PickRegistry.systemShortcuts`).
    package static func keys(_ words: [String], usage: String) throws -> CLIPickInput {
        guard !words.isEmpty else { throw refuse("USAGE", "keys", L10n.t("cli.pick.keys.missing.error"), usage: usage) }
        guard words.count <= PickRegistry.maxKeyCombos else {
            throw refuse("TOO_LONG", "keys", L10n.t("cli.pick.keys.tooMany.error", ["max": PickRegistry.maxKeyCombos]), usage: usage)
        }
        return .keys(try words.map { try combo($0, usage: usage) })
    }

    /// One combination as key codes, modifiers first.
    static func combo(_ word: String, usage: String) throws -> [Int] {
        var parts = word.components(separatedBy: "+")
        // `+` is a key too: `cmd++` ends in two empty parts.
        if parts.count >= 2, parts.suffix(2).allSatisfy(\.isEmpty) { parts = parts.dropLast(2) + ["+"] }
        var codes: [Int] = []
        for part in parts {
            guard let code = KeyNames.byName[part.lowercased()] else {
                let near = CLISpell.keyName(near: part)
                throw refuse("BAD_VALUE", word, L10n.t("cli.pick.keys.unknown.error", ["key": part.isEmpty ? word : part]), usage: usage,
                             hint: near.map { L10n.t("cli.pick.keys.near.hint", ["key": $0]) } ?? L10n.t("cli.pick.keys.names.hint"))
            }
            if !codes.contains(code) { codes.append(code) }
        }
        let modifiers = codes.filter(PickRegistry.modifierKeys.contains)
        let plain = codes.filter { !PickRegistry.modifierKeys.contains($0) && $0 != PickRegistry.functionKey }
        guard plain.count == 1 else {
            throw refuse("BAD_VALUE", word, L10n.t("cli.pick.keys.shape.error", ["combo": word]), usage: usage,
                         hint: L10n.t("cli.pick.keys.names.hint"))
        }
        let sides: [Int: Int] = [54: 55, 60: 56, 61: 58, 62: 59]
        let held = Set(modifiers.map { sides[$0] ?? $0 })
        let system = codes.contains(PickRegistry.functionKey)
            || PickRegistry.systemShortcuts.contains { $0.key == plain[0] && $0.modifiers == held }
        if system {
            throw refuse("SYSTEM_SHORTCUT", word, L10n.t("cli.pick.keys.system.error", ["combo": word]), usage: usage,
                         hint: L10n.t("cli.pick.systemShortcut.hint"))
        }
        return modifiers + plain
    }

    /// `pick type <text>`: one line, typed as it is. A line end or a tab is a key (`pick keys return`, `tab`).
    package static func typed(_ raw: String, usage: String) throws -> CLIPickInput {
        let text = try inputText(raw, action: "type", usage: usage)
        if text.contains("\n") || text.contains("\t") {
            throw refuse("BAD_VALUE", "type", L10n.t("cli.pick.type.oneLine.error"), usage: usage, hint: L10n.t("cli.pick.type.oneLine.hint"))
        }
        return .type(text)
    }

    /// `pick clipboard set <text>`: the text for the clipboard (line ends and tabs kept).
    package static func clipboardText(_ raw: String, usage: String) throws -> CLIPickInput {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !text.isEmpty else { throw refuse("USAGE", "clipboard", L10n.t("cli.pick.missingText.error", ["action": "clipboard set"]), usage: usage) }
        guard text.count <= PickRegistry.maxClipboardChars else {
            throw refuse("TOO_LONG", "clipboard", L10n.t("cli.pick.textTooLong.error", ["max": PickRegistry.maxClipboardChars]), usage: usage)
        }
        return .clipboard(text)
    }

    /// A script line's words as an input step, when its first word is one (`keys …`, `type …`, `clipboard set …`).
    package static func input(_ words: [String], usage: String) throws -> CLIPickInput? {
        guard let first = words.first?.lowercased() else { return nil }
        let rest = Array(words.dropFirst())
        switch first {
        case "keys": return try keys(rest, usage: usage)
        case "type": return try typed(rest.joined(separator: " "), usage: usage)
        case "clipboard":
            guard rest.first?.lowercased() == PickRegistry.clipboardSetWord else {
                throw refuse("USAGE", "clipboard", L10n.t("cli.pick.clipboard.runSetOnly.error"), usage: usage)
            }
            return try clipboardText(rest.dropFirst().joined(separator: " "), usage: usage)
        default: return nil
        }
    }

    // MARK: Scrolling

    /// `[direction] [pages]`, or `[pages]` alone: down and 1 page when not given.
    package static func scroll(_ words: [String], usage: String) throws -> (direction: String, pages: Int) {
        var rest = words[...]
        var direction = PickRegistry.scrollDirections[0]
        if let first = rest.first {
            if let word = PickVocabulary.word(first, in: PickRegistry.scrollDirections) {
                direction = word
                rest = rest.dropFirst()
            } else if Int(first) == nil {
                throw refuse("BAD_VALUE", first, L10n.t("cli.pick.badDirection.error", ["direction": first]), usage: usage,
                             hint: L10n.t("cli.pick.directions.hint", ["list": PickRegistry.listed(PickRegistry.scrollDirections)]))
            }
        }
        var pages = 1
        if let count = rest.first {
            guard let n = Int(count), (1...PickRegistry.maxScrollPages).contains(n) else {
                throw refuse("BAD_VALUE", count, L10n.t("cli.pick.badPages.error", ["max": PickRegistry.maxScrollPages]), usage: usage)
            }
            pages = n
            rest = rest.dropFirst()
        }
        if let extra = rest.first { throw extraWord(extra, usage: usage) }
        return (direction, pages)
    }

    /// `--in <id>`: an element id (a scroll area's or an element's); nil when not given.
    package static func within(_ raw: String?, usage: String) throws -> String? {
        guard let raw else { return nil }
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PickVocabulary.isElementID(id) else { throw badID(id, usage: usage) }
        return id
    }

    // MARK: Finding elements

    /// `<kind> <label> [--position P] [--state S] [--timeout S]`; `--timeout` only when `timeout` is true. Other words
    /// are kept in `rest`. `malformed` is the locale key of the line's shape (`find …` / `wait …`).
    package static func target(_ words: [String], timeout allowsTimeout: Bool, malformed: String, usage: String) throws -> Target {
        let shape = refuse("USAGE", words.first, L10n.t(malformed), usage: usage)
        guard words.count >= 2 else { throw shape }
        guard let kind = PickVocabulary.word(words[0], in: PickRegistry.kinds) else {
            throw refuse("BAD_VALUE", words[0], L10n.t("cli.pick.badKind.error", ["kind": words[0]]), usage: usage,
                         hint: L10n.t("cli.pick.kinds.hint", ["list": PickRegistry.listed(PickRegistry.kinds)]))
        }
        var target = Target(kind: kind, label: words[1].trimmingCharacters(in: .whitespacesAndNewlines), rest: [])
        guard !target.label.isEmpty else { throw shape }
        var i = 2
        while i < words.count {
            let option = words[i]
            guard ["--position", "--state"].contains(option) || (allowsTimeout && option == "--timeout") else {
                target.rest.append(option)
                i += 1
                continue
            }
            guard i + 1 < words.count else { throw shape }
            let value = words[i + 1]
            switch option {
            case "--position": target.position = try listed(value, PickRegistry.positions, "cli.pick.badPosition.error", "position", usage)
            case "--state": target.state = try listed(value, PickRegistry.states, "cli.pick.badState.error", "state", usage)
            default:
                guard let s = PickVocabulary.seconds(value), PickRegistry.waitTimeoutRange.contains(s) else {
                    throw refuse("BAD_VALUE", value, L10n.t("cli.pick.run.badTimeout.error"), usage: usage)
                }
                target.timeout = s
            }
            i += 2
        }
        return target
    }

    private static func listed(_ raw: String, _ list: [String], _ key: String, _ name: String, _ usage: String) throws -> String {
        guard let word = PickVocabulary.word(raw, in: list) else {
            throw refuse("BAD_VALUE", raw, L10n.t(key, [name: raw, "list": PickRegistry.listed(list)]), usage: usage)
        }
        return word
    }

    // MARK: Options

    /// `--why`: trimmed, at most `PickRegistry.maxWhyChars`.
    package static func why(_ raw: String?, usage: String) throws -> String? {
        guard let why = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard why.count <= PickRegistry.maxWhyChars else {
            throw refuse("TOO_LONG", "--why", L10n.t("cli.pick.whyTooLong.error", ["max": PickRegistry.maxWhyChars]), usage: usage)
        }
        return why
    }

    /// `--step-delay` in seconds, within the configuration's range.
    package static func stepDelay(_ raw: String?, usage: String) throws -> Double? {
        guard let raw else { return nil }
        let range = Configuration.Parameters.agentStepDelayRange
        guard let s = PickVocabulary.seconds(raw), range.contains(s) else {
            throw refuse("BAD_VALUE", "--step-delay", L10n.t("cli.pick.badStepDelay.error", [
                "min": String(range.lowerBound), "max": String(range.upperBound),
            ]), usage: usage)
        }
        return s
    }
}
