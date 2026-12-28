import Foundation

/// Everything the controller does in one app, a line each: every pattern, not only the plain presses `keys` lists. `dsctl keys <word>`
/// searches it, which is how AIDA answers a question about a key; `dsctl keys --all` prints it whole.
package enum CLIKeySheet {
    package struct Row: Equatable {
        /// As a command takes it (`hold l1 then rs-up`), or a stick (`ls`).
        package let input: String
        /// `zoom-in (cmd+=)`, with what an odd one needs said (`Row.note`).
        package let does: String
        /// The function's name in DS Control's window (`放大`), empty when `does` has the user's own words already.
        package let name: String
        package let from: String
    }

    /// What DS Control's window calls an action; empty for the user's own words and for nothing. `ui`: the window's language.
    package static func name(_ action: Configuration.Action?, ui: String) -> String {
        guard let action, CLISpell.spell(action) != nil else { return "" }
        return L10n.using(ui) { CLILists.label(action) }
    }
    /// `ui`: the language DS Control's window shows.
    package static func rows(app: CLISpell.App, current: Configuration, ui: String) -> [Row] {
        let c = current.effective(for: app.id), layer = app.id.map { KeyFacts.layer(current, app: $0) }
        let bound: [(order: [Int], row: Row)] = c.bindings.filter { $0.effect != "prefix" }.map { b in
            let place = CLIKeys.place(of: b), action = place?.action(in: c)
            var does = place.map { CLIKeys.describe($0.action(in: c), in: c) } ?? L10n.of("cli.builtIn", b.effect + ".status", fallback: b.effect)
            // The L1 layer reads the sticks after they are exchanged (`DesktopSession.roled`), so the hand moves the other one.
            if case .macro(let slot)? = place, slot.hasPrefix("rightStick"), c.parameters.swapSticks { does += " · " + L10n.t("cli.keys.swapped.status") }
            let from = place.map { CLIKeys.source($0, app: app, in: current, layer: layer) } ?? ""
            let first = CLISpell.involved(b.trigger).map { id in CLISpell.inputs.firstIndex { $0.id == id } ?? 99 }
            return ([CLIKeys.order(b.trigger)] + first,
                    Row(input: CLISpell.phrase(b.trigger), does: does, name: name(action, ui: ui), from: from))
        }
        return bound.sorted { $0.order.lexicographicallyPrecedes($1.order) }.map(\.row) + sticks(app: app, current: current, ui: ui)
    }

    /// What each stick does by itself: no binding says it.
    package static func sticks(app: CLISpell.App, current: Configuration, ui: String) -> [Row] {
        let p = current.effective(for: app.id).parameters, own = app.id == Configuration.selfApp
        let cursor = own ? "focus" : p.cursorStick ? "cursor" : "off", scroll = own || p.scrollStick ? "scroll" : "off"
        let roles = p.swapSticks ? [scroll, cursor] : [cursor, scroll]
        return zip(["ls", "rs"], roles).map { stick, role in
            Row(input: stick, does: L10n.of("cli.keys.stick", role + ".status"), name: L10n.using(ui) { L10n.of("cli.keys.stick", role + ".status") }, from: "")
        }
    }

    package static func lines(_ rows: [Row]) -> [String] {
        CLIText.columns(rows.map { row in
            // In an English window the name says what the spelling does.
            let name = row.name.lowercased() == row.does.lowercased() ? "" : row.name
            return [row.input, [row.does, name, row.from].filter { !$0.isEmpty }.joined(separator: " · ")]
        })
    }

    /// `keys --all`, `keys <word>`. A word is looked for in every language of a function's name (the user's
    /// may not be the window's), its spelling, its keys
    /// and the input.
    static func reply(_ word: String, app: CLISpell.App, current: Configuration, ui: String) -> CLIReply {
        let all = rows(app: app, current: current, ui: ui)
        let named = word.isEmpty ? [] : L10n.available().map { rows(app: app, current: current, ui: $0) }
        let found = word.isEmpty ? all : all.enumerated().filter { at, row in
            CLILists.matches(word, [row.input, row.does, row.name] + named.map { $0[at].name })
        }.map(\.element)
        let option = app.isGlobal ? "" : " " + app.option
        var lines = [CLIKeys.header(app, current), ""] + Self.lines(found)
        if found.isEmpty {
            lines.append(L10n.t("cli.keys.noMatch.status", ["word": word]))
            lines.append(L10n.t("cli.keys.noMatch.hint", ["all": "dsctl keys --all" + option, "actions": "dsctl actions"]))
        } else { lines += ["", L10n.t("cli.key.next.hint", ["command": "dsctl bind <input> <action>" + option])] }
        return CLIReply(lines: lines, data: ["app": app.id ?? "global", "bindings": found.map {
            ["input": $0.input, "does": $0.does, "name": $0.name, "from": $0.from]
        }])
    }
}
