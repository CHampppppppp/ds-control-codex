import DSBase
import Foundation

/// AC-CLI: `describe <ref>` — the object in the words a user of the controller would use: 「✕：鼠标左键单击」,
/// 「两个摇杆都向下推到底 1.0 秒 → 摇杆锁」. Facts only (design 4.2, BuildArena §三.4): what is bound to what, how
/// long, which slots differ from Global; never whether it is a good idea.
package enum Describe {
    /// Labels of actions and slots, as the catalog (the settings page) names them.
    static var actionLabels: [String: String] {
        var labels: [String: String] = Configuration.Input.actionLabels
        for item in Configuration.catalog["actions"] as? [[String: Any]] ?? [] {
            if let id = item["id"] as? String, let label = item["label"] as? String { labels[id] = label }
        }
        labels["none"] = L10n.t("app.config.catalog.none.name")
        return labels
    }
    static var slotLabels: [String: String] {
        var labels: [String: String] = [:]
        for group in ["baseSlots", "macroSlots"] {
            for item in Configuration.catalog[group] as? [[String: Any]] ?? [] {
                if let id = item["id"] as? String, let label = item["label"] as? String, labels[id] == nil { labels[id] = label }
            }
        }
        return labels
    }
    /// An action in words: a shortcut macro (`binding:<n>`) by its keys, an `open:` by the app's name, a `text:` by its text.
    static func action(_ id: Any?, in configuration: Configuration? = nil) -> String {
        guard let id = id as? String else { return String(describing: id ?? "") }
        if id.hasPrefix("user:") { return String(id.dropFirst(5)) }
        if id.hasPrefix("binding:") {
            let plan = configuration.flatMap { ConfigDocument($0).value(at: ["macros", id]) } as? [String: Any]
            if let codes = plan?["keyCodes"] as? [Int] { return line("shortcut", ["keys": KeyNames.names(codes)]) }
            return line("shortcutUnknown", [:])
        }
        if let action = Configuration.Action(rawValue: id) {
            if case .open(let target) = action { return line("openApp", ["app": InstalledApps.app(target)?.name ?? target]) }
            if case .text(let text) = action { return line("typeText", ["text": text]) }
        }
        return actionLabels[id] ?? id
    }
    /// An item after a Chinese word: a space before a Latin letter or digit (「Notes 的 L2」), none before Chinese or a
    /// symbol (「Notes 的双击 □」, 「删掉宏「新标签页」」). The dictionary writes `{item}` with no space before it.
    static func spaced(_ item: String) -> String {
        guard let first = item.unicodeScalars.first, first.isASCII, CharacterSet.alphanumerics.contains(first) else { return item }
        return " " + item
    }
    static func line(_ key: String, _ values: [String: Any]) -> String { L10n.of("app.tool.describe", key + ".status", values) }

    /// The sentences for one object, first the object itself, then what it holds.
    package static func lines(_ ref: ConfigRef, in configuration: Configuration) throws -> [String] {
        let document = ConfigDocument(configuration)
        let path = try ref.path(in: configuration)
        let effective = configuration.effective(for: ref.profileName.flatMap { $0 == ConfigRef.defaultProfile ? nil : $0 })
        let effectiveDocument = ConfigDocument(effective)
        // A slot or combo of an app's Profile says which app: 「Safari 的 L2：按 cmd + [」.
        func inApp(_ item: String) -> String {
            guard let p = ref.profileName, p != ConfigRef.defaultProfile else { return item }
            return line("inProfile", ["profile": InstalledApps.name(p), "item": spaced(item)])
        }
        switch ref {
        case let .slot(_, slot, macro):
            let value = effectiveDocument.value(at: [macro ? "macro" : "base", slot])
            let name = macro ? line("macroSlot", ["slot": slotLabels[slot] ?? slot]) : slotLabels[slot] ?? slot
            return [line("binding", ["input": inApp(name), "action": action(value, in: configuration)])]
        case let .combo(_, trigger):
            return [line("gesture", ["gesture": inApp(DescribeGesture.timed(trigger)), "action": action(effectiveDocument.value(at: ["triggers", trigger]), in: configuration)])]
        case .gesture(let trigger):
            return [line("gesture", ["gesture": DescribeGesture.timed(trigger), "action": action(document.value(at: path), in: configuration)])]
        case .macro(let id):
            return [macro(id, document.value(at: path))]
        case .wheel(let name):
            let cells = (name == Configuration.Wheels.main ? document.value(at: ["wheel"]) : document.value(at: path + ["cells"])) as? [String: Any] ?? [:]
            let title = (document.value(at: path + ["title"]) as? String) ?? name
            return [line("wheel", ["wheel": title, "count": cells.count])] + cellLines(cells, depth: 0)
        case let .wheelItem(_, slot):
            guard let cell = document.value(at: path) as? [String: Any] else { return [line("emptyCell", ["slot": direction(slot)])] }
            return cellLines([slot: cell], depth: 0)
        case .profile(let p):
            return try profile(p, in: configuration)
        case .global, .block, .setting:
            return settingLines(path, document.value(at: path))
        case .asset:
            return []
        }
    }

    static func direction(_ slot: String) -> String { L10n.of("wheel.slot", slot + ".name", fallback: slot) }

    static func macro(_ id: String, _ value: Any?) -> String {
        let plan = value as? [String: Any] ?? [:]
        let name = id.hasPrefix("user:") ? String(id.dropFirst(5)) : id.hasPrefix("binding:") ? line("shortcutMacro", [:]) : action(id)
        if let steps = plan["steps"] as? [Any] { return line("macroSteps", ["macro": name, "count": steps.count]) }
        let keys = KeyNames.names(plan["keyCodes"] as? [Int] ?? [])
        return line("macroKeys", ["macro": name, "keys": keys])
    }

    static func cellLines(_ cells: [String: Any], depth: Int) -> [String] {
        let order = WheelSlot.allCases.map(\.rawValue)
        return cells.keys.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }.flatMap { slot -> [String] in
            let cell = cells[slot] as? [String: Any] ?? [:]
            let indent = String(repeating: "  ", count: depth)
            let name = cell["name"] as? String ?? ""
            if let folder = cell["folder"] as? [String: Any] {
                return [indent + line("folder", ["slot": direction(slot), "name": name, "count": folder.count])] + cellLines(folder, depth: depth + 1)
            }
            return [indent + line("cell", ["slot": direction(slot), "name": name, "action": action(cell["action"], in: nil)])]
        }
    }

    /// A Profile: Global as itself, an app's Profile by what it changes from Global.
    static func profile(_ p: String, in configuration: Configuration) throws -> [String] {
        if p == ConfigRef.defaultProfile {
            // A slot the user changed from what DS Control ships says so.
            let shipped = Configuration.shippedGlobal.base
            let base = configuration.base.keys.sorted().compactMap { slot -> String? in
                guard configuration.base[slot] != Configuration.Action.none else { return nil }
                let text = line("binding", ["input": slotLabels[slot] ?? slot, "action": action(configuration.base[slot]?.rawValue, in: configuration)])
                return shipped[slot] == configuration.base[slot] ? text : line("changed", ["text": text])
            }
            return [line("global", ["count": base.count])] + base
        }
        let app = (ConfigDocument(configuration).value(at: ["apps", p]) as? [String: Any]) ?? [:]
        var out: [String] = []
        for (slot, value) in (app["base"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            out.append(line("binding", ["input": slotLabels[slot] ?? slot, "action": action(value, in: configuration)]))
        }
        for (slot, value) in (app["macro"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            out.append(line("binding", ["input": line("macroSlot", ["slot": slotLabels[slot] ?? slot]), "action": action(value, in: configuration)]))
        }
        for (trigger, value) in (app["triggers"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            out.append(line("gesture", ["gesture": DescribeGesture.timed(trigger), "action": action(value, in: configuration)]))
        }
        let others = app.keys.filter { !["base", "macro", "triggers"].contains($0) }.sorted()
        for key in others { out += settingLines(["apps", p, key], app[key]) }
        return [line("profile", ["profile": InstalledApps.name(p), "count": out.count])] + out
    }

    /// Settings: each leaf with its row's label where the settings page has one.
    static var settingLabels: [String: String] {
        let rows = Configuration.blocks.flatMap(\.settings) + (Configuration.catalog["parameters"] as? [[String: Any]] ?? []).map {
            var row = $0; row["path"] = "parameters." + (($0["path"] as? String) ?? ""); return row
        }
        var labels: [String: String] = [:]
        for row in rows { if let p = row["path"] as? String, let label = row["label"] as? String { labels[p] = label } }
        return labels
    }
    /// A setting's row label (`light.brightness` → 「亮度」), or its path when the page has no row for it.
    static func settingLabel(_ dotted: String) -> String { settingLabels[dotted] ?? dotted }

    static func settingLines(_ path: [String], _ value: Any?) -> [String] {
        let labels = settingLabels
        var out: [String] = []
        func walk(_ value: Any?, _ at: [String]) {
            if let object = value as? [String: Any] {
                for key in object.keys.sorted() { walk(object[key], at + [key]) }
                return
            }
            let dotted = at.joined(separator: ".")
            out.append(line("setting", ["setting": labels[dotted] ?? dotted, "value": text(value)]))
        }
        walk(value, path)
        return out
    }
    static func text(_ value: Any?) -> String {
        switch value {
        case let number as NSNumber where number.isJSONBoolean:
            return L10n.t(number.boolValue ? "app.tool.describe.on.status" : "app.tool.describe.off.status")
        case let string as String: return string
        case nil: return "—"
        default: return CanonicalJSON.encode(value)
        }
    }
}
