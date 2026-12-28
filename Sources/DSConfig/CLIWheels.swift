import Foundation

/// AC-COVER B7: what only the App does with a droplet's picture. `dsctl` hands the App a copy of the file in its inbox
/// (`ToolInbox`); the App never opens a path an Agent names.
package protocol CLIWheelImages {
    /// The inbox copy checked as the wheel page checks a picture (PNG or SVG, at most `Assets.imageBytes`) and copied to
    /// `assets/wheel/<stem>.<ext>` (another name when that is taken); its path. The copy is removed.
    func importWheelImage(_ inbox: String, stem: String) throws -> String
    /// Removes a picture this call brought in, when the write that would use it did not happen.
    func removeWheelImage(_ path: String)
}

/// AC-COVER B7 (coverage.md §四): the 技能轮. Each wheel (`main`, and up to seven more) has 4, 6 or 8 places and 1–3
/// levels; a place holds a droplet: an icon (a symbol or a picture), a name and what it does, or a folder of more.
/// The main wheel's Global droplets are the top-level `wheel` of the file (where every file before CFG-WHEEL kept
/// them); every other wheel's are in `wheels.<name>.cells`, with its settings. An app may put its own droplet in a place
/// (`--app`), which replaces Global's there; a folder is replaced whole.
///
/// One spelling for each place (`up`, `up-right` …), a place in a folder as `up-right/down`, and `next` for the first
/// empty one. One spelling for each setting (`places 8`, `pick-at 50%`), the same `dsctl wheel` prints.
package enum CLIWheels {
    static let commands: [CLICommand] = [
        .read("wheels", "dsctl wheels", most: 0) { c in list(c.current) },
        .read("wheel", "dsctl wheel [<wheel>] [--app A]", options: ["--app"], most: 1) { c in try show(c) },
        .edit("wheel put", "dsctl wheel put <wheel> <place>|next <action>|folder [--name N] [--symbol S] [--app A] [--replace] [--check]",
              options: ["--app", "--name", "--symbol", "--replace"]) { c, draft in try put(c, &draft) },
        .edit("wheel clear", "dsctl wheel clear <wheel> <place>|all [--app A] [--check]", options: ["--app"], most: 2) { c, draft in try clear(c, &draft) },
        .edit("wheel move", "dsctl wheel move <wheel> <place> <place>|next [--app A] [--check]", options: ["--app"], most: 3) { c, draft in
            try move(c, &draft)
        },
        .act("wheel icon", "dsctl wheel icon <wheel> <place> <file> [--app A]", options: ["--app"], most: 3, handsFile: true) { c, done in
            try icon(c, done: done)
        },
        .read("wheel symbols", "dsctl wheel symbols [<word>]", most: 1) { c in symbols(c.rest.first) },
        .edit("wheel set", "dsctl wheel set <wheel> <part> <value> [<part> <value>…] [--check]") { c, draft in try set(c.rest, &draft) },
        .edit("wheel add", "dsctl wheel add <name> [--title T] [--check]", options: ["--title"], most: 1) { c, draft in try add(c, &draft) },
        .edit("wheel remove", "dsctl wheel remove <wheel> [--check]", most: 1) { c, draft in try remove(c.rest, &draft) },
    ]

    typealias Spec = Configuration.Wheels.Spec
    typealias Cells = [WheelSlot: WheelCell]
    static let main = Configuration.Wheels.main
    /// Words after `wheel` that are commands, so no wheel may be called them (`dsctl wheel set` is the command).
    static let commandWords: Set<String> = ["put", "clear", "move", "icon", "symbols", "set", "add", "remove"]

    // MARK: Wheels

    /// The main wheel first, then by name.
    static func names(_ c: Configuration) -> [String] {
        [main] + c.wheels.specs.keys.filter { $0 != main }.sorted()
    }
    /// What the page calls a wheel: its title, else 主轮 or its name.
    static func title(_ name: String, in c: Configuration) -> String {
        c.wheels.specs[name]?.title ?? (name == main ? L10n.using(L10n.appLanguage) { L10n.t("wheel.main.name") } : name)
    }
    /// `main (主轮)`, `tools (工具)`; `tools` when its title is its name.
    static func named(_ name: String, in c: Configuration) -> String {
        let shown = title(name, in: c)
        return shown == name ? name : name + " (" + shown + ")"
    }
    /// A wheel by its name or its title.
    static func wheel(_ word: String?, in c: Configuration, command: String) throws -> String {
        guard let word, !word.isEmpty else { throw CLIProblem.usage(command) }
        let all = names(c)
        if all.contains(word) { return word }
        if let hit = all.first(where: { title($0, in: c) == word }) { return hit }
        var lines = [L10n.t("cli.wheel.none.error", ["wheel": word])]
        if let near = CLISpell.nearest(word, in: all) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.wheel.list.hint", ["list": all.joined(separator: " · ")]))
        throw CLIProblem("NO_WHEEL", subject: word, lines)
    }

    /// The buttons, combos and system gestures bound to open a wheel by its name (Global's, then each app's own).
    static func bindings(_ name: String, in c: Configuration) -> [(app: String?, phrase: String)] {
        // L2 + R2 left at `system_wheel:main` opens the wheel marked `open triggers` (`wheelOpening`).
        CLIKeys.uses(.system_wheel(name), in: c).filter { !($0.trigger == Configuration.Input.wheelDefault && name == main) }.map { ($0.app, $0.phrase) }
    }
    /// What opens a wheel: L2 + R2 when it is the wheel marked `open triggers`, and every binding.
    static func opens(_ name: String, in c: Configuration) -> [String] {
        var out: [String] = []
        if c.input.wheelBuiltIn == main, c.wheels.opener == name { out.append(CLISpell.phrase(Configuration.Input.wheelDefault)) }
        out += bindings(name, in: c).map { ($0.app.map { CLISpell.appName($0) + " " } ?? "") + $0.phrase }
        return out
    }
    static func opensText(_ list: [String]) -> String {
        list.isEmpty ? L10n.t("cli.wheel.opensNothing.status") : L10n.t("cli.wheel.opensWith.status", ["list": list.joined(separator: ", ")])
    }
    /// How to open a wheel nothing opens.
    static func openHint(_ name: String) -> String {
        L10n.t("cli.wheel.openIt.hint", ["bind": "dsctl bind hold <input> wheel " + name, "set": "dsctl wheel set " + name + " open triggers",
                                          "input": CLISpell.phrase(Configuration.Input.wheelDefault)])
    }

    // MARK: Places

    static let placeWords: [(slot: WheelSlot, word: String)] = [
        (.up, "up"), (.upRight, "up-right"), (.right, "right"), (.downRight, "down-right"),
        (.down, "down"), (.downLeft, "down-left"), (.left, "left"), (.upLeft, "up-left"),
    ]
    package static func word(_ slot: WheelSlot) -> String { placeWords.first { $0.slot == slot }!.word }
    /// `up-right`, `upRight`, or what the page calls it (右上).
    static func slot(_ text: String) -> WheelSlot? {
        let t = text.lowercased()
        if let hit = placeWords.first(where: { $0.word == t }) { return hit.slot }
        if let hit = WheelSlot.allCases.first(where: { $0.rawValue.lowercased() == t }) { return hit }
        return L10n.using(L10n.appLanguage) { WheelSlot.allCases.first { L10n.of("wheel.slot", $0.rawValue + ".name", fallback: $0.rawValue) == text } }
    }
    /// `up-right/down`.
    package static func spelled(_ path: [WheelSlot]) -> String { path.map(word).joined(separator: "/") }
    static func placesText(_ spec: Spec) -> String { spec.places.map(word).joined(separator: " ") }

    // MARK: Droplets

    static func cell(_ path: [WheelSlot], in cells: Cells) -> WheelCell? {
        var level = cells
        for (i, slot) in path.enumerated() {
            guard let cell = level[slot] else { return nil }
            if i == path.count - 1 { return cell }
            guard case .folder(let inner) = cell.content else { return nil }
            level = inner
        }
        return nil
    }
    static func level(_ folders: [WheelSlot], in cells: Cells) -> Cells {
        var level = cells
        for slot in folders { if case .folder(let inner)? = level[slot]?.content { level = inner } else { return [:] } }
        return level
    }
    /// `cells` with the droplet at `path` replaced (nil: taken out).
    static func putting(_ new: WheelCell?, at path: [WheelSlot], in cells: Cells) -> Cells {
        guard let first = path.first else { return cells }
        var out = cells
        if path.count == 1 { out[first] = new; return out }
        guard var parent = out[first], case .folder(let inner) = parent.content else { return out }
        parent.content = .folder(putting(new, at: Array(path.dropFirst()), in: inner))
        out[first] = parent
        return out
    }
    static func isFolder(_ cell: WheelCell?) -> Bool { if case .folder? = cell?.content { return true }; return false }
    /// Every droplet, a folder's included.
    static func count(_ cells: Cells) -> Int {
        cells.values.reduce(0) { n, cell in if case .folder(let inner) = cell.content { return n + 1 + count(inner) }; return n + 1 }
    }
    /// The levels a droplet takes: 1, or a folder's 1 and what is in it (an empty folder still needs a level for it).
    static func levels(_ cell: WheelCell) -> Int {
        guard case .folder(let inner) = cell.content else { return 1 }
        return 1 + max(1, inner.values.map(levels).max() ?? 1)
    }
    static func deepest(_ cells: Cells) -> Int { cells.values.map(levels).max() ?? 1 }

    /// The droplets in order, a folder's after it: (place, droplet).
    static func flat(_ cells: Cells, _ at: [WheelSlot] = []) -> [(path: [WheelSlot], cell: WheelCell)] {
        WheelSlot.allCases.flatMap { slot -> [(path: [WheelSlot], cell: WheelCell)] in
            guard let cell = cells[slot] else { return [] }
            let path = at + [slot]
            if case .folder(let inner) = cell.content { return [(path, cell)] + flat(inner, path) }
            return [(path, cell)]
        }
    }

    /// `‹clipboard›` for a symbol, `[copy.png]` for a picture.
    static func icon(_ cell: WheelCell) -> String { cell.image.map { "[" + ($0 as NSString).lastPathComponent + "]" } ?? "‹" + (cell.symbol ?? WheelSymbols.fallback) + "›" }
    /// `📋 复制 · copy (cmd+c)`, `🧰 工具 · folder of 2`.
    static func droplet(_ cell: WheelCell, in c: Configuration, counted: Bool = true) -> String {
        switch cell.content {
        case .action(let action): return icon(cell) + " " + cell.name + " · " + CLIKeys.describe(action, in: c)
        case .folder(let inner):
            let what = !counted ? "cli.wheel.folderOnly.status" : inner.isEmpty ? "cli.wheel.folderEmpty.status" : "cli.wheel.folder.status"
            return icon(cell) + " " + cell.name + " · " + L10n.t(what, ["count": inner.count])
        }
    }
    static func json(_ path: [WheelSlot], _ cell: WheelCell, in c: Configuration) -> [String: Any] {
        var out: [String: Any] = ["place": spelled(path), "name": cell.name]
        if let image = cell.image { out["image"] = image } else { out["symbol"] = cell.symbol ?? WheelSymbols.fallback }
        switch cell.content {
        case .action(let action): out["action"] = action.rawValue; out["does"] = CLIKeys.describe(action, in: c)
        case .folder: out["folder"] = true
        }
        return out
    }

    // MARK: Global and an app's own

    /// What a wheel shows: Global's droplets, or in an app Global's with the app's own in their places.
    static func shown(_ name: String, app: String?, _ c: Configuration) -> Cells { c.effective(for: app).wheels.cells(name) }
    /// The places where an app shows its own droplet (a folder counts whole).
    static func own(_ name: String, app: String, _ c: Configuration) -> Set<WheelSlot> {
        let global = c.wheels.cells(name), mine = shown(name, app: app, c)
        return Set(mine.keys.filter { global[$0] != mine[$0] })
    }
    static func appsWithOwn(_ name: String, _ c: Configuration) -> [String] {
        c.apps.keys.filter { !own(name, app: $0, c).isEmpty }.sorted()
    }
    /// Writes what a wheel shows. Global: the main wheel's droplets in `wheel`, another's in `wheels.<name>.cells`. An
    /// app: the places that differ from Global's (an emptied place goes back to Global's).
    static func write(_ cells: Cells, wheel name: String, app: String?, global: Cells, _ doc: inout ConfigDocument) {
        if let app {
            let mine = cells.filter { global[$0.key] != $0.value }
            doc.set(["apps", app, "wheels", name, "cells"], mine.isEmpty ? nil : Configuration.object(mine))
            prune(["apps", app, "wheels", name], &doc)
            prune(["apps", app, "wheels"], &doc)
        } else if name == main {
            doc.set(["wheel"], cells.isEmpty ? nil : Configuration.object(cells))
        } else {
            doc.set(["wheels", name, "cells"], cells.isEmpty ? nil : Configuration.object(cells))
        }
    }
    static func prune(_ path: [String], _ doc: inout ConfigDocument) {
        if (doc.value(at: path) as? [String: Any])?.isEmpty == true { doc.set(path, nil) }
    }

    // MARK: Where a command points

    /// A place a command names in what the wheel shows: `up`, `up-right/down` (in the folder at up-right), `next` (the
    /// first empty place there). `existing`: a droplet must be there.
    static func place(_ text: String, wheel name: String, spec: Spec, cells: Cells, existing: Bool, c: Configuration) throws -> [WheelSlot] {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var out: [WheelSlot] = []
        for (i, part) in parts.enumerated() {
            let last = i == parts.count - 1
            if last, !existing, part.lowercased() == "next" {
                let here = level(out, in: cells)
                guard let free = spec.places.first(where: { here[$0] == nil }) else { throw full(name, spec, at: out, cells, c) }
                out.append(free)
                break
            }
            guard let slot = slot(part) else {
                throw CLIProblem("NO_PLACE", subject: part, [L10n.t("cli.wheel.noPlace.error", ["place": part]),
                                                             L10n.t("cli.wheel.places.hint", ["count": spec.slots, "list": placesText(spec)])])
            }
            guard spec.places.contains(slot) else {
                var lines = [L10n.t("cli.wheel.notInWheel.error", ["count": spec.slots, "place": word(slot), "list": placesText(spec)])]
                lines.append(L10n.t("cli.wheel.everyPlace.hint", ["command": "dsctl wheel set " + name + " places 8"]))
                throw CLIProblem("NO_PLACE", subject: part, lines)
            }
            out.append(slot)
            if !last {
                guard let found = cell(out, in: cells) else {
                    throw CLIProblem("NO_DROPLET", subject: spelled(out), [L10n.t("cli.wheel.nothingAt.error", ["wheel": name, "place": spelled(out)]),
                                                                           L10n.t("cli.wheel.see.hint", ["command": "dsctl wheel " + name])])
                }
                guard isFolder(found) else {
                    throw CLIProblem("NOT_FOLDER", subject: spelled(out), [L10n.t("cli.wheel.notFolder.error", ["place": spelled(out), "droplet": droplet(found, in: c)])])
                }
            }
        }
        if existing, cell(out, in: cells) == nil {
            throw CLIProblem("NO_DROPLET", subject: spelled(out), [L10n.t("cli.wheel.nothingAt.error", ["wheel": name, "place": spelled(out)]),
                                                                   L10n.t("cli.wheel.see.hint", ["command": "dsctl wheel " + name])])
        }
        return out
    }

    /// No empty place left: two ways on, 8 places or a folder.
    static func full(_ name: String, _ spec: Spec, at folders: [WheelSlot], _ cells: Cells, _ c: Configuration) -> CLIProblem {
        let here = folders.isEmpty ? named(name, in: c) : named(name, in: c) + " " + spelled(folders)
        var lines = [L10n.t("cli.wheel.full.error", ["wheel": here, "count": spec.slots])]
        if spec.slots < 8 { lines.append(L10n.t("cli.wheel.morePlaces.hint", ["count": 8 - spec.slots, "command": "dsctl wheel set " + name + " places 8"])) }
        let level = level(folders, in: cells)
        if folders.count + 1 < spec.depth {
            // A folder here with room, or a droplet made into one (it moves in).
            if let room = spec.places.first(where: { slot in
                if case .folder(let inner)? = level[slot]?.content { return spec.places.contains { inner[$0] == nil } }
                return false
            }) {
                lines.append(L10n.t("cli.wheel.intoFolder.hint", ["folder": level[room]!.name, "command": "dsctl wheel put " + name + " " + spelled(folders + [room]) + "/next …"]))
            } else if let first = spec.places.first(where: { level[$0] != nil && !isFolder(level[$0]) }) {
                lines.append(L10n.t("cli.wheel.makeFolder.hint", ["droplet": level[first]!.name,
                                                                  "command": "dsctl wheel put " + name + " " + spelled(folders + [first]) + " folder --name <name>"]))
            }
        } else if spec.depth < Configuration.Wheels.depths.upperBound {
            lines.append(L10n.t("cli.wheel.moreLevels.hint", ["command": "dsctl wheel set " + name + " levels " + String(folders.count + 2)]))
        }
        return CLIProblem("FULL", subject: name, lines)
    }

    // MARK: Reading

    static func list(_ c: Configuration) -> CLIReply {
        let all = names(c)
        var lines = [L10n.t("cli.wheel.overview.title", ["count": all.count, "most": Configuration.Wheels.maxWheels])]
        var rows: [[String]] = [], data: [[String: Any]] = []
        for name in all {
            let spec = c.wheels.specs[name]!, cells = c.wheels.cells(name), list = opens(name, in: c), apps = appsWithOwn(name, c)
            rows.append([name, title(name, in: c), opensText(list), shape(spec, droplets: count(cells)),
                         apps.isEmpty ? "" : L10n.t("cli.wheel.appsOwn.status", ["list": apps.map(CLISpell.appName).joined(separator: ", ")])])
            data.append(["name": name, "title": title(name, in: c), "open": spec.open.rawValue, "opensWith": list, "places": spec.slots,
                         "levels": spec.depth, "droplets": count(cells), "apps": apps])
        }
        lines += CLIText.columns(rows, indent: "  ").map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
        lines.append("")
        lines.append(L10n.t("cli.wheel.one.hint", ["command": "dsctl wheel <wheel>"]))
        lines.append(L10n.t("cli.wheel.bindAny.hint", ["command": "dsctl bind hold <input> loadout <wheel>"]))
        if all.count < Configuration.Wheels.maxWheels { lines.append(L10n.t("cli.wheel.addOne.hint", ["command": "dsctl wheel add <name> --title <title>"])) }
        return CLIReply(lines: lines, data: ["wheels": data, "most": Configuration.Wheels.maxWheels])
    }
    /// `places 6 · levels 2 · droplets 5`, in the words `wheel set` takes.
    static func shape(_ spec: Spec, droplets: Int) -> String {
        L10n.t("cli.wheel.shape.status", ["places": spec.slots, "levels": spec.depth, "droplets": droplets])
    }

    static func show(_ c: CLICall) throws -> CLIReply {
        let conf = c.current, app = try c.app()
        let name = try c.rest.first.map { try wheel($0, in: conf, command: "wheel") } ?? main
        let spec = conf.wheels.specs[name]!, cells = shown(name, app: app.id, conf), effective = conf.effective(for: app.id)
        let mine = app.id.map { own(name, app: $0, conf) } ?? []
        let list = opens(name, in: conf)
        var lines = [L10n.t("cli.wheel.head.status", ["wheel": named(name, in: conf), "opens": opensText(list)])]
        if !app.isGlobal { lines.append(L10n.t("cli.wheel.inApp.status", ["app": app.name])) }
        lines.append(L10n.t("cli.wheel.placesTitle.status", ["shape": shape(spec, droplets: count(cells))]))
        var rows: [[String]] = [], droplets: [[String: Any]] = []
        func walk(_ here: Cells, _ at: [WheelSlot], _ indent: String) {
            for slot in spec.places {
                let path = at + [slot]
                guard let found = here[slot] else {
                    if at.isEmpty { rows.append([indent + spelled(path), L10n.t("cli.wheel.empty.status")]) }
                    continue
                }
                let global = !app.isGlobal && !mine.contains(path[0])
                rows.append([indent + spelled(path), droplet(found, in: effective) + (global ? " (" + L10n.t("cli.source.global.status") + ")" : "")])
                var item = json(path, found, in: effective)
                if !app.isGlobal { item["own"] = !global }
                droplets.append(item)
                if case .folder(let inner) = found.content { walk(inner, path, indent + "  ") }
            }
        }
        walk(cells, [], "")
        lines += CLIText.columns(rows, indent: "  ")
        if cells.isEmpty { lines.append(L10n.t("cli.wheel.emptyWheel.status")) }
        lines.append("")
        var settings: [String: String] = [:]
        for (title, group) in [("cli.wheel.how.title", howParts), ("cli.wheel.timing.title", timingParts), ("cli.wheel.look.title", lookParts)] {
            let shown = group.filter { $0 != "click-timeout" || spec.confirm == .click }
            lines.append(L10n.t(title) + " " + shown.map { $0 + " " + value($0, spec) }.joined(separator: " · "))
            for part in group { settings[part] = value(part, spec) }
        }
        settings["title"] = value("title", spec)
        if app.isGlobal {
            let apps = appsWithOwn(name, conf)
            if !apps.isEmpty {
                lines.append(L10n.t("cli.wheel.appsHere.status", ["list": apps.map { CLISpell.appName($0) + " (" + String(own(name, app: $0, conf).count) + ")" }.joined(separator: ", "),
                                                                   "command": "dsctl wheel " + name + " --app <app>"]))
            }
        } else {
            lines.append(L10n.t("cli.wheel.appOwn.hint"))
        }
        if list.isEmpty { lines.append(openHint(name)) }
        lines.append(L10n.t("cli.wheel.put.hint", ["command": "dsctl wheel put " + name + " next action <action> --name <name> --symbol <name>"]))
        lines.append(L10n.t("cli.wheel.set.hint", ["command": "dsctl wheel set " + name + " <part> <value>"]))
        return CLIReply(lines: lines, data: ["wheel": name, "title": title(name, in: conf), "opensWith": list, "app": app.id as Any? ?? NSNull(),
                                             "places": spec.places.map(word), "levels": spec.depth, "droplets": droplets, "settings": settings])
    }

    // MARK: Settings of a wheel

    static let howParts = ["open", "confirm", "confirm-key", "sticks", "places", "levels"]
    static let timingParts = ["pick-at", "rest-under", "folder-after", "back-after", "click-timeout"]
    static let lookParts = ["colour", "opacity", "size", "border", "labels", "position"]
    /// What `wheel set` changes, in the order `wheel` shows them.
    static let parts = ["title"] + howParts + timingParts + lookParts
    static let aliases = ["color": "colour", "confirmkey": "confirm-key", "slots": "places", "depth": "levels", "pickat": "pick-at",
                          "noneunder": "rest-under", "folderafter": "folder-after", "backafter": "back-after", "clicktimeout": "click-timeout"]

    /// Where a part is in `wheels.<name>`.
    static func file(_ part: String) -> [String] {
        switch part {
        case "confirm-key": ["confirmKey"]
        case "places": ["slots"]
        case "levels": ["depth"]
        case "pick-at": ["timing", "pickAt"]
        case "rest-under": ["timing", "noneUnder"]
        case "folder-after": ["timing", "folderAfter"]
        case "back-after": ["timing", "backAfter"]
        case "click-timeout": ["timing", "clickTimeout"]
        case "colour": ["look", "color"]
        case "opacity", "size", "border", "labels", "position": ["look", part]
        default: [part]
        }
    }
    /// A part as `wheel set` takes it.
    static func value(_ part: String, _ s: Spec) -> String {
        switch part {
        case "title": s.title ?? "default"
        case "open": s.open.rawValue
        case "confirm": s.confirm.rawValue
        case "confirm-key": s.confirmKey.rawValue
        case "sticks": s.sticks.rawValue
        case "places": String(s.slots)
        case "levels": String(s.depth)
        case "pick-at": CLILight.percent(s.timing.pickAt)
        case "rest-under": CLILight.percent(s.timing.noneUnder)
        case "folder-after": CLILight.seconds(s.timing.folderAfter)
        case "back-after": CLILight.seconds(s.timing.backAfter)
        case "click-timeout": CLILight.seconds(s.timing.clickTimeout)
        case "colour": s.look.color.map { hex in CLILight.colours.first { $0.hex == hex }?.name ?? hex } ?? "default"
        case "opacity": CLILight.percent(s.look.opacity)
        case "size": CLILight.percent(s.look.size)
        case "border": CLIText.number(s.look.border)
        case "labels": s.look.labels.rawValue
        default: s.look.position.rawValue
        }
    }
    static func part(_ word: String) throws -> String {
        let t = word.lowercased()
        if parts.contains(t) { return t }
        if let alias = aliases[t.replacingOccurrences(of: "-", with: "")] { return alias }
        var lines = [L10n.t("cli.wheel.noPart.error", ["part": word])]
        if let near = CLISpell.nearest(t, in: parts) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.wheel.parts.hint", ["list": parts.joined(separator: " ")]))
        throw CLIProblem("NO_PART", subject: word, lines)
    }
    static func choice<T: RawRepresentable & CaseIterable>(_ text: String, _ part: String, _ type: T.Type) throws -> String where T.RawValue == String {
        let t = text.lowercased() == "centre" ? "center" : text.lowercased()
        guard let v = T(rawValue: t) else { throw CLILight.bad(part, text, takes: T.allCases.map(\.rawValue).joined(separator: " | ")) }
        return v.rawValue
    }
    /// The value a part is written with; nil for `default` (the key goes, so the wheel has DS Control's own).
    static func parse(_ part: String, _ text: String) throws -> Any? {
        if text.lowercased() == "default" { return nil }
        let bounds = Configuration.Wheels.bounds
        switch part {
        case "title":
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...20).contains(t.count) else { throw CLILight.bad(part, text, takes: L10n.t("cli.wheel.titleTakes.status")) }
            return t
        case "open": return try choice(text, part, Configuration.Wheels.Open.self)
        case "confirm": return try choice(text, part, Configuration.Wheels.Confirm.self)
        case "confirm-key": return try choice(text, part, Configuration.Wheels.ConfirmKey.self)
        case "sticks": return try choice(text, part, Configuration.Wheels.Sticks.self)
        case "places":
            guard let n = Int(text), WheelSlot.counts.contains(n) else { throw CLILight.bad(part, text, takes: "4 | 6 | 8") }
            return n
        case "levels":
            guard let n = Int(text), Configuration.Wheels.depths.contains(n) else { throw CLILight.bad(part, text, takes: "1 | 2 | 3") }
            return n
        case "pick-at", "rest-under", "opacity", "size":
            return try CLILight.share(text, part, bounds[file(part).joined(separator: ".")]!)
        case "folder-after", "back-after", "click-timeout": return try CLILight.time(text, part, bounds[file(part).joined(separator: ".")]!)
        case "border": return try CLILight.number(text, part, bounds["look.border"]!)
        case "colour": return LightNames.hex(try CLILight.colour(text, inherit: false)!).lowercased()
        case "labels": return try choice(text, part, Configuration.Wheels.Labels.self)
        default: return try choice(text, part, Configuration.Wheels.Position.self)
        }
    }
    /// What a wheel's spec would be with these parts written (nil: its own default).
    static func applied(_ spec: Spec, name: String, _ values: [(part: String, value: Any?)]) -> Spec {
        let start = Configuration.builtIn.wheels.specs[name] ?? Spec()
        var s = spec
        for (part, value) in values {
            switch part {
            case "title": s.title = value as? String
            case "open": s.open = (value as? String).flatMap(Configuration.Wheels.Open.init) ?? start.open
            case "confirm": s.confirm = (value as? String).flatMap(Configuration.Wheels.Confirm.init) ?? start.confirm
            case "confirm-key": s.confirmKey = (value as? String).flatMap(Configuration.Wheels.ConfirmKey.init) ?? start.confirmKey
            case "sticks": s.sticks = (value as? String).flatMap(Configuration.Wheels.Sticks.init) ?? start.sticks
            case "places": s.slots = value as? Int ?? start.slots
            case "levels": s.depth = value as? Int ?? start.depth
            case "pick-at": s.timing.pickAt = value as? Double ?? start.timing.pickAt
            case "rest-under": s.timing.noneUnder = value as? Double ?? start.timing.noneUnder
            case "folder-after": s.timing.folderAfter = value as? Double ?? start.timing.folderAfter
            case "back-after": s.timing.backAfter = value as? Double ?? start.timing.backAfter
            case "click-timeout": s.timing.clickTimeout = value as? Double ?? start.timing.clickTimeout
            case "colour": s.look.color = value as? String
            case "opacity": s.look.opacity = value as? Double ?? start.look.opacity
            case "size": s.look.size = value as? Double ?? start.look.size
            case "border": s.look.border = value as? Double ?? start.look.border
            case "labels": s.look.labels = (value as? String).flatMap(Configuration.Wheels.Labels.init) ?? start.look.labels
            default: s.look.position = (value as? String).flatMap(Configuration.Wheels.Position.init) ?? start.look.position
            }
        }
        return s
    }

    /// `wheel set main places 4`: refused while droplets (Global's or an app's) are where a smaller wheel has no place,
    /// or deeper than its levels, with how to make room.
    static func shrinkProblem(_ name: String, to spec: Spec, in c: Configuration) -> CLIProblem? {
        var scopes: [(app: String?, cells: Cells)] = [(nil, c.wheels.cells(name))]
        for id in appsWithOwn(name, c) {
            let global = c.wheels.cells(name)
            scopes.append((id, shown(name, app: id, c).filter { global[$0.key] != $0.value }))
        }
        var lost: [String] = [], deep: [String] = [], fix: String?
        for (app, cells) in scopes {
            let scope = CLIChanges.scope(app), option = app.map { " --app " + CLISpell.quoted(CLISpell.appName($0)) } ?? ""
            let shownCells = shown(name, app: app, c)
            for slot in WheelSlot.allCases where cells[slot] != nil && !spec.places.contains(slot) {
                lost.append("  " + scope + "  " + word(slot) + "  " + droplet(cells[slot]!, in: c.effective(for: app)))
                if fix == nil {
                    if let free = spec.places.first(where: { shownCells[$0] == nil }) {
                        fix = L10n.t("cli.wheel.moveFirst.hint", ["command": "dsctl wheel move " + name + " " + word(slot) + " " + word(free) + option])
                    } else {
                        fix = L10n.t("cli.wheel.clearFirst.hint", ["command": "dsctl wheel clear " + name + " " + word(slot) + option])
                    }
                }
            }
            for (path, cell) in flat(cells) where path.count + levels(cell) - 1 > spec.depth && isFolder(cell) && path.count == max(1, spec.depth) {
                deep.append("  " + scope + "  " + spelled(path) + "  " + droplet(cell, in: c.effective(for: app)))
                if fix == nil { fix = L10n.t("cli.wheel.clearFirst.hint", ["command": "dsctl wheel clear " + name + " " + spelled(path) + option]) }
            }
        }
        guard !lost.isEmpty || !deep.isEmpty else { return nil }
        var lines: [String] = []
        if !lost.isEmpty {
            let gone = WheelSlot.allCases.filter { !spec.places.contains($0) }.map(word).joined(separator: ", ")
            lines.append(L10n.t("cli.wheel.lostPlaces.error", ["count": spec.slots, "list": gone]))
            lines += lost
        }
        if !deep.isEmpty {
            lines.append(L10n.t(spec.depth == 1 ? "cli.wheel.noFolders.error" : "cli.wheel.tooDeep.error", ["levels": spec.depth]))
            lines += deep
        }
        if let fix { lines.append(fix) }
        return CLIProblem("NO_ROOM", subject: name, lines)
    }

    static func set(_ words: [String], _ draft: inout CLIDraft) throws {
        guard words.count >= 3, words.count % 2 == 1 else { throw CLIProblem.usage("wheel set") }
        let current = draft.configuration
        let name = try wheel(words[0], in: current, command: "wheel set")
        let spec = current.wheels.specs[name]!
        var values: [(part: String, value: Any?)] = []
        for i in stride(from: 1, to: words.count, by: 2) {
            let part = try part(words[i])
            guard !values.contains(where: { $0.part == part }) else { throw CLIProblem("USAGE", subject: part, [L10n.t("cli.wheel.twice.error", ["part": part])]) }
            values.append((part, try parse(part, words[i + 1])))
        }
        let after = applied(spec, name: name, values)
        guard after.timing.noneUnder < after.timing.pickAt else {
            throw CLIProblem("BAD_VALUE", subject: "rest-under", [L10n.t("cli.wheel.restUnder.error", ["rest": CLILight.percent(after.timing.noneUnder),
                                                                                                        "pick": CLILight.percent(after.timing.pickAt)])])
        }
        if let problem = shrinkProblem(name, to: after, in: current) { throw problem }
        // L2 + R2 opens one wheel: given to this one, the others open only by a button.
        let handed = after.open == .triggers ? names(current).filter { $0 != name && current.wheels.specs[$0]!.open == .triggers } : []
        try draft.change { doc in
            for (part, value) in values { doc.set(["wheels", name] + file(part), value) }
            for other in handed { doc.set(["wheels", other, "open"], other == main ? Configuration.Wheels.Open.gesture.rawValue : nil) }
        }
        let next = draft.configuration
        for other in handed { draft.notes.append(L10n.t("cli.wheel.handed.status", ["wheel": other, "input": CLISpell.phrase(Configuration.Input.wheelDefault)])) }
        if after.open == .triggers, next.input.wheelBuiltIn != main {
            draft.notes.append(L10n.t("cli.wheel.chordElsewhere.status", ["input": CLISpell.phrase(Configuration.Input.wheelDefault),
                                                                           "command": "dsctl key " + CLISpell.phrase(Configuration.Input.wheelDefault)]))
        }
        if opens(name, in: next).isEmpty { draft.notes.append(L10n.t("cli.wheel.nothingOpens.status", ["wheel": name])); draft.notes.append(openHint(name)) }
        if values.contains(where: { $0.part == "click-timeout" }), after.confirm == .release {
            draft.notes.append(L10n.t("cli.wheel.clickOnly.status", ["command": "dsctl wheel set " + name + " confirm click"]))
        }
        if values.contains(where: { $0.part == "confirm-key" }), after.confirmKey == .circle { draft.notes.append(L10n.t("cli.wheel.crossCancels.status")) }
        if values.contains(where: { $0.part == "places" || $0.part == "levels" }) {
            draft.notes.append(L10n.t("cli.wheel.see.hint", ["command": "dsctl wheel " + name]))
        }
    }

    // MARK: Wheels themselves

    static func add(_ c: CLICall, _ draft: inout CLIDraft) throws {
        guard let name = c.rest.first else { throw CLIProblem.usage("wheel add") }
        let current = draft.configuration
        guard Configuration.validWheelName(name) else {
            throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.wheel.badName.error", ["name": name]), L10n.t("cli.wheel.nameRules.hint")])
        }
        guard !commandWords.contains(name) else { throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.wheel.reserved.error", ["name": name])]) }
        guard current.wheels.specs[name] == nil else {
            throw CLIProblem("TAKEN", subject: name, [L10n.t("cli.wheel.taken.error", ["wheel": name]), L10n.t("cli.wheel.see.hint", ["command": "dsctl wheel " + name])])
        }
        guard current.wheels.specs.count < Configuration.Wheels.maxWheels else {
            throw CLIProblem("FULL", subject: name, [L10n.t("cli.wheel.most.error", ["most": Configuration.Wheels.maxWheels]),
                                                     L10n.t("cli.wheel.removeOne.hint", ["command": "dsctl wheel remove <wheel>"])])
        }
        var fields: [String: Any] = [:]
        if let given = c.args.values["--title"], let title = try parse("title", given) as? String, title != name { fields["title"] = title }
        try draft.change { $0.set(["wheels", name], fields) }
        draft.notes.append(L10n.t("cli.wheel.nothingOpens.status", ["wheel": name]))
        draft.notes.append(openHint(name))
        draft.notes.append(L10n.t("cli.wheel.put.hint", ["command": "dsctl wheel put " + name + " next action <action> --name <name> --symbol <name>"]))
    }

    static func remove(_ words: [String], _ draft: inout CLIDraft) throws {
        let current = draft.configuration
        let name = try wheel(words.first, in: current, command: "wheel remove")
        guard name != main else {
            throw CLIProblem("MAIN", subject: name, [L10n.t("cli.wheel.mainStays.error"), L10n.t("cli.wheel.mainStays.hint", ["command": "dsctl wheel clear main all"])])
        }
        let uses = bindings(name, in: current)
        guard uses.isEmpty else {
            let list = uses.map { (CLIChanges.scope($0.app)) + " " + $0.phrase }.joined(separator: ", ")
            let first = uses[0], option = first.app.map { " --app " + CLISpell.quoted(CLISpell.appName($0)) } ?? ""
            throw CLIProblem("IN_USE", subject: name, [L10n.t("cli.wheel.inUse.error", ["wheel": name, "list": list]),
                                                       L10n.t("cli.wheel.unbindFirst.hint", ["command": "dsctl unbind " + first.phrase + option])])
        }
        let wasOpener = current.wheelOpening == name
        try draft.change { doc in
            doc.set(["wheels", name], nil)
            for id in (doc.value(at: ["apps"]) as? [String: Any] ?? [:]).keys where doc.value(at: ["apps", id, "wheels", name]) != nil {
                doc.set(["apps", id, "wheels", name], nil)
                prune(["apps", id, "wheels"], &doc)
            }
        }
        if wasOpener {
            draft.notes.append(L10n.t("cli.wheel.noOpener.status", ["input": CLISpell.phrase(Configuration.Input.wheelDefault),
                                                                     "command": "dsctl wheel set main open triggers"]))
        }
    }

    // MARK: Droplets

    /// What a droplet does, from the words of `bind`: a built-in action, a macro, text, an app or link to open, or keys
    /// (saved as a macro of the droplet's name: a droplet runs an action or a macro, never bare keys).
    static func action(_ words: [String], name: String?, in c: Configuration) throws -> (Configuration.Action, (String, [String: Any])?, String?) {
        let spec = try CLISpell.actionSpec(words)
        switch spec {
        case .wheel: throw CLIProblem("BAD_VALUE", subject: "wheel", [L10n.t("cli.wheel.noWheel.error")])
        case .builtIn(let action):
            if action == .none {
                throw CLIProblem("BAD_VALUE", subject: "off", [L10n.t("cli.wheel.noOff.error"), L10n.t("cli.wheel.clearIt.hint", ["command": "dsctl wheel clear <wheel> <place>"])])
            }
            if action == .dictation { throw CLIProblem("BAD_VALUE", subject: "dictation-hold", [L10n.t("cli.wheel.noHold.error"), L10n.t("cli.wheel.toggle.hint")]) }
            if action.system { throw CLIProblem("BAD_VALUE", subject: CLISpell.spell(action), [L10n.t("cli.wheel.noSystem.error", ["action": CLISpell.spell(action) ?? action.rawValue])]) }
        case .keys:
            guard name != nil else { throw CLIProblem("USAGE", subject: "--name", [L10n.t("cli.wheel.keysName.error"), CLIHelp.usageLine("wheel put")]) }
        default: break
        }
        let named: String?
        if case .keys = spec { named = name } else { named = nil }
        let (action, macro) = try CLIKeys.resolve(spec, name: named, in: c)
        if c.macros[action.rawValue]?.mode == .hold {
            throw CLIProblem("HOLDS", subject: action.rawValue, [L10n.t("cli.wheel.holdMacro.error", ["macro": String(action.rawValue.dropFirst(5))]),
                                                                 L10n.t("cli.wheel.tapMacro.hint", ["command": "dsctl macro add keys <keys> --name <name>"])])
        }
        // The name it gets when none is given: what DS Control's window calls the action, the macro, the app, the text.
        var fallback: String?
        switch spec {
        case .builtIn(let a):
            fallback = L10n.using(L10n.appLanguage) { L10n.of("app.config.catalog", a.rawValue + ".name", fallback: CLISpell.spell(a) ?? a.rawValue) }
        case .macro: if case .user(let n) = action { fallback = n }
        case .open(let target): fallback = CLIKeys.openName(target)
        case .text(let text): fallback = text.replacingOccurrences(of: "\n", with: " ")
        default: break
        }
        fallback = fallback.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.map { $0.count > 40 ? String($0.prefix(39)).trimmingCharacters(in: .whitespaces) + "…" : $0 }
        return (action, macro, fallback?.isEmpty == false ? fallback : nil)
    }

    static func label(_ text: String) throws -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(t.count) else { throw CLIProblem("BAD_NAME", subject: text, [L10n.t("cli.wheel.dropletName.error", ["name": text])]) }
        return t
    }
    /// TB-04: a symbol's name, as `dsctl wheel symbols` lists it.
    static func symbol(_ text: String) throws -> String {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard WheelSymbols.names.contains(t) else {
            var lines = [L10n.t("cli.wheel.symbol.error", ["value": text])]
            let near = WheelSymbols.near(t)
            if !near.isEmpty { lines.append(L10n.t("cli.wheel.symbolNear.hint", ["list": near.joined(separator: " · ")])) }
            lines.append(L10n.t("cli.wheel.symbols.hint", ["command": "dsctl wheel symbols <word>"]))
            lines.append(L10n.t("cli.wheel.picture.hint", ["command": "dsctl wheel icon <wheel> <place> <file>"]))
            throw CLIProblem("BAD_VALUE", subject: text, lines)
        }
        return t
    }

    /// `dsctl wheel symbols [<word>]`: the symbols a droplet can wear, by group; with a word, the names that contain it.
    static func symbols(_ word: String?) -> CLIReply {
        var lines: [String] = [], data: [[String: Any]] = []
        L10n.using(L10n.appLanguage) {
            for (key, names) in WheelSymbols.groups {
                let hits = word.map { w in names.filter { $0.contains(w.lowercased()) } } ?? names
                guard !hits.isEmpty else { continue }
                let title = L10n.of("wheel.symbol.group", key + ".name", fallback: key)
                lines.append(title + "  " + hits.joined(separator: " "))
                data.append(["group": key, "title": title, "names": hits])
            }
        }
        if lines.isEmpty { lines.append(L10n.t("cli.wheel.noSymbol.status", ["word": word ?? ""])) }
        lines.append(L10n.t("cli.wheel.symbolUse.hint", ["command": "dsctl wheel put <wheel> <place> --replace --symbol <name>"]))
        return CLIReply(lines: lines, data: ["symbols": data])
    }

    /// What a droplet command works on: the wheel, the app, what the wheel shows there and Global's.
    struct Target {
        var name: String, spec: Spec, app: CLISpell.App, cells: Cells, global: Cells
        init(_ c: CLICall, _ current: Configuration, command: String) throws {
            app = try c.app()
            name = try wheel(c.rest.first, in: current, command: command)
            spec = current.wheels.specs[name]!
            cells = shown(name, app: app.id, current)
            global = current.wheels.cells(name)
        }
        /// An app's own copy of a Global folder, made by changing something in it.
        func copied(_ path: [WheelSlot], in c: Configuration) -> String? {
            guard let id = app.id, path.count > 1, !own(name, app: id, c).contains(path[0]), let folder = global[path[0]] else { return nil }
            return L10n.t("cli.wheel.folderCopy.status", ["app": app.name, "folder": folder.name])
        }
    }

    static func put(_ c: CLICall, _ draft: inout CLIDraft) throws {
        guard c.rest.count >= 2 else { throw CLIProblem.usage("wheel put") }
        let current = draft.configuration, t = try Target(c, current, command: "wheel put")
        let path = try place(c.rest[1], wheel: t.name, spec: t.spec, cells: t.cells, existing: false, c: current)
        let old = cell(path, in: t.cells), what = Array(c.rest.dropFirst(2))
        let folder = what.count == 1 && what[0].lowercased() == "folder"
        // A folder put on a droplet takes it in, so nothing is lost; anything else on a taken place needs --replace.
        if let old, !c.args.replace, !(folder && !isFolder(old)) {
            let option = t.app.isGlobal ? "" : " " + t.app.option
            throw CLIProblem("TAKEN", subject: spelled(path), [L10n.t("cli.wheel.takenPlace.error", ["wheel": t.name, "place": spelled(path), "droplet": droplet(old, in: current.effective(for: t.app.id))]),
                                                               L10n.t("cli.wheel.replace.hint", ["command": "--replace", "next": "dsctl wheel put " + t.name + " next …" + option])])
        }
        let given = try c.args.name.map(label)
        var notes: [String] = []
        let content: WheelCell.Content, macro: (String, [String: Any])?, name: String
        if what.isEmpty {
            guard let old else { throw CLIProblem("USAGE", subject: "wheel put", [L10n.t("cli.wheel.whatItDoes.error"), CLIHelp.usageLine("wheel put")]) }
            content = old.content; macro = nil; name = given ?? old.name
        } else if folder {
            guard path.count < t.spec.depth else {
                var lines = [L10n.t("cli.wheel.noFolderHere.error", ["levels": t.spec.depth])]
                if t.spec.depth < Configuration.Wheels.depths.upperBound {
                    lines.append(L10n.t("cli.wheel.moreLevelsFor.hint", ["command": "dsctl wheel set " + t.name + " levels " + String(path.count + 1)]))
                }
                throw CLIProblem("NO_FOLDER", subject: spelled(path), lines)
            }
            if let old, isFolder(old) { content = old.content; macro = nil; name = given ?? old.name }
            else {
                guard let given else { throw CLIProblem("USAGE", subject: "--name", [L10n.t("cli.wheel.folderName.error"), CLIHelp.usageLine("wheel put")]) }
                name = given; macro = nil
                if let old {
                    content = .folder([t.spec.places[0]: old])
                    notes.append(L10n.t("cli.wheel.movedIn.status", ["droplet": old.name, "place": spelled(path + [t.spec.places[0]])]))
                } else { content = .folder([:]) }
            }
        } else {
            let (action, made, fallback) = try action(what, name: given, in: current)
            guard let chosen = given ?? fallback else { throw CLIProblem("USAGE", subject: "--name", [L10n.t("cli.wheel.needName.error"), CLIHelp.usageLine("wheel put")]) }
            content = .action(action); macro = made; name = chosen
        }
        var symbol: String?, image: String?
        if let text = c.args.values["--symbol"] { symbol = try self.symbol(text) }
        else if let old, what.isEmpty || isFolder(old) == folder { symbol = old.symbol; image = old.image }
        else {
            symbol = folder ? WheelSymbols.folder : WheelSymbols.fallback
            let option = t.app.isGlobal ? "" : " " + t.app.option
            notes.append(L10n.t("cli.wheel.defaultIcon.status", ["symbol": symbol!, "command": "dsctl wheel put " + t.name + " " + spelled(path) + " --replace --symbol <name>" + option,
                                                                  "file": "dsctl wheel icon " + t.name + " " + spelled(path) + " <file>" + option]))
        }
        let next = putting(WheelCell(symbol: symbol, name: name, content: content, image: image), at: path, in: t.cells)
        try draft.change { doc in
            if let macro { doc.set(["macros", macro.0], macro.1) }
            write(next, wheel: t.name, app: t.app.id, global: t.global, &doc)
        }
        if let copy = t.copied(path, in: current) { notes.append(copy) }
        if opens(t.name, in: draft.configuration).isEmpty { notes.append(openHint(t.name)) }
        draft.notes += notes
    }

    static func clear(_ c: CLICall, _ draft: inout CLIDraft) throws {
        guard c.rest.count == 2 else { throw CLIProblem.usage("wheel clear") }
        let current = draft.configuration, t = try Target(c, current, command: "wheel clear")
        if c.rest[1].lowercased() == "all" {
            if let id = t.app.id {
                guard !own(t.name, app: id, current).isEmpty else { draft.notes.append(L10n.t("cli.wheel.noOwn.status", ["app": t.app.name, "wheel": t.name])); return }
                try draft.change { write(t.global, wheel: t.name, app: id, global: t.global, &$0) }
            } else {
                try draft.change { write([:], wheel: t.name, app: nil, global: t.global, &$0) }
                let apps = appsWithOwn(t.name, current)
                if !apps.isEmpty { draft.notes.append(L10n.t("cli.wheel.appsKeep.status", ["list": apps.map(CLISpell.appName).joined(separator: ", ")])) }
            }
            return
        }
        let path = try place(c.rest[1], wheel: t.name, spec: t.spec, cells: t.cells, existing: true, c: current)
        if let id = t.app.id, path.count == 1, !own(t.name, app: id, current).contains(path[0]) {
            draft.notes.append(L10n.t("cli.wheel.globalHere.status", ["app": t.app.name, "place": spelled(path)]))
            draft.notes.append(L10n.t("cli.wheel.clearGlobal.hint", ["command": "dsctl wheel clear " + t.name + " " + spelled(path)]))
            return
        }
        let next = putting(nil, at: path, in: t.cells)
        try draft.change { write(next, wheel: t.name, app: t.app.id, global: t.global, &$0) }
        if let copy = t.copied(path, in: current) { draft.notes.append(copy) }
    }

    static func move(_ c: CLICall, _ draft: inout CLIDraft) throws {
        guard c.rest.count == 3 else { throw CLIProblem.usage("wheel move") }
        let current = draft.configuration, t = try Target(c, current, command: "wheel move")
        let from = try place(c.rest[1], wheel: t.name, spec: t.spec, cells: t.cells, existing: true, c: current)
        let to = try place(c.rest[2], wheel: t.name, spec: t.spec, cells: t.cells, existing: false, c: current)
        guard from != to else { draft.notes.append(L10n.t("cli.wheel.alreadyThere.status", ["place": spelled(to)])); return }
        guard !to.starts(with: from) else { throw CLIProblem("BAD_PLACE", subject: spelled(to), [L10n.t("cli.wheel.intoItself.error", ["place": spelled(from)])]) }
        let moving = cell(from, in: t.cells)!, there = cell(to, in: t.cells)
        if there != nil, from.starts(with: to) { throw CLIProblem("BAD_PLACE", subject: spelled(to), [L10n.t("cli.wheel.intoItself.error", ["place": spelled(to)])]) }
        for (cell, at) in [(moving, to)] + (there.map { [($0, from)] } ?? []) where at.count + levels(cell) - 1 > t.spec.depth {
            var lines = [L10n.t("cli.wheel.tooDeepHere.error", ["droplet": cell.name, "place": spelled(at), "levels": t.spec.depth])]
            if at.count + levels(cell) - 1 <= Configuration.Wheels.depths.upperBound {
                lines.append(L10n.t("cli.wheel.moreLevelsFor.hint", ["command": "dsctl wheel set " + t.name + " levels " + String(at.count + levels(cell) - 1)]))
            }
            throw CLIProblem("NO_FOLDER", subject: spelled(at), lines)
        }
        var next = putting(nil, at: from, in: t.cells)
        next = putting(moving, at: to, in: next)
        if let there { next = putting(there, at: from, in: next) }
        try draft.change { write(next, wheel: t.name, app: t.app.id, global: t.global, &$0) }
        if let there { draft.notes.append(L10n.t("cli.wheel.swapped.status", ["droplet": there.name, "place": spelled(from)])) }
        if let copy = t.copied(from, in: current) ?? t.copied(to, in: current) { draft.notes.append(copy) }
    }

    /// `wheel icon main up ~/Pictures/copy.png`: the picture brought into `assets/wheel/` by the App, then the droplet
    /// shows it (one change of the configuration). If the change is not made, the picture goes again.
    static func icon(_ c: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard c.rest.count == 3 else { throw CLIProblem.usage("wheel icon") }
        let current = c.current, t = try Target(c, current, command: "wheel icon")
        let path = try place(c.rest[1], wheel: t.name, spec: t.spec, cells: t.cells, existing: true, c: current)
        let file = c.rest[2]
        guard Assets.Kind.image.extensions.contains((file as NSString).pathExtension.lowercased()) else {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t("cli.wheel.notPicture.error", ["file": file]), L10n.t("cli.wheel.pictureKinds.hint", ["size": Assets.imageBytes / 1024])])
        }
        let service = try c.service(CLIWheelImages.self, for: L10n.t("cli.wheel.icon.label"))
        guard let inbox = c.request.inbox else {
            throw CLIProblem("NO_FILE", subject: file, [L10n.t("cli.voice.notHanded.error", ["file": file]), L10n.t("cli.voice.notHanded.hint")])
        }
        let image: String
        do { image = try service.importWheelImage(inbox, stem: URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent) }
        catch let failure as ToolInbox.Failure {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t(failure.key, ["file": file, "size": ToolInbox.maxBytes / 1_000_000])])
        } catch let failure as Assets.Failure {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t("cli.wheel.pictureRefused.error", ["file": file, "why": failure.description]),
                                                         L10n.t("cli.wheel.pictureKinds.hint", ["size": Assets.imageBytes / 1024])])
        } catch {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t("cli.wheel.pictureRefused.error", ["file": file, "why": error.localizedDescription])])
        }
        do {
            var draft = CLIDraft(current)
            var updated = cell(path, in: t.cells)!
            updated.image = image; updated.symbol = nil
            let next = putting(updated, at: path, in: t.cells)
            try draft.change { write(next, wheel: t.name, app: t.app.id, global: t.global, &$0) }
            if let copy = t.copied(path, in: current) { draft.notes.append(copy) }
            try c.engine.finish(draft, check: false) { reply in
                if !reply.ok { service.removeWheelImage(image) }
                var out = reply
                out.data["image"] = image
                done(out)
            }
        } catch {
            service.removeWheelImage(image)
            throw error
        }
    }

    // MARK: What a write says

    /// `wheel tools added`, `wheel main places: 6 → 8`, `Global  wheel main up: (empty) → 📋 复制 · copy (cmd+c)`,
    /// `Google Chrome  wheel main up: 📋 复制 · copy (cmd+c) (Global) → 🔗 PR · open https://…`.
    package static let describer = CLIChanges.Describer(claims: { path in
        path.first == "wheel" || path.first == "wheels"
    }, lines: { changes, a, b in
        var out: [String] = []
        let all = (names(a) + names(b).filter { a.wheels.specs[$0] == nil })
        if changes.contains(where: { $0.app == nil }) {
            for name in all {
                guard let y = b.wheels.specs[name] else {
                    let n = count(a.wheels.cells(name))
                    out.append(n == 0 ? L10n.t("cli.wheel.removedLine.status", ["wheel": named(name, in: a)])
                                      : L10n.t("cli.wheel.removedWithLine.status", ["wheel": named(name, in: a), "count": n]))
                    continue
                }
                guard let x = a.wheels.specs[name] else {
                    out.append(L10n.t("cli.wheel.addedLine.status", ["wheel": named(name, in: b)]))
                    out += dropletLines(CLIChanges.scope(nil), name, [:], y.cells, a, b, own: nil)
                    continue
                }
                for part in parts where value(part, x) != value(part, y) {
                    out.append(L10n.t("cli.wheel.partLine.status", ["wheel": name, "part": part, "before": value(part, x), "after": value(part, y)]))
                }
                out += dropletLines(CLIChanges.scope(nil), name, x.cells, y.cells, a, b, own: nil)
            }
        }
        for id in Set(changes.compactMap(\.app)).sorted() {
            for name in all where a.wheels.specs[name] != nil && b.wheels.specs[name] != nil {
                out += dropletLines(CLIChanges.scope(id), name, shown(name, app: id, a), shown(name, app: id, b), a.effective(for: id), b.effective(for: id),
                                    own: (own(name, app: id, a), own(name, app: id, b)))
            }
        }
        return out
    })

    /// One line per droplet that changed, a folder's after it; one that came or went with its folder is said with it.
    static func dropletLines(_ scope: String, _ name: String, _ x: Cells, _ y: Cells, _ a: Configuration, _ b: Configuration,
                             own: (Set<WheelSlot>, Set<WheelSlot>)?) -> [String] {
        let p = Dictionary(uniqueKeysWithValues: flat(x).map { ($0.path, $0.cell) }), q = Dictionary(uniqueKeysWithValues: flat(y).map { ($0.path, $0.cell) })
        let order = flat(x).map(\.path) + flat(y).map(\.path).filter { p[$0] == nil }
        var out: [String] = []
        for path in order.sorted(by: { lhs, rhs in
            for (l, r) in zip(lhs, rhs) where l != r { return WheelSlot.allCases.firstIndex(of: l)! < WheelSlot.allCases.firstIndex(of: r)! }
            return lhs.count < rhs.count
        }) {
            if path.count > 1 {
                let parent = Array(path.dropLast())
                guard isFolder(p[parent]), isFolder(q[parent]) else { continue }
            }
            func said(_ cell: WheelCell?, _ c: Configuration, _ mine: Set<WheelSlot>?) -> String {
                guard let cell else { return L10n.t("cli.wheel.empty.status") }
                let counted = isFolder(cell) && !(isFolder(p[path]) && isFolder(q[path]))
                // Whose a droplet is, said once at the top-level place (a folder is the app's or Global's whole).
                let global = path.count == 1 && (mine.map { !$0.contains(path[0]) } ?? false)
                return droplet(cell, in: c, counted: counted) + (global ? " (" + L10n.t("cli.source.global.status") + ")" : "")
            }
            let before = said(p[path], a, own?.0), after = said(q[path], b, own?.1)
            guard before != after else { continue }
            out.append(L10n.t("cli.wheel.dropletLine.status", ["scope": scope, "wheel": name, "place": spelled(path), "before": before, "after": after]))
        }
        return out
    }
}

extension Configuration {
    /// The wheel L2 + R2 opens: the built-in gesture's binding (`input.gestures`) says whether it opens one; left at its
    /// default `system_wheel:main` it opens the wheel marked `open: triggers`, bound to another wheel by name it opens
    /// that one, unbound it opens none.
    package var wheelOpening: String? {
        input.wheelBuiltIn.flatMap { $0 == Wheels.main ? wheels.opener : $0 }
    }
}
