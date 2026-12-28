import Foundation

/// AC-TEXT: one macro, and `macro add / rename / remove`. A macro is named in DS Control's UI language (`--name`);
/// commands may name it by its ASCII handle (`dsctl macros` shows both).
package enum CLIMacros {
    /// `macro <macro>`, `macro add`, `macro rename`, `macro remove`.
    static let commands: [CLICommand] = [
        .read("macro", "dsctl macro <macro>") { c in
            guard !c.rest.isEmpty else { throw CLIProblem.usage("macro") }
            return try show(c.text, current: c.current)
        },
        .edit("macro add", "dsctl macro add <action> --name N [--check]", options: ["--name"]) { c, draft in try write(c.args, draft: &draft) },
        .edit("macro rename", "dsctl macro rename <macro> --name N [--check]", options: ["--name"]) { c, draft in try write(c.args, draft: &draft) },
        .edit("macro remove", "dsctl macro remove <macro> [--check]") { c, draft in try write(c.args, draft: &draft) },
    ]

    package static func show(_ text: String, current: Configuration) throws -> CLIReply {
        let name = try CLISpell.macro(text, in: current), id = "user:" + name
        let handle = CLISpell.macroHandles(current)[name] ?? name
        var lines = [handle == name ? name : handle + "  " + name]
        if let plan = current.macros[id] {
            lines.append("  " + (plan.mode == .hold ? "hold keys " : "keys ") + CLIKeys.keys(plan))
        } else {
            lines += (current.sequences[id] ?? []).enumerated().map { "  \($0.offset + 1). " + CLIKeys.step($0.element) }
        }
        let used = CLILists.uses(of: id, in: current)
        lines.append(used.isEmpty ? L10n.t("cli.macro.unused.status") : L10n.t("cli.macro.usedBy.status", ["list": used.joined(separator: " · ")]))
        lines.append(L10n.t("cli.macro.change.hint", ["rename": "dsctl macro rename " + CLISpell.quoted(handle) + " --name <name>",
                                                      "remove": "dsctl macro remove " + CLISpell.quoted(handle)]))
        let steps: [String] = current.macros[id].map { ["keys " + CLIKeys.keys($0)] } ?? (current.sequences[id] ?? []).map(CLIKeys.step)
        return CLIReply(lines: lines, data: ["handle": handle, "name": name, "steps": steps, "usedBy": used])
    }

    package static func write(_ args: CLIArgs, draft: inout CLIDraft) throws {
        let words = Array(args.words.dropFirst())
        switch args.words.first {
        case "add": try add(words, name: args.name, draft: &draft)
        case "rename": try rename(words.joined(separator: " "), to: args.name, draft: &draft)
        default: try remove(words.joined(separator: " "), draft: &draft)
        }
    }

    static func add(_ words: [String], name: String?, draft: inout CLIDraft) throws {
        guard let name, !name.isEmpty else {
            throw CLIProblem("USAGE", subject: "macro add", [L10n.t("cli.macro.needName.error"), L10n.t("cli.help.name.hint"), CLIHelp.usageLine("macro add")])
        }
        guard !words.isEmpty else { throw CLIProblem.usage("macro add") }
        let spec = try CLISpell.actionSpec(words)
        switch spec {
        case .keys, .text, .open: break
        default: throw CLIProblem("USAGE", subject: "macro add", [L10n.t("cli.macro.kind.error"), CLIHelp.usageLine("macro add")])
        }
        let (action, macro) = try CLIKeys.resolve(spec, name: name, in: draft.configuration)
        guard let (id, value) = macro else {
            throw CLIProblem("UNCHANGED", subject: name, [L10n.t("cli.unchanged.status"), "  " + name + ": " + CLIKeys.describe(action, in: draft.configuration)])
        }
        try draft.change { $0.set(["macros", id], value) }
        draft.notes.append(L10n.t("cli.macro.bindIt.hint", ["command": "dsctl bind <input> macro " + CLISpell.quoted(CLISpell.macroHandles(draft.configuration)[name] ?? name)]))
    }

    static func rename(_ text: String, to new: String?, draft: inout CLIDraft) throws {
        guard !text.isEmpty else { throw CLIProblem.usage("macro rename") }
        let current = draft.configuration, old = try CLISpell.macro(text, in: current)
        guard let new = new?.trimmingCharacters(in: .whitespaces), !new.isEmpty else {
            throw CLIProblem("USAGE", subject: "macro rename", [L10n.t("cli.macro.needName.error"), CLIHelp.usageLine("macro rename")])
        }
        guard new != old else { throw CLIProblem("UNCHANGED", subject: old, [L10n.t("cli.unchanged.status")]) }
        guard case .user? = Configuration.Action(rawValue: "user:" + new) else {
            throw CLIProblem("BAD_VALUE", subject: new, [L10n.t("cli.name.bad.error", ["name": new]), L10n.t("cli.name.rules.hint")])
        }
        if current.macros["user:" + new] != nil || current.sequences["user:" + new] != nil {
            throw CLIProblem("TAKEN", subject: new, [L10n.t("cli.name.taken.error", ["name": new, "does": CLIKeys.macroSummary("user:" + new, in: current)])])
        }
        let from = Configuration.Action.user(old).rawValue, to = Configuration.Action.user(new).rawValue
        try draft.change { doc in
            let value = doc.value(at: ["macros", "user:" + old])
            doc.set(["macros", "user:" + old], nil)
            doc.set(["macros", "user:" + new], value)
            doc.root = replacing(doc.root, from, with: to) as? [String: Any] ?? doc.root
        }
    }

    /// Every string equal to `old` in a document tree, replaced (a macro's bindings, wherever they are).
    static func replacing(_ node: Any, _ old: String, with new: String?) -> Any? {
        switch node {
        case let text as String: return text == old ? new : text
        case let object as [String: Any]:
            var out: [String: Any] = [:]
            for (key, value) in object { if let kept = replacing(value, old, with: new) { out[key] = kept } }
            return out
        case let list as [Any]: return list.compactMap { replacing($0, old, with: new) }
        default: return node
        }
    }

    /// Removes a macro, like the settings page: Global's buttons bound to it become off, an app's go back to Global,
    /// combos bound to it go, and a wheel droplet that runs it goes.
    static func remove(_ text: String, draft: inout CLIDraft) throws {
        guard !text.isEmpty else { throw CLIProblem.usage("macro remove") }
        let current = draft.configuration, name = try CLISpell.macro(text, in: current)
        let raw = Configuration.Action.user(name).rawValue
        try draft.change { doc in
            doc.set(["macros", "user:" + name], nil)
            func scan(_ prefix: [String], global: Bool) {
                for section in ["base", "macro", "triggers"] {
                    for (slot, value) in doc.value(at: prefix + [section]) as? [String: Any] ?? [:] where value as? String == raw {
                        doc.set(prefix + [section, slot], global && section != "triggers" ? Configuration.Action.none.rawValue : nil)
                    }
                }
                if doc.value(at: prefix + ["returnGuard"]) as? String == raw { doc.set(prefix + ["returnGuard"], nil) }
            }
            scan([], global: true)
            for id in (doc.value(at: ["apps"]) as? [String: Any] ?? [:]).keys { scan(["apps", id], global: false) }
            // Global's droplets (the main wheel's in `wheel`, the others' in `wheels`) and every app's own (AC-COVER B7).
            let apps = (doc.value(at: ["apps"]) as? [String: Any] ?? [:]).keys.map { ["apps", $0, "wheels"] }
            for path in [["wheel"], ["wheels"]] + apps {
                if let tree = doc.value(at: path) { doc.set(path, droppingCells(tree, raw)) }
            }
        }
    }

    /// A wheel tree without the droplets (`{"action": raw, …}`) that run `raw`.
    static func droppingCells(_ node: Any, _ raw: String) -> Any {
        switch node {
        case let object as [String: Any]:
            var out: [String: Any] = [:]
            for (key, value) in object {
                if let cell = value as? [String: Any], cell["action"] as? String == raw { continue }
                out[key] = droppingCells(value, raw)
            }
            return out
        case let list as [Any]: return list.map { droppingCells($0, raw) }
        default: return node
        }
    }
}
