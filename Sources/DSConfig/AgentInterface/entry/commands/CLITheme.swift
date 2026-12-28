import Foundation

/// TASTE-105: the interface's theme in `dsctl` — every step the 主题 page takes (design.md §3.9): list the themes,
/// look at one, wear one, copy one into a theme of one's own, change one of its eight values, rename and remove it,
/// export it as text and import that text back. Presets are read-only; 警 is held at its floor against 底
/// (`ThemeLook.held`), and a write says so when it moved it. The page hears the change from the file and switches at
/// once, with a voice-coil cue (`ui/src/theme/stored.ts`).
package enum CLITheme {
    static let commands: [CLICommand] = [
        .read("theme", "dsctl theme", most: 0) { c in list(c.current.theme) },
        .read("theme show", "dsctl theme show [theme]", most: 1) { c in try show(c.rest.first, in: c.current.theme) },
        .read("theme export", "dsctl theme export <theme>", most: 1) { c in try export(c.rest.first, in: c.current.theme) },
        .edit("theme use", "dsctl theme use <theme> [--check]", most: 1) { c, draft in try use(c.rest.first, &draft) },
        .edit("theme copy", "dsctl theme copy <theme> <new id> [--name N] [--check]", options: ["--name"], most: 2) { c, draft in
            try copy(c.rest, name: c.args.name, &draft)
        },
        .edit("theme set", "dsctl theme set <theme> <\(fields.joined(separator: "|"))> <value> [--check]", most: 3) { c, draft in try set(c.rest, &draft) },
        .edit("theme rename", "dsctl theme rename <theme> --name N [--check]", options: ["--name"], most: 1) { c, draft in
            try rename(c.rest.first, name: c.args.name, &draft)
        },
        .edit("theme remove", "dsctl theme remove <theme> [--check]", most: 1) { c, draft in try remove(c.rest.first, &draft) },
        .edit("theme import", "dsctl theme import <new id> <text> | --file <file> [--name N] [--check]", options: ["--file", "--name"]) { c, draft in
            try importTheme(c.rest, text: c.args.values["--file"] == nil ? nil : try lines(c), name: c.args.name, &draft)
        },
    ]

    /// The text of `--file` (read where `dsctl` runs).
    static func lines(_ call: CLICall) throws -> String {
        guard !call.inApply else { throw CLIProblem("USAGE", subject: "--file", [L10n.t("cli.haptic.fileInApply.error")]) }
        guard let lines = call.request.lines else { throw CLIProblem("FILE", subject: call.args.values["--file"], [L10n.t("cli.haptic.fileUnread.error")]) }
        return lines.joined(separator: "\n")
    }

    /// What `theme set` changes: the lean and the texture, then the five colours (design.md §3.9). The shape is not one
    /// of them: it is always a parallelogram.
    static let fields = ["angle", "tex"] + ThemeLook.roles

    // MARK: Reading

    /// A theme by what the player typed: a preset's id (any case), or one of their own by id or name.
    static func find(_ word: String?, command: String, in theme: Configuration.Theme) throws -> (id: String, look: ThemeLook) {
        guard let word, !word.isEmpty else { throw CLIProblem.usage(command) }
        if let preset = ThemePresets.all.first(where: { $0.id.lowercased() == word.lowercased() }) { return (preset.id, preset.look) }
        if let look = theme.mine[word] { return (word, look) }
        if let (id, look) = theme.mine.first(where: { $0.value.name == word }) { return (id, look) }
        var lines = [L10n.t("cli.theme.none.error", ["theme": word])]
        if let near = CLISpell.nearest(word, in: ThemePresets.ids + theme.mine.keys.sorted()) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.theme.list.hint"))
        throw CLIProblem("NO_THEME", subject: word, lines)
    }
    static func isPreset(_ id: String) -> Bool { ThemePresets.look(id) != nil }
    static func name(_ id: String, in theme: Configuration.Theme) -> String {
        theme.name(id)
    }
    /// `grid  Grid · 16° glow`.
    static func summary(_ look: ThemeLook) -> String {
        "\(angle(look.angle))° \(look.tex) · " + ThemeLook.roles.compactMap { look.colors[$0] }.joined(separator: " ")
    }
    static func angle(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }

    static func list(_ theme: Configuration.Theme) -> CLIReply {
        func row(_ id: String, _ name: String, _ look: ThemeLook) -> [String] {
            [(id == theme.current ? "▶ " : "  ") + id, name, summary(look)]
        }
        var lines = [L10n.t("cli.theme.title"), L10n.t("cli.theme.presets.label")]
        lines += CLIText.columns(ThemePresets.all.map { row($0.id, $0.name, $0.look) }, indent: "  ")
        lines.append(L10n.t("cli.theme.mine.label", ["count": theme.mine.count, "max": Configuration.Theme.maxMine]))
        if theme.mine.isEmpty { lines.append("    " + L10n.t("cli.theme.mine.empty.status")) }
        else { lines += CLIText.columns(theme.mine.keys.sorted().map { row($0, theme.mine[$0]!.name, theme.mine[$0]!) }, indent: "  ") }
        lines.append(L10n.t("cli.theme.current.status", ["theme": theme.current, "name": theme.currentName]))
        lines.append(L10n.t("cli.theme.more.hint"))
        return CLIReply(lines: lines, data: [
            "current": theme.current,
            "currentName": theme.currentName,
            "presets": ThemePresets.all.map { ["id": $0.id, "name": $0.name] },
            "mine": theme.mine.keys.sorted().map { ["id": $0, "name": theme.mine[$0]!.name] },
        ])
    }

    static func show(_ word: String?, in theme: Configuration.Theme) throws -> CLIReply {
        let (id, look) = try find(word ?? theme.current, command: "theme show", in: theme)
        let preset = isPreset(id)
        var lines = [L10n.t(preset ? "cli.theme.show.preset.title" : "cli.theme.show.mine.title", ["theme": id, "name": name(id, in: theme)])]
        if id == theme.current { lines.append("  " + L10n.t("cli.theme.worn.status")) }
        var rows: [[String]] = [
            ["angle", angle(look.angle) + "°", L10n.t("cli.theme.field.angle.hint")],
            ["tex", look.tex, L10n.t("cli.theme.field.tex.hint")],
        ]
        for role in ThemeLook.roles { rows.append([role, look.colors[role] ?? "", L10n.t(roleHints[role]!)]) }
        lines += CLIText.columns(rows, indent: "  ")
        let paper = look.colors["paper"] ?? "#ffffff", alert = look.colors["alert"] ?? "#000000"
        let contrast = ThemeColor.contrast(alert, paper)
        lines.append(L10n.t("cli.theme.alertContrast.status", ["ratio": String(format: "%.1f", contrast), "floor": String(format: "%.0f", ThemeColor.alertFloor)]))
        lines.append(L10n.t(preset ? "cli.theme.preset.hint" : "cli.theme.mine.hint", ["theme": id]))
        return CLIReply(lines: lines, data: ["id": id, "name": name(id, in: theme), "preset": preset, "current": id == theme.current,
                                            "theme": look.object(named: false)])
    }

    /// TASTE-603: one theme as its share text (`ThemeShare`), the same the page's 导出 gives and `theme import` reads.
    static func export(_ word: String?, in theme: Configuration.Theme) throws -> CLIReply {
        let (id, look) = try find(word, command: "theme export", in: theme)
        var named = look; named.name = name(id, in: theme); named.from = nil
        let text = ThemeShare.encode(name: named.name, named)
        return CLIReply(lines: [text], data: ["id": id, "text": text, "theme": named.object(named: true)])
    }

    /// What each colour is for, in design.md §3.9's words.
    static let roleHints = ["paper": "cli.theme.field.paper.hint", "ink": "cli.theme.field.ink.hint", "slab": "cli.theme.field.slab.hint",
                            "acid": "cli.theme.field.acid.hint", "alert": "cli.theme.field.alert.hint"]

    // MARK: Writing

    /// The theme chosen (衣架). PF-02: there is one; a Profile no longer puts its own on (`--app` is not an option).
    static func use(_ word: String?, _ draft: inout CLIDraft) throws {
        let (id, _) = try find(word, command: "theme use", in: draft.configuration.theme)
        try draft.change { doc in doc.set(["theme", "current"], id) }
    }

    /// A new id for one of the player's own themes: free, well formed, and room for it.
    static func newID(_ id: String?, command: String, in theme: Configuration.Theme) throws -> String {
        guard let id, !id.isEmpty else { throw CLIProblem.usage(command) }
        guard Configuration.Theme.validID(id) else {
            throw CLIProblem("BAD_NAME", subject: id, [L10n.t(isPreset(id) ? "cli.theme.idPreset.error" : "cli.theme.id.error", ["theme": id])])
        }
        guard theme.mine[id] == nil else { throw CLIProblem("EXISTS", subject: id, [L10n.t("cli.theme.exists.error", ["theme": id])]) }
        guard theme.mine.count < Configuration.Theme.maxMine else {
            throw CLIProblem("FULL", subject: id, [L10n.t("cli.theme.full.error", ["max": Configuration.Theme.maxMine]), L10n.t("cli.theme.full.hint")])
        }
        return id
    }
    static func checkName(_ name: String) throws -> String {
        guard ThemeLook.validName(name) else { throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.theme.name.error", ["max": ThemeLook.nameLength])]) }
        return name
    }
    /// Writes one of the player's own themes, 警 held; says so when holding moved it.
    static func put(_ id: String, _ look: ThemeLook, _ draft: inout CLIDraft) throws {
        let held = look.held
        if held.colors["alert"] != look.colors["alert"] {
            draft.notes.append(L10n.t("cli.theme.alertHeld.status", ["from": look.colors["alert"] ?? "", "to": held.colors["alert"] ?? "",
                                                                     "floor": String(format: "%.0f", ThemeColor.alertFloor)]))
        }
        try draft.change { doc in doc.set(["theme", "mine", id], held.object(named: true)) }
    }

    static func copy(_ words: [String], name: String?, _ draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("theme copy") }
        let theme = draft.configuration.theme
        let (from, look) = try find(words[0], command: "theme copy", in: theme)
        let id = try newID(words[1], command: "theme copy", in: theme)
        var copy = look
        copy.name = try checkName(name ?? id)
        copy.from = from
        try put(id, copy, &draft)
    }

    /// One of the player's own, or the refusal that sends them to `theme copy`.
    static func own(_ word: String?, command: String, in theme: Configuration.Theme) throws -> (id: String, look: ThemeLook) {
        let found = try find(word, command: command, in: theme)
        guard !isPreset(found.id) else {
            throw CLIProblem("READ_ONLY", subject: found.id, [L10n.t("cli.theme.readOnly.error", ["theme": found.id]),
                                                              L10n.t("cli.theme.readOnly.hint", ["theme": found.id])])
        }
        return found
    }

    static func set(_ words: [String], _ draft: inout CLIDraft) throws {
        guard words.count == 3 else { throw CLIProblem.usage("theme set") }
        var (id, look) = try own(words[0], command: "theme set", in: draft.configuration.theme)
        let field = words[1].lowercased(), value = words[2]
        func bad(_ key: String, _ values: [String: Any] = [:]) -> CLIProblem {
            CLIProblem("BAD_VALUE", subject: value, [L10n.t(key, values.merging(["value": value]) { a, _ in a }), CLIHelp.usageLine("theme set")])
        }
        switch field {
        case "tex":
            guard ThemeLook.textures.contains(value.lowercased()) else { throw bad("cli.theme.tex.error", ["textures": ThemeLook.textures.joined(separator: ", ")]) }
            look.tex = value.lowercased()
        case "angle":
            let text = value.hasSuffix("°") ? String(value.dropLast()) : value
            guard let number = Double(text), number.isFinite, ThemeLook.angles.contains(number) else {
                throw bad("cli.theme.angle.error", ["min": Int(ThemeLook.angles.lowerBound), "max": Int(ThemeLook.angles.upperBound)])
            }
            look.angle = number
        case _ where ThemeLook.roles.contains(field):
            var color = value.lowercased()
            if !color.hasPrefix("#") { color = "#" + color }
            guard ThemeLook.validColor(color) else { throw bad("cli.theme.color.error") }
            look.colors[field] = color
        default:
            throw CLIProblem("BAD_FIELD", subject: words[1], [L10n.t("cli.theme.field.error", ["field": words[1], "fields": fields.joined(separator: ", ")]),
                                                              CLIHelp.usageLine("theme set")])
        }
        try put(id, look, &draft)
    }

    static func rename(_ word: String?, name: String?, _ draft: inout CLIDraft) throws {
        guard let name else { throw CLIProblem.usage("theme rename") }
        var (id, look) = try own(word, command: "theme rename", in: draft.configuration.theme)
        look.name = try checkName(name)
        try draft.change { doc in doc.set(["theme", "mine", id], look.object(named: true)) }
    }

    /// Removing the theme being worn puts 晴空 back on, and says so.
    static func remove(_ word: String?, _ draft: inout CLIDraft) throws {
        let theme = draft.configuration.theme
        let (id, _) = try own(word, command: "theme remove", in: theme)
        let worn = theme.current == id
        if worn { draft.notes.append(L10n.t("cli.theme.removedWorn.status", ["theme": ThemePresets.defaultID])) }
        try draft.change { doc in
            doc.set(["theme", "mine", id], nil)
            if worn { doc.set(["theme", "current"], ThemePresets.defaultID) }
        }
    }

    /// `theme export`'s text, given after the id or with `--file` (or `--file -`). Its name is used unless `--name`
    /// gives another; 警 goes through the same floor as every write (`put`).
    static func importTheme(_ words: [String], text file: String?, name: String?, _ draft: inout CLIDraft) throws {
        let id = try newID(words.first, command: "theme import", in: draft.configuration.theme)
        guard let text = file ?? (words.count > 1 ? words.dropFirst().joined(separator: " ") : nil) else { throw CLIProblem.usage("theme import") }
        var look: ThemeLook
        do { look = try ThemeShare.decode(text).look }
        catch let problem as ThemeShare.Problem {
            throw CLIProblem("BAD_TEXT", subject: id, [L10n.t("cli.theme.import.error", ["reason": problem.text]), L10n.t("cli.theme.import.hint")])
        }
        look.name = try checkName(name ?? look.name)
        try put(id, look, &draft)
    }

    // MARK: Change lines

    /// `Theme: Clear Sky → Grid` · `Theme night-desk (夜里的桌子) added: para 12° glow · …`.
    static let describer = CLIChanges.Describer(claims: { $0.first == Configuration.Theme.key }) { _, a, b in
        var out: [String] = []
        let (x, y) = (a.theme, b.theme)
        for id in Set(x.mine.keys).union(y.mine.keys).sorted() where x.mine[id] != y.mine[id] {
            switch (x.mine[id], y.mine[id]) {
            case (nil, let new?): out.append(L10n.t("cli.theme.added.status", ["theme": id, "name": new.name, "look": summary(new)]))
            case (_?, nil): out.append(L10n.t("cli.theme.removed.status", ["theme": id]))
            case (let old?, let new?):
                if old.name != new.name { out.append(L10n.t("cli.theme.renamed.status", ["theme": id, "old": old.name, "new": new.name])) }
                var shape = old; shape.name = new.name
                if shape != new { out.append(L10n.t("cli.theme.changed.status", ["theme": id, "old": summary(old), "new": summary(new)])) }
            default: break
            }
        }
        if x.current != y.current {
            out.append(L10n.t("cli.theme.use.status", ["old": name(x.current, in: x), "new": name(y.current, in: y), "theme": y.current]))
        }
        return out
    }
}
