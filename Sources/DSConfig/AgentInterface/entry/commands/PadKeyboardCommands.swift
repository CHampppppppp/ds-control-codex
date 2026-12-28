import Foundation

/// X2 (GH#4): the floating keyboard, for the Agent (registration and replies; the contracts are
/// `PadKeyboardContracts`). `dsctl keyboard open` and `close` show and hide the same keyboard
/// the controller summons; `dsctl keyboard type <text>` opens it if needed and types through it, key by key, so the
/// person sees each cap light and feels each press (agent–human parity). The keys go to the app in front, as the
/// controller's do; the reply names it. `dsctl keyboard` alone (and with a word) is still the list of key names.
/// KBD-SHIFT: `dsctl keyboard page emoji|letters` turns the pages as Options does; `type` with an emoji in it types that
/// emoji on the emoji page's cap (turning there first), so the person sees the page turn and the cap pressed.
/// KBD-SHIFT 补: `dsctl keyboard move <way> [<points>]` glides it as the right stick does (and it is remembered for the
/// screen); `dsctl keyboard move default` puts it back where it opens by default.
/// KBD-MORE: `dsctl keyboard size <percent>` draws it bigger or smaller as L2 + the right stick does (kept for the
/// screen); `dsctl keyboard size default` goes back to the screen's own size.
package enum CLIPadKeyboard {
    static let commands: [CLICommand] = [
        .act("keyboard open", "dsctl keyboard open", most: 0, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            try service(c).keyboardOpen { done(opened($0)) }
        },
        .act("keyboard close", "dsctl keyboard close", most: 0, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            try service(c).keyboardClose { done(closed($0)) }
        },
        .act("keyboard lang", "dsctl keyboard lang", most: 0, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            try service(c).keyboardLang { done(switched($0)) }
        },
        .act("keyboard page", "dsctl keyboard page <emoji|letters>", most: 1, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            guard let page = c.rest.first, pages.contains(page) else { throw CLIProblem.usage("keyboard page") }
            try service(c).keyboardPage(emoji: page == "emoji") { done(turned($0)) }
        },
        .act("keyboard move", "dsctl keyboard move <up|down|left|right|default> [<points>]", most: 2, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            guard let way = c.rest.first, ways.contains(way) else { throw CLIProblem.usage("keyboard move") }
            var points = defaultPoints
            if c.rest.count == 2 {
                guard way != "default", let given = Double(c.rest[1]), (1...maxPoints).contains(given) else { throw CLIProblem.usage("keyboard move") }
                points = given
            }
            try service(c).keyboardMove(way == "default" ? nil : way, points: points) { done(moved($0, way: way, points: points)) }
        },
        .act("keyboard size", "dsctl keyboard size <80-200|default>", most: 1, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            guard let word = c.rest.first else { throw CLIProblem.usage("keyboard size") }
            let percent = Int(word.hasSuffix("%") ? String(word.dropLast()) : word)
            guard word == "default" || percent.map(sizes.contains) == true else { throw CLIProblem.usage("keyboard size") }
            try service(c).keyboardSize(percent) { done(sized($0)) }
        },
        .act("keyboard type", "dsctl keyboard type <text>", readsFile: false, changesConfig: false, screenAct: true) { c, done in
            let text = c.text
            guard !text.isEmpty, text.count <= maxText else { throw CLIProblem.usage("keyboard type") }
            try service(c).keyboardType(text) { done(typed($0)) }
        },
    ]
    /// One call types at most this many characters (about 12 s at the keyboard's pace).
    static let maxText = 200
    /// `dsctl keyboard move`: the ways, how far when not said, and at most (points).
    static let ways = ["up", "down", "left", "right", "default"]
    static let defaultPoints = 120.0, maxPoints = 3000.0
    /// `dsctl keyboard size`: percent, as L2 + the right stick goes (a tenth a step: 85 is drawn 90).
    static let sizes = 80...200
    /// The keyboard's two pages, as `dsctl keyboard page` names them.
    static let pages = ["emoji", "letters"]

    static func service(_ c: CLICall) throws -> CLIPadKeyboardService {
        try c.service(CLIPadKeyboardService.self, for: L10n.t("cli.padKeyboard.what.label"))
    }

    static func where_(_ s: CLIPadKeyboardState) -> String {
        L10n.t(s.remembered ? "cli.padKeyboard.remembered.status" : s.byField ? "cli.padKeyboard.byField.status" : "cli.padKeyboard.bottom.status")
    }
    static func data(_ s: CLIPadKeyboardState) -> [String: Any] {
        ["open": s.open, "app": s.app ?? NSNull(), "input": s.input, "inputMethod": s.inputMethod, "byField": s.byField,
         "page": s.emojiPage ? "emoji" : "letters", "recent": s.recent, "remembered": s.remembered, "size": s.scale]
    }
    static func refusal(_ s: CLIPadKeyboardState) -> CLIReply? {
        guard let refused = s.refused else { return nil }
        return CLIReply(code: "NOT_NOW", lines: [L10n.of("cli.padKeyboard.refused", refused + ".error"), L10n.t("cli.padKeyboard.refused.hint")],
                        data: data(s), subject: "keyboard")
    }

    static func opened(_ s: CLIPadKeyboardState) -> CLIReply {
        if let refusal = refusal(s) { return refusal }
        let app = s.app ?? L10n.t("cli.padKeyboard.noApp.label")
        return CLIReply(code: s.wasOpen ? "UNCHANGED" : "OK",
                        lines: [L10n.t(s.wasOpen ? "cli.padKeyboard.alreadyOpen.status" : "cli.padKeyboard.opened.status", ["app": app, "where": where_(s)]),
                                L10n.t("cli.padKeyboard.input.status", ["input": s.input]),
                                L10n.t("cli.padKeyboard.keys.hint"), L10n.t("cli.padKeyboard.moreKeys.hint"),
                                L10n.t("cli.padKeyboard.type.hint")],
                        data: data(s))
    }

    /// 中/英, pressed on the cap: the input source now, or that there was none to switch to.
    static func switched(_ s: CLIPadKeyboardSwitched) -> CLIReply {
        if let refusal = refusal(s.state) { return refusal }
        guard s.switched else {
            return CLIReply(code: "NOT_NOW", lines: [L10n.t("cli.padKeyboard.noSwitch.error", ["input": s.state.input])], data: data(s.state), subject: "lang")
        }
        return CLIReply(lines: [L10n.t("cli.padKeyboard.switched.status", ["input": s.state.input])], data: data(s.state))
    }

    static func closed(_ s: CLIPadKeyboardState) -> CLIReply {
        CLIReply(code: s.wasOpen ? "OK" : "UNCHANGED",
                 lines: [L10n.t(s.wasOpen ? "cli.padKeyboard.closed.status" : "cli.padKeyboard.alreadyClosed.status")], data: data(s))
    }

    static func typed(_ t: CLIPadKeyboardTyped) -> CLIReply {
        if let refusal = refusal(t.state) { return refusal }
        let app = t.state.app ?? L10n.t("cli.padKeyboard.noApp.label")
        var lines = [L10n.t("cli.padKeyboard.typed.status", ["count": t.keys + t.emoji, "app": app])]
        if t.emoji > 0 { lines.append("  " + L10n.t("cli.padKeyboard.emojiTyped.status", ["count": t.emoji])) }
        if t.asText > 0 { lines.append("  " + L10n.t("cli.padKeyboard.asText.status", ["count": t.asText])) }
        lines.append(L10n.t("cli.padKeyboard.input.status", ["input": t.state.input]))
        if t.state.inputMethod { lines.append("  " + L10n.t("cli.padKeyboard.composing.hint")) }
        lines.append(L10n.t("cli.padKeyboard.stays.hint"))
        var d = data(t.state); d["keys"] = t.keys; d["asText"] = t.asText; d["emoji"] = t.emoji
        return CLIReply(lines: lines, data: d)
    }

    /// KBD-SHIFT 补: where it went, whether a side of the screen held it, and that the place is kept for this screen.
    static func moved(_ m: CLIPadKeyboardMoved, way: String, points: Double) -> CLIReply {
        if let refusal = refusal(m.state) { return refusal }
        var lines: [String]
        if m.reset {
            lines = [L10n.t(m.moved ? "cli.padKeyboard.putBack.status" : "cli.padKeyboard.alreadyHome.status", ["where": where_(m.state)])]
        } else {
            let wayName = L10n.of("cli.padKeyboard.way", way + ".label")
            lines = [m.moved ? L10n.t("cli.padKeyboard.moved.status", ["way": wayName, "points": Int(points)])
                             : L10n.t("cli.padKeyboard.notMoved.status", ["way": wayName])]
            if m.edge { lines.append("  " + L10n.t("cli.padKeyboard.edge.status")) }
            if m.moved { lines.append(L10n.t("cli.padKeyboard.kept.hint")) }
        }
        var d = data(m.state); d["moved"] = m.moved; d["edge"] = m.edge
        return CLIReply(code: m.moved ? "OK" : "UNCHANGED", lines: lines, data: d)
    }

    /// KBD-MORE: how big it is now, whether this screen held it back, and that the size is kept for this screen.
    static func sized(_ z: CLIPadKeyboardSized) -> CLIReply {
        if let refusal = refusal(z.state) { return refusal }
        let percent = ["percent": z.state.scale]
        var lines: [String]
        if z.reset {
            lines = [L10n.t(z.changed ? "cli.padKeyboard.sizeDefault.status" : "cli.padKeyboard.sizeAlreadyDefault.status", percent)]
        } else {
            lines = [L10n.t(z.changed ? "cli.padKeyboard.sized.status" : "cli.padKeyboard.sameSize.status", percent)]
            if z.limit { lines.append("  " + L10n.t("cli.padKeyboard.sizeLimit.status", percent)) }
            if z.changed { lines.append(L10n.t("cli.padKeyboard.sizeKept.hint")) }
        }
        var d = data(z.state); d["changed"] = z.changed; d["limit"] = z.limit
        return CLIReply(code: z.changed ? "OK" : "UNCHANGED", lines: lines, data: d)
    }

    /// KBD-SHIFT: the page now — on the emoji page its recent row and how to type one; on the letters, how to type.
    static func turned(_ t: CLIPadKeyboardTurned) -> CLIReply {
        if let refusal = refusal(t.state) { return refusal }
        let emoji = t.state.emojiPage
        var lines = [L10n.t(emoji ? (t.turned ? "cli.padKeyboard.emojiPage.status" : "cli.padKeyboard.alreadyEmoji.status")
                                  : (t.turned ? "cli.padKeyboard.lettersPage.status" : "cli.padKeyboard.alreadyLetters.status"))]
        if emoji {
            lines.append("  " + (t.state.recent.isEmpty ? L10n.t("cli.padKeyboard.noRecent.status")
                                                         : L10n.t("cli.padKeyboard.recent.status", ["emoji": t.state.recent.joined(separator: " ")])))
            lines.append(L10n.t("cli.padKeyboard.emojiKeys.hint"))
            lines.append(L10n.t("cli.padKeyboard.typeEmoji.hint"))
        } else {
            lines.append(L10n.t("cli.padKeyboard.type.hint"))
        }
        return CLIReply(code: t.turned ? "OK" : "UNCHANGED", lines: lines, data: data(t.state))
    }
}
