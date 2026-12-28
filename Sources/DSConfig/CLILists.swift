import Foundation

/// AC-TEXT: the long lists — apps, actions, macros, key names — 20 to a page, each searchable by a word, each line
/// written so it can be copied into a command.
package enum CLILists {
    /// `apps`, `actions`, `macros`, `keyboard`.
    static let commands: [CLICommand] = [
        .read("apps", "dsctl apps [word] [--page N]", options: ["--page"]) { c in apps(c.text, page: c.args.page, current: c.current, front: c.host.runtime.frontApp) },
        .read("actions", "dsctl actions [word] [--page N]", options: ["--page"]) { c in actions(c.text, page: c.args.page, current: c.current) },
        .read("macros", "dsctl macros [word] [--page N]", options: ["--page"]) { c in macros(c.text, page: c.args.page, current: c.current) },
        .read("keyboard", "dsctl keyboard [word]", options: ["--page"], readsFile: false) { c in keyboard(c.text, page: c.args.page) },
    ]

    static func matches(_ word: String, _ fields: [String]) -> Bool {
        word.isEmpty || fields.contains { $0.lowercased().contains(word.lowercased()) }
    }
    static func footer(_ total: Int, shown: Int, word: String, command: String, page: Int?, footer: String?) -> [String] {
        var out: [String] = []
        if let footer { out.append(footer) }
        if total == 0 { out.append(word.isEmpty ? L10n.t("cli.list.empty.status") : L10n.t("cli.list.noMatch.status", ["word": word])) }
        return out
    }

    // MARK: apps

    package static func apps(_ word: String, page: Int?, current: Configuration, front: String?) -> CLIReply {
        var known = CLISpell.apps(named: Array(current.apps.keys))
        if let i = known.firstIndex(where: { $0.id == Configuration.selfApp }) { known[i].name = "DS Control" } else { known.append((Configuration.selfApp, "DS Control")) }
        let found = known.filter { matches(word, [$0.name, $0.id]) }.sorted {
            (current.apps[$0.id] == nil ? 1 : 0, $0.name.lowercased()) < (current.apps[$1.id] == nil ? 1 : 0, $1.name.lowercased())
        }
        let (slice, more) = CLIText.page(found, page: page, command: "dsctl apps" + (word.isEmpty ? "" : " " + CLISpell.quoted(word)))
        let rows = slice.map { app -> [String] in
            var notes: [String] = []
            if current.apps[app.id] != nil { notes.append(L10n.t(current.profileOff(app.id) ? "cli.apps.off.status" : "cli.apps.own.status")) }
            if app.id == front { notes.append(L10n.t("cli.apps.front.status")) }
            if InstalledApps.app(app.id) == nil, app.id != Configuration.selfApp { notes.append(L10n.t("cli.apps.missing.status")) }
            return [CLISpell.quoted(app.name), app.id, notes.joined(separator: " · ")]
        }
        // Both numbers are of the apps listed: `apps chrome` is 1 app, of which 0 or 1 has its own settings.
        let own = found.filter { current.apps[$0.id] != nil }.count
        var lines = [L10n.t("cli.apps.title.status", ["count": found.count, "own": own]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines += footer(found.count, shown: rows.count, word: word, command: "dsctl apps", page: page, footer: more)
        lines.append(L10n.t("cli.apps.use.hint"))
        return CLIReply(lines: lines, data: ["apps": slice.map { ["name": $0.name, "id": $0.id, "ownSettings": current.apps[$0.id] != nil, "profileOff": current.profileOff($0.id)] }, "count": found.count])
    }

    // MARK: actions

    package static func label(_ action: Configuration.Action) -> String {
        // The system's own actions (Pad Lock, Reach) have their names with the gestures.
        L10n.of("app.config.catalog", action.rawValue + ".name", fallback: Configuration.Input.actionLabels[action.rawValue] ?? CLISpell.spell(action) ?? action.rawValue)
    }

    package static func actions(_ word: String, page: Int?, current: Configuration) -> CLIReply {
        // In every language: the user's may not be the window's.
        let languages = word.isEmpty ? [] : L10n.available()
        let found = CLISpell.actions.filter { item in
            matches(word, [item.spelling, label(item.action)] + languages.map { L10n.using($0) { label(item.action) } })
        }
        let (slice, more) = CLIText.page(found, page: page, command: "dsctl actions" + (word.isEmpty ? "" : " " + CLISpell.quoted(word)))
        let rows = slice.map { item -> [String] in
            var notes = [label(item.action)]
            if let plan = current.plan(of: item.action), item.action.shortcut != nil || item.action == .cmd_grave { notes.append(CLIKeys.keys(plan)) }
            if item.action.system { notes.append(L10n.t("cli.actions.system.status")) }
            if item.action == .computers { notes.append(L10n.t("cli.actions.computers.status")) }
            if item.action.interface { notes.append(L10n.t("cli.actions.interface.status")) }
            // Where it is now: finding the action is mostly a way to ask which key does it.
            let uses = item.action == .none ? [] : CLIKeys.uses(item.action, in: current).map { ($0.app.map { CLISpell.appName($0) + " " } ?? "") + $0.phrase }
            if !uses.isEmpty { notes.append(L10n.t("cli.actions.on.status", ["list": uses.prefix(3).joined(separator: ", ") + (uses.count > 3 ? ", …" : "")])) }
            return [item.spelling, notes.joined(separator: " · ")]
        }
        var lines = [L10n.t("cli.actions.title.status", ["count": found.count]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines += footer(found.count, shown: rows.count, word: word, command: "dsctl actions", page: page, footer: more)
        if found.isEmpty, !word.isEmpty { lines.append(L10n.t("cli.action.useKeys.hint")) }
        lines.append(L10n.t("cli.actions.use.hint"))
        return CLIReply(lines: lines, data: ["actions": slice.map { ["spelling": $0.spelling, "label": label($0.action)] }, "count": found.count])
    }

    // MARK: macros

    /// Where a macro is bound: `Global hold l1 then r1`, `Google Chrome l2`.
    package static func uses(of raw: String, in current: Configuration) -> [String] {
        var out: [String] = []
        func scan(_ c: Configuration, _ scope: String, own: Configuration?) {
            for b in c.bindings where b.effect == raw {
                // An app shows only what is its own; what it inherits is Global's line.
                if let own, let place = CLIKeys.place(of: b), place.action(in: own) == place.action(in: current) { continue }
                out.append(scope + " " + CLISpell.phrase(b.trigger))
            }
        }
        scan(current, "Global", own: nil)
        for id in current.apps.keys.sorted() { scan(current.apps[id]!, CLISpell.appName(id), own: current.apps[id]) }
        if current.returnGuard.rawValue == raw { out.append("Global return-guard") }
        return out
    }

    package static func macros(_ word: String, page: Int?, current: Configuration) -> CLIReply {
        let handles = CLISpell.macroHandles(current)
        let names = CLISpell.userMacros(current).filter { name in
            matches(word, [name, handles[name] ?? "", CLIKeys.macroSummary("user:" + name, in: current)])
        }
        let (slice, more) = CLIText.page(names, page: page, command: "dsctl macros" + (word.isEmpty ? "" : " " + CLISpell.quoted(word)))
        let rows = slice.map { name -> [String] in
            let used = uses(of: "user:" + name, in: current)
            return [handles[name] ?? name, handles[name] == name ? "" : name, CLIKeys.macroSummary("user:" + name, in: current),
                    used.isEmpty ? L10n.t("cli.macros.unused.status") : L10n.t("cli.macros.used.status", ["count": used.count, "first": used[0]])]
        }
        var lines = [L10n.t("cli.macros.title.status", ["count": names.count]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines += footer(names.count, shown: rows.count, word: word, command: "dsctl macros", page: page, footer: more)
        lines.append(L10n.t("cli.macros.use.hint"))
        return CLIReply(lines: lines, data: ["macros": slice.map { ["handle": handles[$0] ?? $0, "name": $0, "does": CLIKeys.macroSummary("user:" + $0, in: current),
                                                                    "usedBy": uses(of: "user:" + $0, in: current)] }, "count": names.count])
    }

    // MARK: keyboard

    package static let modifiers = ["cmd", "shift", "option", "ctrl", "fn"]

    package static func keyboard(_ word: String, page: Int?) -> CLIReply {
        let all = Set(KeyNames.byCode.values)
        func sorted(_ names: [String]) -> [String] { names.sorted { ($0.count, $0) < ($1.count, $1) } }
        let groups: [(String, [String])] = [
            ("modifiers", modifiers + sorted(all.filter { $0.hasPrefix("right") && $0 != "right" })),
            ("letters", sorted(all.filter { $0.count == 1 && $0.first!.isLetter })),
            ("digits", sorted(all.filter { $0.count == 1 && $0.first!.isNumber })),
            ("symbols", sorted(all.filter { $0.count == 1 && !$0.first!.isLetter && !$0.first!.isNumber })),
            ("function", all.filter { $0.range(of: "^f[0-9]+$", options: .regularExpression) != nil }.sorted { Int($0.dropFirst())! < Int($1.dropFirst())! }),
            ("keypad", sorted(all.filter { $0.hasPrefix("keypad") })),
        ]
        let grouped = Set(groups.flatMap(\.1))
        let other = sorted(all.filter { !grouped.contains($0) })
        var lines = [L10n.t("cli.keyboard.title.status"), ""]
        var data: [String: [String]] = [:]
        for (group, names) in groups + [("other", other)] {
            let shown = names.filter { matches(word, [$0]) }
            guard !shown.isEmpty else { continue }
            data[group] = shown
            lines.append("  " + L10n.of("cli.keyboard.group", group + ".label", fallback: group))
            lines += CLIHelp.wrap(shown, indent: "    ")
        }
        if data.isEmpty { lines.append(L10n.t("cli.list.noMatch.status", ["word": word])) }
        lines += ["", L10n.t("cli.keyboard.use.hint")]
        return CLIReply(lines: lines, data: data)
    }
}
