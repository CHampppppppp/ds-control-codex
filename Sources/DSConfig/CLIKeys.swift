import Foundation

/// AC-TEXT (redesign.md §三): buttons first. Where an input pattern lives in the configuration, what a binding reads
/// like, and the commands `keys`, `key`, `free`, `bind`, `unbind`.
package enum CLIPlace: Hashable {
    /// A button of the base layer (`base.<slot>`): a press, Options or the touchpad held.
    case base(String)
    /// The L1 layer (`macro.<slot>`): `hold l1 then <input>`.
    case macro(String)
    /// A combo (`triggers.<key>`).
    case trigger(Bindings.Trigger)
    /// A system gesture (`input.gestures.<key>`), the same in every app.
    case gesture(Bindings.Trigger)

    var isGesture: Bool { if case .gesture = self { return true } else { return false } }

    /// Where a pattern goes when it is bound to an ordinary action.
    package static func of(_ trigger: Bindings.Trigger) -> CLIPlace {
        let base = Configuration.builtIn.base.keys, macro = Configuration.builtIn.macro.keys
        switch trigger.gesture {
        case .tap where base.contains(trigger.inputs[0]): return .base(trigger.inputs[0])
        case .hold where trigger.seconds == nil && trigger.inputs == ["options"]: return .base("optionsHold")
        case .hold where trigger.seconds == nil && trigger.inputs == ["touchpad"]: return .base("touchpadHold")
        case .seq where trigger.prefix == ["l1"] && trigger.inputs.count == 1 && macro.contains(trigger.inputs[0]): return .macro(trigger.inputs[0])
        default: return .trigger(trigger)
        }
    }
    /// The pattern a place answers to.
    package var trigger: Bindings.Trigger {
        switch self {
        case .base("optionsHold"): return .init(.hold, ["options"])
        case .base("touchpadHold"): return .init(.hold, ["touchpad"])
        case .base(let slot): return .init(.tap, [slot])
        case .macro(let slot): return .init(.seq, [slot], after: ["l1"])
        case .trigger(let t), .gesture(let t): return t
        }
    }
    package var phrase: String { CLISpell.phrase(trigger) }

    /// Its path in the document (`ConfigDocument`): Global's, or inside the app's Profile. A system gesture is Global's.
    package func path(app: String?) -> [String] {
        let profile = app.map { ["apps", $0] } ?? []
        switch self {
        case .base(let slot): return profile + ["base", slot]
        case .macro(let slot): return profile + ["macro", slot]
        case .trigger(let t): return profile + ["triggers", t.key]
        case .gesture(let t): return ["input", "gestures", t.key]
        }
    }
    /// What it does in a configuration (an app's effective one); nil when nothing is bound there.
    package func action(in c: Configuration) -> Configuration.Action? {
        let found: Configuration.Action?
        switch self {
        case .base(let slot): found = c.base[slot]
        case .macro(let slot): found = c.macro[slot]
        case .trigger(let t): found = c.triggers[t]
        case .gesture(let t): found = c.input.gestures[t]
        }
        return found == Configuration.Action.none ? nil : found
    }
    /// The place a document path names (`base/l2`, `apps/<id>/triggers/<key>`), with the app it is in.
    package static func at(_ path: [String]) -> (place: CLIPlace, app: String?)? {
        var path = path, app: String? = nil
        if path.first == "apps", path.count >= 4 { app = path[1]; path = Array(path.dropFirst(2)) }
        switch (path.first, path.count) {
        case ("base", 2): return (.base(path[1]), app)
        case ("macro", 2): return (.macro(path[1]), app)
        case ("triggers", 2): return Bindings.Trigger(path[1]).map { (.trigger($0), app) }
        case ("input", 3) where path[1] == "gestures" && app == nil: return Bindings.Trigger(path[2]).map { (.gesture($0), nil) }
        default: return nil
        }
    }
}

package enum CLIKeys {
    /// `keys`, `key`, `free`, `bind`, `unbind` (AC-COVER B0: the engine's table, `CLICommands`).
    static let commands: [CLICommand] = [
        .read("keys", "dsctl keys [word] [--app A] [--all]", options: ["--app", "--all"]) { c in
            guard c.args.all || !c.rest.isEmpty else { return keys(app: try c.app(), current: c.current) }
            return CLIKeySheet.reply(c.text, app: try c.app(), current: c.current, ui: c.ui)
        },
        .read("key", "dsctl key <input> [--app A]", options: ["--app"]) { c in
            guard c.rest.count == 1 else {
                if c.rest.count > 1, (try? CLISpell.gesture(c.rest)) != nil {
                    throw CLIProblem("USAGE", subject: "key", [L10n.t("cli.key.oneInput.error"), CLIHelp.usageLine("key")])
                }
                throw CLIProblem.usage("key")
            }
            return try key(c.rest[0], app: try c.app(), current: c.current, ui: c.ui)
        },
        .read("free", "dsctl free [--app A]", options: ["--app"], most: 0) { c in free(app: try c.app(), current: c.current) },
        .edit("bind", "dsctl bind <input> <action> [--app A] [--name N] [--replace] [--feel F [--gain G]] [--check]",
              options: ["--app", "--name", "--replace", "--feel", "--gain"]) { c, draft in
            try bind(c.rest, app: try c.app(), name: c.args.name, replace: c.args.replace, feel: c.args.values["--feel"], gain: c.args.values["--gain"], draft: &draft)
        },
        .edit("unbind", "dsctl unbind <input> [--app A] [--check]", options: ["--app"]) { c, draft in
            try unbind(c.rest, app: try c.app(), draft: &draft)
        },
    ]

    // MARK: Reading a binding

    /// What an action reads like: `paste (cmd+v)`, `上一个标签页 (cmd+shift+[)`, `keys cmd+t`, `open GitHub`.
    package static func describe(_ action: Configuration.Action?, in c: Configuration) -> String {
        guard let action, action != .none else { return L10n.t("cli.free.status") }
        switch action {
        case .user(let name): return name + " (" + macroSummary(action.rawValue, in: c) + ")"
        case .binding: return macroSummary(action.rawValue, in: c)
        case .text(let text): return "type " + short(text)
        case .open(let target): return "open " + openName(target)
        case .system_wheel(let name): return "loadout " + name
        default:
            let spelling = CLISpell.spell(action) ?? action.rawValue
            if let plan = c.plan(of: action), action.shortcut != nil || action == .cmd_grave { return spelling + " (" + keys(plan) + ")" }
            return spelling
        }
    }
    /// AC-COVER B8: every place that runs `action`: Global's system gestures and places, then each app's own (where it
    /// is not Global's). `trigger` is the gesture's, nil for a place.
    package static func uses(_ action: Configuration.Action, in c: Configuration) -> [(app: String?, trigger: Bindings.Trigger?, phrase: String)] {
        var out: [(app: String?, trigger: Bindings.Trigger?, phrase: String)] = []
        for (trigger, bound) in c.input.gestures.sorted(by: { $0.key.key < $1.key.key }) where bound == action {
            out.append((nil, trigger, CLISpell.phrase(trigger)))
        }
        func places(_ conf: Configuration) -> [CLIPlace] {
            conf.base.keys.sorted().map(CLIPlace.base) + conf.macro.keys.sorted().map(CLIPlace.macro)
                + conf.triggers.keys.sorted { $0.key < $1.key }.map(CLIPlace.trigger)
        }
        for place in places(c) where place.action(in: c) == action { out.append((nil, nil, place.phrase)) }
        for id in c.apps.keys.sorted() {
            let mine = c.effective(for: id), start = c.appStart(id)
            for place in places(mine) where place.action(in: mine) == action && place.action(in: start) != action { out.append((id, nil, place.phrase)) }
        }
        return out
    }
    package static func keys(_ codes: [Int]) -> String { codes.map(KeyNames.name).joined(separator: "+") }
    /// XP-104: a plan's keys in the CLI's spelling (the key-code names; a key a Mac does not have by its name).
    package static func keys(_ plan: Configuration.KeyPlan) -> String {
        plan.chord.map { $0.macCode.map(KeyNames.name) ?? $0.name }.joined(separator: "+")
    }
    static func short(_ text: String) -> String {
        let one = text.replacingOccurrences(of: "\n", with: "⏎")
        return "\"" + (one.count > 40 ? String(one.prefix(37)) + "…" : one) + "\""
    }
    /// A bundle id as the app's name, a link or a path as written.
    static func openName(_ target: String) -> String {
        if !target.contains("/"), !target.contains(":"), target.contains("."), InstalledApps.app(target) != nil { return InstalledApps.name(target) }
        return target
    }
    /// What a macro does: its keys, or its steps.
    package static func macroSummary(_ id: String, in c: Configuration) -> String {
        if let plan = c.macros[id] { return (plan.mode == .hold ? "hold keys " : "keys ") + keys(plan) }
        guard let steps = c.sequences[id] else { return L10n.t("cli.macro.missing.status") }
        let said = steps.map(step)
        if said.count == 1 { return said[0] }
        let joined = said.prefix(3).joined(separator: ", ")
        return L10n.t("cli.macro.steps.status", ["count": steps.count, "steps": joined + (said.count > 3 ? ", …" : "")])
    }
    static func step(_ step: MacroStep) -> String {
        switch step {
        case .key(let plan): return "keys " + keys(plan)
        case .delay(let ms): return "wait \(ms)ms"
        case .text(let text): return "type " + short(text)
        case .open(let target): return "open " + openName(target)
        }
    }

    /// Where a binding in an app's view comes from: its own, Global's, DS Control's default, built in, a system gesture.
    /// AC-COVER B2: what is the app's own is the key facts' (`KeyFacts`), the same the page's manual shows.
    package static func source(_ place: CLIPlace, app: CLISpell.App, in current: Configuration, layer: LayerFacts? = nil) -> String {
        if case .gesture = place { return L10n.t("cli.source.system.status") }
        // FACTORY: a factory shortcut still on its factory action, where nobody set it.
        let factory: Bool = {
            let trigger: Bindings.Trigger, now: (Configuration) -> Configuration.Action?
            switch place {
            case .trigger(let t): trigger = t; now = { $0.triggers[t] }
            case .macro(let slot): trigger = Bindings.Trigger(.seq, [slot], after: ["l1"]); now = { $0.macro[slot] }
            default: return false
            }
            guard let action = Configuration.factoryShortcuts[trigger] else { return false }
            return now(current.effective(for: app.id)) == action && now(current) == action
        }()
        guard let id = app.id, current.apps[id] != nil else { return factory ? L10n.t("cli.source.factory.status") : "" }
        if (layer ?? KeyFacts.layer(current, app: id)).own(place) == nil {
            if factory { return L10n.t("cli.source.factory.status") }
            return id == Configuration.selfApp ? L10n.t("cli.source.selfDefault.status") : L10n.t("cli.source.global.status")
        }
        return L10n.t("cli.source.own.status", ["app": app.name])
    }
    /// The app's own value at a place (it differs from where its Profile starts).
    static func isOwn(_ place: CLIPlace, app: CLISpell.App, in current: Configuration, layer: LayerFacts? = nil) -> Bool {
        guard let id = app.id, current.apps[id] != nil else { return app.isGlobal }
        if case .gesture = place { return false }
        return (layer ?? KeyFacts.layer(current, app: id)).own(place) != nil
    }

    /// The place a binding of `Configuration.bindings` sits in (nil for a built-in one or a prefix's claim).
    package static func place(of b: Bindings.Binding) -> CLIPlace? {
        if b.path.hasPrefix("base.") { return .base(String(b.path.dropFirst(5))) }
        if b.path.hasPrefix("macro.") { return .macro(String(b.path.dropFirst(6))) }
        if b.path.hasPrefix("triggers.") { return .trigger(b.trigger) }
        if b.path.hasPrefix("input.gestures.") { return .gesture(b.trigger) }
        return nil
    }
    /// What asking about an input also covers: L2 pulled to the end with L2, every part of the touchpad with it.
    static func widened(_ id: String) -> Set<String> {
        var out: Set<String> = [id]
        if id == "l2" || id == "r2" { out.insert(id + "Full") }
        if id == "touchpad" { out.formUnion(Bindings.touch.keys) }
        if id == "leftStick" || id == "rightStick" {
            let short = id == "leftStick" ? "ls" : "rs"
            for way in ["Up", "Down", "Left", "Right"] { out.insert(id + way); out.insert(short + way) }
        }
        return out
    }
    /// Every binding the effective configuration has that involves all of `inputs`, with its place.
    static func involving(_ inputs: [String], in c: Configuration) -> [(place: CLIPlace?, binding: Bindings.Binding)] {
        let wanted = inputs.map(widened)
        return c.bindings.filter { b in
            b.effect != "prefix" && wanted.allSatisfy { !$0.isDisjoint(with: CLISpell.involved(b.trigger)) }
        }.map { (place(of: $0), $0) }
    }

    static func order(_ t: Bindings.Trigger) -> Int {
        switch t.gesture {
        case .tap: return 0
        case .double: return 1
        case .hold: return t.seconds == nil && t.inputs.count == 1 ? 2 : 3
        case .chord: return 4
        case .seq: return 5
        }
    }

    // MARK: keys

    package static func keys(app: CLISpell.App, current: Configuration) -> CLIReply {
        let c = current.effective(for: app.id), layer = app.id.map { KeyFacts.layer(current, app: $0) }
        var rows: [[String]] = []
        for button in CLISpell.buttons {
            let tap = CLIPlace.base(button)
            var extra: [String] = []
            var shown: Set<String> = ["base." + button]
            for hold in ["optionsHold", "touchpadHold"] where hold.hasPrefix(button) {
                extra.append("hold: " + describe(CLIPlace.base(hold).action(in: c), in: c)); shown.insert("base." + hold)
            }
            let others = involving([button], in: c).filter { !shown.contains($0.binding.path) }.count
            if others > 0 { extra.append(L10n.t("cli.keys.more.status", ["count": others])) }
            var said = describe(tap.action(in: c), in: c)
            if !app.isGlobal, isOwn(tap, app: app, in: current, layer: layer) { said += " · " + L10n.t("cli.keys.own.status") }
            // AC-COVER B3: a feel chosen there, and what L2 / R2 rest at when it is not off.
            let feel = tap.action(in: c) == nil ? "" : CLIFeels.note(tap, app: app.id, in: current)
            said += feel
            if button == "l2" || button == "r2" {
                let rest = CLIFeels.resting(button, app: app.id, in: current)
                if rest.effect != "off" || (app.id != nil && current.ownResting(button, app: app.id) != nil) { extra.append(L10n.t("cli.rest.short.status", ["effect": rest.effect]) + (rest.from.map { " (" + $0 + ")" } ?? "")) }
            }
            rows.append([CLISpell.spell(button), said, extra.joined(separator: " · "), feel])
        }
        for stick in CLIKeySheet.sticks(app: app, current: current, ui: CLIEngine.language) {
            let others = involving([CLISpell.id(stick.input)!], in: c).count
            rows.append([stick.input, stick.does, others > 0 ? L10n.t("cli.keys.more.status", ["count": others]) : "", ""])
        }
        var lines = [header(app, current, layer: layer)] + [""] + CLIText.columns(rows.map { Array($0.prefix(3)) }) + [""]
        let option = app.isGlobal ? "" : " " + app.option
        lines.append(L10n.t("cli.keys.next.hint", ["key": "dsctl key <input>" + option, "free": "dsctl free" + option]))
        lines.append(L10n.t("cli.keys.search.hint", ["word": "dsctl keys <word>" + option, "all": "dsctl keys --all" + option]))
        return CLIReply(lines: lines, data: ["app": app.id ?? "global", "rows": rows.map { row -> [String: Any] in
            var out: [String: Any] = ["input": row[0], "press": row[1], "more": row[2]]
            if !row[3].isEmpty { out["feel"] = String(row[3].dropFirst(3)) }
            return out
        }])
    }

    /// `Google Chrome — no own settings yet; everything comes from Global.` The count is the key facts' (the number on
    /// the page's card).
    static func header(_ app: CLISpell.App, _ current: Configuration, layer: LayerFacts? = nil) -> String {
        guard let id = app.id else { return L10n.t("cli.keys.global.status") }
        guard current.apps[id] != nil else { return L10n.t("cli.keys.noProfile.status", ["app": app.name]) }
        let count = (layer ?? KeyFacts.layer(current, app: id)).entries.count
        let text = count == 0 ? L10n.t("cli.keys.noOwnKeys.status", ["app": app.name]) : L10n.t("cli.keys.profile.status", ["app": app.name, "count": count])
        return current.profileOff(id) ? text + "\n" + CLIProfile.offNote(app) : text
    }

    // MARK: key

    package static func key(_ word: String, app: CLISpell.App, current: Configuration, ui: String = CLIEngine.language) throws -> CLIReply {
        let ids = try word.split(separator: "+", omittingEmptySubsequences: false).map(String.init).map { part -> String in
            guard let id = CLISpell.id(part) else { throw CLIProblem.noInput(part) }
            return id
        }
        let c = current.effective(for: app.id), option = app.isGlobal ? "" : " " + app.option
        let facts = app.id.map { KeyFacts.layer(current, app: $0) }
        let found = involving(ids, in: c).sorted {
            (order($0.binding.trigger), CLISpell.phrase($0.binding.trigger)) < (order($1.binding.trigger), CLISpell.phrase($1.binding.trigger))
        }
        func does(_ place: CLIPlace?, _ b: Bindings.Binding) -> String {
            guard let place else { return L10n.of("cli.builtIn", b.effect + ".status", fallback: b.effect) }
            return describe(place.action(in: c), in: c)
        }
        func from(_ place: CLIPlace?) -> String { place.map { source($0, app: app, in: current, layer: facts) } ?? L10n.t("cli.source.builtIn.status") }
        // The layer held with exactly these inputs (`hold l1 then …`) is a grid; one held with more of them
        // (`hold l1+l2 then …`) is one line with the command that opens it.
        var rows: [(phrase: String, does: String, from: String, feel: String, name: String)] = [], layer: [(String, String, String, String, String)] = [], deeper: [[String]: Int] = [:]
        func feel(_ place: CLIPlace?) -> String { CLIFeels.note(place, app: app.id, in: current) }
        // What the window calls it: an Agent that has to translate `pad-lock` itself makes up another name.
        func name(_ place: CLIPlace?) -> String { CLIKeySheet.name(place?.action(in: c), ui: ui) }
        func also(_ name: String, _ does: String) -> String { name.isEmpty || name.lowercased() == does.lowercased() ? "" : " · " + name }
        var layerHead: String?
        for (place, b) in found {
            let t = b.trigger
            if t.gesture == .seq, t.prefix == ids, t.inputs.count == 1 { layer.append((CLISpell.spell(t.inputs[0]), does(place, b), from(place), feel(place), name(place))); continue }
            if t.gesture == .seq, Set(ids).isSubset(of: t.prefix), t.prefix != ids { deeper[t.prefix, default: 0] += 1; continue }
            if t.gesture == .hold, t.seconds == nil, t.inputs == ids, place == nil, b.effect == "l1Layer" { layerHead = does(place, b); continue }
            rows.append((CLISpell.phrase(t), does(place, b), from(place), feel(place), name(place)))
        }
        let sources = Set(rows.map(\.from) + layer.map(\.2))
        let same = sources.count == 1 ? sources.first : nil
        let scope = app.isGlobal ? "Global" : app.name
        let total = rows.count + layer.count + deeper.values.reduce(0, +)
        var title = L10n.t("cli.key.title.status", ["input": word, "app": scope, "count": total])
        if let same, !same.isEmpty, total > 0 { title += " · " + L10n.t("cli.key.allFrom.status", ["from": same]) }
        var lines = [title, ""]
        // One first column for the patterns, the layer and the deeper layers, so their texts start together.
        let deeperRows = deeper.sorted(by: { $0.key.joined() < $1.key.joined() }).map { (prefix, count) -> [String] in
            let spelled = prefix.map(CLISpell.spell).joined(separator: "+")
            return ["hold " + spelled + " then …", L10n.t("cli.key.deeper.status", ["count": count, "command": "dsctl key " + spelled + option])]
        }
        // AC-COVER B3: what L2 / R2 rest at between uses.
        let sides = ["l2", "r2"].filter(ids.contains).map { side -> (head: String, text: String, data: [String: Any]) in
            let rest = CLIFeels.resting(side, app: app.id, in: current)
            var data: [String: Any] = ["side": side, "effect": rest.effect]
            if let from = rest.from { data["from"] = from }
            return (L10n.t("cli.rest.row.label", ["side": side.uppercased()]), rest.effect + (rest.from.map { " · " + $0 } ?? ""), data)
        }
        let heads = rows.map(\.phrase) + (layer.isEmpty ? [] : ["hold " + word + " then …"]) + deeperRows.map { $0[0] } + sides.map(\.head)
        let column = (heads.map(CLIText.width).max() ?? 0) + 2
        func row(_ head: String, _ text: String) -> String { text.isEmpty ? head : CLIText.pad(head, column) + text }
        lines += rows.map { item -> String in
            let from = same == nil && !item.from.isEmpty ? " · " + item.from : ""
            return row(item.phrase, item.does + item.feel + from + also(item.name, item.does))
        }
        if !layer.isEmpty {
            lines.append(row("hold " + word + " then …", layerHead ?? L10n.t("cli.key.layer.status")))
            let cells = layer.map { cell -> [String] in
                let from = same == nil && !cell.2.isEmpty ? " (" + cell.2 + ")" : ""
                return [cell.0, cell.1 + cell.3 + from + also(cell.4, cell.1)]
            }
            var grid: [[String]] = []
            for i in stride(from: 0, to: cells.count, by: 2) { grid.append(cells[i] + (i + 1 < cells.count ? cells[i + 1] : [])) }
            lines += CLIText.columns(grid, indent: "  ")
        }
        lines += deeperRows.map { row($0[0], $0[1]) }
        lines += sides.map { row($0.head, $0.text) }
        if total == 0 { lines.append(L10n.t("cli.key.nothing.status", ["input": word])) }
        let free = freeFor(ids, app: app, current: current)
        lines.append("")
        lines.append(free.isEmpty ? L10n.t("cli.key.noneFree.status") : L10n.t("cli.key.free.status", ["list": free.prefix(8).joined(separator: " · ")]))
        lines.append(L10n.t("cli.key.next.hint", ["command": "dsctl bind <input> <action>" + option]))
        func feelData(_ text: String) -> [String: Any] { text.isEmpty ? [:] : ["feel": String(text.dropFirst(3))] }
        var data: [[String: Any]] = rows.map { (["input": $0.phrase, "does": $0.does, "name": $0.name, "from": $0.from] as [String: Any]).merging(feelData($0.feel)) { $1 } }
        data += layer.map { (["input": "hold " + word + " then " + $0.0, "does": $0.1, "name": $0.4, "from": $0.2] as [String: Any]).merging(feelData($0.3)) { $1 } }
        return CLIReply(lines: lines, data: ["input": word, "app": app.id ?? "global", "bindings": data, "resting": sides.map(\.data),
                                             "deeper": deeper.map { ["prefix": $0.key.map(CLISpell.spell).joined(separator: "+"), "count": $0.value] }, "free": free])
    }

    // MARK: free

    /// Whether a pattern can be bound in `app` as things are: nothing there now, and the validator takes it.
    package static func isFree(_ trigger: Bindings.Trigger, app: CLISpell.App, current: Configuration) -> Bool {
        let place = CLIPlace.of(trigger), c = current.effective(for: app.id)
        if place.action(in: c) != nil { return false }
        // Taken, by any pattern the validator would find in the way (cheap; most candidates stop here).
        if c.bindings.contains(where: { Bindings.overlaps($0.trigger, trigger) }) { return false }
        var draft = CLIDraft(current)
        return (try? draft.change(follow: false) { doc in
            if let id = app.id, doc.value(at: ["apps", id]) == nil { doc.set(["apps", id], [String: Any]()) }
            doc.set(place.path(app: app.id), Configuration.Action.copy.rawValue)
        }) != nil
    }

    /// The usual free patterns around some inputs (press, double, hold, two at once, the L1 layer).
    static func candidates(_ ids: [String]) -> [Bindings.Trigger] {
        guard ids.count == 1, let id = ids.first else {
            return ids.count == 2 && ids.allSatisfy(Bindings.buttons.contains)
                ? Configuration.builtIn.macro.keys.sorted().compactMap { Bindings.Trigger("seq:" + ids.joined(separator: "+") + ">" + $0) } : []
        }
        var out: [Bindings.Trigger] = [.init(.tap, [id]), .init(.double, [id]), .init(.hold, [id])]
        if id == "l1" { out += Configuration.builtIn.macro.keys.sorted { a, b in (CLISpell.buttons.firstIndex(of: a) ?? 99) < (CLISpell.buttons.firstIndex(of: b) ?? 99) }.map { .init(.seq, [$0], after: ["l1"]) } }
        else if Configuration.builtIn.macro.keys.contains(id) { out.append(.init(.seq, [id], after: ["l1"])) }
        for other in ["cross", "circle", "square", "triangle", "l1", "r1"] where other != id && Bindings.buttons.contains(id) {
            if let chord = Bindings.Trigger("chord:" + [id, other].joined(separator: "+")) { out.append(chord) }
        }
        return out.filter { Bindings.Trigger($0.key) != nil || CLIPlace.of($0) != .trigger($0) }
    }
    static func freeFor(_ ids: [String], app: CLISpell.App, current: Configuration) -> [String] {
        candidates(ids).filter { isFree($0, app: app, current: current) }.map(CLISpell.phrase)
    }

    package static func free(app: CLISpell.App, current: Configuration) -> CLIReply {
        let buttons = CLISpell.buttons
        let groups: [(String, [Bindings.Trigger])] = [
            ("press", buttons.map { .init(.tap, [$0]) }),
            ("layer", Configuration.builtIn.macro.keys.sorted { (buttons.firstIndex(of: $0) ?? 99, $0) < (buttons.firstIndex(of: $1) ?? 99, $1) }.map { .init(.seq, [$0], after: ["l1"]) }),
            ("double", buttons.compactMap { Bindings.Trigger("double:" + $0) }),
            ("hold", buttons.compactMap { Bindings.Trigger("hold:" + $0) }),
            ("chord", {
                let pool = ["cross", "circle", "square", "triangle", "l1", "r1", "up", "down", "left", "right"]
                return pool.indices.flatMap { i in pool[(i + 1)...].compactMap { Bindings.Trigger("chord:" + pool[i] + "+" + $0) } }
            }()),
        ]
        var lines = [L10n.t("cli.free.title.status", ["app": app.isGlobal ? "Global" : app.name]), ""]
        var data: [String: [String]] = [:]
        var rows: [[String]] = []
        for (group, triggers) in groups {
            let free = triggers.filter { isFree($0, app: app, current: current) }.map(CLISpell.phrase)
            data[group] = free
            rows.append([L10n.of("cli.free.group", group + ".label", fallback: group), free.isEmpty ? L10n.t("cli.free.none.status") : free.joined(separator: " · ")])
        }
        lines += CLIText.columns(rows)
        lines += ["", L10n.t("cli.free.longer.hint"), L10n.t("cli.key.next.hint", ["command": "dsctl bind <input> <action>" + (app.isGlobal ? "" : " " + app.option)])]
        return CLIReply(lines: lines, data: ["app": app.id ?? "global", "free": data])
    }

    // MARK: bind, unbind

    /// `bind <input> <action> [--app A] [--name N] [--replace]`.
    /// `bind <input> <action> [--feel F [--gain G]]`: the function, then its feel (AC-COVER B3). With `--feel`, the
    /// function already bound there is fine: only the feel changes.
    package static func bind(_ words: [String], app: CLISpell.App, name: String?, replace: Bool, feel: String? = nil, gain: String? = nil,
                             draft: inout CLIDraft) throws {
        guard gain == nil || feel != nil else {
            throw CLIProblem("USAGE", subject: "--gain", [L10n.t("cli.bind.gainNoFeel.error"), CLIHelp.usageLine("bind")])
        }
        guard let split = words.firstIndex(where: CLISpell.actionWords.contains) else {
            throw CLIProblem("USAGE", subject: "bind", [L10n.t("cli.bind.noAction.error"), L10n.t("cli.action.forms.hint"), CLIHelp.usageLine("bind")])
        }
        guard split > 0 else { throw CLIProblem("USAGE", subject: "bind", [L10n.t("cli.bind.noInput.error"), CLIHelp.usageLine("bind")]) }
        let trigger = try CLISpell.gesture(Array(words[..<split]))
        let spec = try CLISpell.actionSpec(Array(words[split...]))
        guard let feel else { return try bind(trigger, spec, app: app, name: name, replace: replace, draft: &draft) }
        var bound = false
        do { try bind(trigger, spec, app: app, name: name, replace: replace, draft: &draft); bound = true }
        catch let problem as CLIProblem where problem.code == "UNCHANGED" {}
        do { try CLIFeels.set(trigger, value: feel, gain: gain, app: app, draft: &draft) }
        catch let problem as CLIProblem where problem.code == "UNCHANGED" && bound {}
    }

    package static func bind(_ trigger: Bindings.Trigger, _ spec: CLISpell.ActionSpec, app: CLISpell.App, name: String?, replace: Bool,
                             draft: inout CLIDraft) throws {
        let current = draft.configuration
        let (action, macro) = try resolve(spec, name: name, in: current)
        let phrase = CLISpell.phrase(trigger), scope = app.isGlobal ? "Global" : app.name
        var place = CLIPlace.of(trigger)
        if action.system {
            guard app.isGlobal else {
                throw CLIProblem("SYSTEM_GESTURE", subject: phrase, [L10n.t("cli.bind.systemGlobal.error"), L10n.t("cli.bind.systemGlobal.hint")])
            }
            place = .gesture(trigger)
        } else {
            try checkSystem(trigger, app: app, current: current)
            try checkFixed(trigger, place: place, app: app)
        }
        if let reserved = Bindings.reserved.first(where: { Bindings.overlaps($0.trigger, trigger) }), case .trigger = place {
            throw CLIProblem("BUILT_IN", subject: phrase, [L10n.t("cli.bind.builtIn.error", ["input": phrase, "what": L10n.of("cli.builtIn", reserved.effect + ".status", fallback: reserved.effect)]),
                                                           L10n.t("cli.bind.freeHint.hint", ["command": "dsctl key " + CLISpell.spell(trigger.inputs[0]) + (app.isGlobal ? "" : " " + app.option)])])
        }
        let effective = current.effective(for: app.id)
        let now = place.action(in: effective)
        // The same keys or text again, unnamed, where a macro already does exactly that (a named one included): already
        // so, not taken (audit 11-30: a repeated `bind r1 keys cmd+shift+]` asked for --replace and exited 1).
        if let (_, value) = macro, name == nil, let now, current.macros[now.rawValue] != nil, sameMacro(now.rawValue, value, in: current) {
            throw CLIProblem("UNCHANGED", subject: phrase, [L10n.t("cli.unchanged.status"), "  " + scope + "  " + phrase + ": " + describe(now, in: effective)])
        }
        if now == action || (now == nil && action == Configuration.Action.none) {
            throw CLIProblem("UNCHANGED", subject: phrase, [L10n.t("cli.unchanged.status"), "  " + scope + "  " + phrase + ": " + describe(now, in: effective)])
        }
        if now != nil, !replace, isOwn(place, app: app, in: current) {
            throw CLIProblem("TAKEN", subject: phrase, [L10n.t("cli.bind.taken.error", ["app": scope, "input": phrase, "does": describe(now, in: effective)]),
                                                        L10n.t("cli.bind.replace.hint")])
        }
        try draft.change { doc in
            if let (id, value) = macro { doc.set(["macros", id], value) }
            if let id = app.id, doc.value(at: ["apps", id]) == nil { doc.set(["apps", id], [String: Any]()) }
            doc.set(place.path(app: app.id), action.rawValue)
        }
        // Only in this app: Global still does something else there.
        if let id = app.id, let global = place.action(in: current), global != action, current.apps[id].map({ place.action(in: current.appStart(id)) == place.action(in: $0) }) ?? true {
            draft.notes.append(L10n.t("cli.bind.onlyHere.status", ["app": app.name, "does": describe(global, in: current)]))
        }
        draft.notes += singlePress(after: trigger, place: place, scope: scope, in: effective)
    }

    /// What a first double or hold on a button does to its single press there (`TriggerStage`): with a double, the
    /// press waits after release for a second one; with a hold, it acts on release and can no longer be held down.
    static func singlePress(after trigger: Bindings.Trigger, place: CLIPlace, scope: String, in effective: Configuration) -> [String] {
        guard case .trigger = place, trigger.prefix.isEmpty, !trigger.group, trigger.inputs.count == 1,
              [.double, .hold].contains(trigger.gesture), Configuration.builtIn.base.keys.contains(trigger.inputs[0]) else { return [] }
        let input = trigger.inputs[0]
        guard let single = CLIPlace.base(input).action(in: effective), single != .none else { return [] }
        let same = effective.triggers.contains { $0.key.gesture == trigger.gesture && $0.key.inputs == [input] && $0.key.prefix.isEmpty && $0.value != .none }
        let shown = trigger.gesture == .hold && effective.input.showAppHolds[input] != nil
        guard !same, !shown else { return [] }
        let values: [String: Any] = ["app": scope, "input": CLISpell.spell(input), "does": describe(single, in: effective)]
        if trigger.gesture == .double {
            let seconds = CLIText.number(effective.parameters.comboDoubleWindow)
            return [L10n.t("cli.bind.doubleWaits.status", values.merging(["seconds": seconds]) { $1 })]
        }
        return [L10n.t("cli.bind.holdRelease.status", values)]
    }

    /// L2, R2 and R3 take a single press only (R3 may be one of a group held together); only L2 may be held first (`hold l2 then …`). The validator's rule
    /// (`triggers.fixedKeys`), said for the pattern the caller wrote.
    static func checkFixed(_ trigger: Bindings.Trigger, place: CLIPlace, app: CLISpell.App) throws {
        guard case .trigger = place, !Set(trigger.inputs).isDisjoint(with: trigger.group ? ["l2", "r2"] : ["l2", "r2", "r3"]) || !Set(trigger.prefix).isDisjoint(with: ["r2", "r3"]) else { return }
        throw CLIProblem("BAD_INPUT", subject: CLISpell.phrase(trigger), [L10n.t("cli.bind.fixed.error", ["input": CLISpell.phrase(trigger)]),
                                                                          L10n.t("cli.bind.freeHint.hint", ["command": "dsctl free" + (app.isGlobal ? "" : " " + app.option)])])
    }

    /// An ordinary binding on a pattern a system gesture uses is refused, with the free ones like it.
    static func checkSystem(_ trigger: Bindings.Trigger, app: CLISpell.App, current: Configuration) throws {
        guard let (gesture, action) = current.input.gestures.first(where: { Bindings.overlaps($0.key, trigger) && $0.value != .none }) else { return }
        let phrase = CLISpell.phrase(trigger)
        let what = describe(action, in: current)
        let alike = candidates(trigger.inputs.count == 1 ? [trigger.inputs[0]] : trigger.inputs).filter { $0.gesture == trigger.gesture && isFree($0, app: app, current: current) }
        var lines = [L10n.t("cli.bind.system.error", ["input": phrase, "what": what])]
        if !alike.isEmpty { lines.append(L10n.t("cli.bind.systemFree.hint", ["list": alike.prefix(4).map(CLISpell.phrase).joined(separator: " · ")])) }
        else { lines.append(L10n.t("cli.bind.freeHint.hint", ["command": "dsctl free" + (app.isGlobal ? "" : " " + app.option)])) }
        lines.append(L10n.t("cli.bind.systemMove.hint", ["command": "dsctl bind <input> action " + (CLISpell.spell(action) ?? "…") + " --app global",
                                                         "gesture": CLISpell.phrase(gesture)]))
        throw CLIProblem("SYSTEM_GESTURE", subject: phrase, lines)
    }

    /// The action an action spec stands for, and the macro to make for it (a named shortcut, text or link; a new
    /// anonymous shortcut).
    /// Whether macro `id` is `value`, compared as the file writes it (the file fills in defaults such as `"mode": "tap"`).
    static func sameMacro(_ id: String, _ value: [String: Any], in c: Configuration) -> Bool {
        var probe = ConfigDocument(c)
        probe.set(["macros", id], value)
        guard let written = (try? Configuration.validated(probe.data)).flatMap({ ConfigDocument($0).value(at: ["macros", id]) }),
              let stored = ConfigDocument(c).value(at: ["macros", id]) else { return false }
        func content(_ v: Any) -> String {
            // A name or label is not what the macro does.
            guard var o = v as? [String: Any] else { return CanonicalJSON.encode(v) }
            o["label"] = nil; o["name"] = nil
            return CanonicalJSON.encode(o)
        }
        return content(stored) == content(written)
    }

    static func resolve(_ spec: CLISpell.ActionSpec, name: String?, in c: Configuration) throws -> (Configuration.Action, (String, [String: Any])?) {
        let name = name?.trimmingCharacters(in: .whitespaces)
        func named(_ value: [String: Any], or plain: Configuration.Action?) throws -> (Configuration.Action, (String, [String: Any])?) {
            guard let name, !name.isEmpty else {
                if let plain { return (plain, nil) }
                // An anonymous shortcut: the same keys share one.
                let codes = value["keyCodes"] as? [Int] ?? []
                if let same = c.macros.first(where: { $0.key.hasPrefix("binding:") && $0.value.macCodes == codes && $0.value.mode == .tap })?.key {
                    return (Configuration.Action(rawValue: same)!, nil)
                }
                var n = 1
                while c.macros["binding:\(n)"] != nil { n += 1 }
                return (.binding(n), ("binding:\(n)", value))
            }
            guard let action = Configuration.Action(rawValue: "user:" + name), case .user = action else {
                throw CLIProblem("BAD_VALUE", subject: name, [L10n.t("cli.name.bad.error", ["name": name]), L10n.t("cli.name.rules.hint")])
            }
            let id = "user:" + name
            if c.macros[id] != nil || c.sequences[id] != nil {
                // The same macro again (a retried command) is that one. Compared as the file writes it: the file fills
                // in what was left to its default (`"mode": "tap"`).
                var probe = ConfigDocument(c)
                probe.set(["macros", id], value)
                let written = (try? Configuration.validated(probe.data)).flatMap { ConfigDocument($0).value(at: ["macros", id]) }
                if let written, ConfigDocument(c).value(at: ["macros", id]).map(CanonicalJSON.encode) == CanonicalJSON.encode(written) { return (action, nil) }
                throw CLIProblem("TAKEN", subject: name, [L10n.t("cli.name.taken.error", ["name": name, "does": macroSummary(id, in: c)]),
                                                          L10n.t("cli.name.taken.hint", ["command": "macro " + CLISpell.quoted(name)])])
            }
            return (action, (id, value))
        }
        switch spec {
        case .builtIn(let action):
            if name != nil { throw CLIProblem("USAGE", subject: "--name", [L10n.t("cli.name.notHere.error")]) }
            return (action, nil)
        case .keys(let codes): return try named(["keyCodes": codes], or: nil)
        case .text(let text): return try named(["steps": [["text": text]]], or: .text(text))
        case .open(let target): return try named(["steps": [["open": target]]], or: .open(target))
        case .macro(let text):
            if name != nil { throw CLIProblem("USAGE", subject: "--name", [L10n.t("cli.name.notHere.error")]) }
            return (.user(try CLISpell.macro(text, in: c)), nil)
        case .wheel(let wheel): return (.system_wheel(wheel), nil)
        }
    }

    /// `unbind <input> [--app A]`: an app's own binding back to Global's; Global's to nothing.
    package static func unbind(_ words: [String], app: CLISpell.App, draft: inout CLIDraft) throws {
        guard !words.isEmpty else { throw CLIProblem.usage("unbind") }
        if let split = words.firstIndex(where: CLISpell.actionWords.contains) {
            throw CLIProblem("USAGE", subject: "unbind", [L10n.t("cli.unbind.action.error", ["word": words[split]]), CLIHelp.usageLine("unbind")])
        }
        let trigger = try CLISpell.gesture(words)
        let current = draft.configuration, phrase = CLISpell.phrase(trigger), scope = app.isGlobal ? "Global" : app.name
        var place = CLIPlace.of(trigger)
        if current.input.gestures[trigger] != nil, case .trigger = place { place = .gesture(trigger) }
        if case .gesture = place, !app.isGlobal {
            try checkSystem(trigger, app: app, current: current)
        }
        let effective = current.effective(for: app.id), now = place.action(in: effective)
        if let id = app.id, !place.isGesture {
            guard isOwn(place, app: app, in: current) else {
                throw CLIProblem("UNCHANGED", subject: phrase, [L10n.t("cli.unchanged.status"),
                                                                "  " + L10n.t("cli.unbind.inherited.status", ["app": scope, "input": phrase, "does": describe(now, in: effective),
                                                                                                             "from": id == Configuration.selfApp ? L10n.t("cli.source.selfDefault.status") : L10n.t("cli.source.global.status")])])
            }
            try draft.change { doc in
                doc.set(place.path(app: id), nil)
            }
            return
        }
        guard now != nil else {
            throw CLIProblem("UNCHANGED", subject: phrase, [L10n.t("cli.unchanged.status"), "  " + scope + "  " + phrase + ": " + describe(nil, in: effective)])
        }
        try draft.change { doc in
            // A combo or gesture Global ships with stays written as off; one the user made goes.
            switch place {
            case .trigger(let t) where Configuration.shippedGlobal.triggers[t] == nil: doc.set(place.path(app: nil), nil)
            case .gesture(let t) where Configuration.Input.defaultGestures[t] == nil: doc.set(place.path(app: nil), nil)
            default: doc.set(place.path(app: nil), Configuration.Action.none.rawValue)
            }
        }
    }
}
