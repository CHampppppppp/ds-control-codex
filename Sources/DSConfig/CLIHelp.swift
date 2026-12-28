import Foundation

/// AC-TEXT: `dsctl help [command]`. The command lines themselves are usage, not prose, and stay here; what each one
/// does is in the dictionary (`cli.help.<name>.hint`).
package enum CLIHelp {
    package struct Command {
        package let name: String
        package let usage: String
        package let writes: Bool
        package let kind: CLICommand.Kind
        /// What it does, from the dictionary (`cli.help.<name>.hint`).
        package var hint: String { L10n.of("cli.help", (name.isEmpty ? "status" : name.replacingOccurrences(of: " ", with: "-")) + ".hint") }
    }

    /// Every listed command of the engine's table (`CLICommands`), in its order.
    package static var commands: [Command] {
        CLICommands.all.filter(\.listed).map { Command(name: $0.name, usage: $0.usage, writes: $0.writes, kind: $0.kind) }
    }

    /// Commands of the old surface, and what took their place (the call log shows Agents still reaching for them).
    static let replaced: [String: String] = [
        "status": "dsctl", "list": "dsctl keys · dsctl macros · dsctl apps", "describe": "dsctl key <input>", "catalog": "dsctl actions",
        "log": "dsctl history", "revert": "dsctl undo <version>", "diff": "dsctl history <version>", "show-version": "dsctl history <version>",
        "plan": "--check", "commit": "dsctl apply <file>", "edit": "dsctl bind · dsctl set", "add": "dsctl bind · dsctl macro add",
        "remove": "dsctl unbind · dsctl macro remove", "move": "dsctl unbind, then dsctl bind", "rename": "dsctl macro rename",
        "get": "dsctl settings <setting>", "show": "dsctl key <input> · dsctl macro <macro>", "reset": "dsctl undo <version>",
    ]

    /// M4: an Agent asked to file an issue looks for these; issues go through the memo's repositories.
    static let issueWords: Set<String> = ["issue", "issues", "report", "feedback", "bug"]

    package static func command(_ name: String) -> Command? { commands.first { $0.name == name } }

    /// `Usage: dsctl bind <input> <action> …`.
    package static func usageLine(_ name: String) -> String {
        let usage = command(name)?.usage ?? commands.filter { $0.name.hasPrefix(name + " ") }.map(\.usage).joined(separator: " · ")
        return L10n.t("cli.help.usage.label") + ": " + (usage.isEmpty ? "dsctl help" : usage)
    }

    package static func noCommand(_ word: String) -> CLIProblem {
        var lines = [L10n.t("cli.command.none.error", ["command": word])]
        if let now = replaced[word] { lines.append(L10n.t("cli.command.replaced.hint", ["command": word, "now": now])) }
        else if issueWords.contains(word) { lines.append(L10n.t("cli.command.issue.hint")) }
        else if let near = CLISpell.nearest(word, in: commands.map { $0.name.split(separator: " ").first.map(String.init) ?? "" }.filter { !$0.isEmpty }) {
            lines.append(L10n.t("cli.nearest.hint", ["name": near]))
        }
        lines.append(L10n.t("cli.help.more.hint"))
        return CLIProblem("NO_COMMAND", subject: word, lines)
    }

    package static func help(_ name: String?, ui: String = L10n.shared.language) -> CLIReply {
        guard let name, !name.isEmpty else {
            var lines = [L10n.t("cli.help.title.status"), L10n.t("cli.help.freeDive.hint"), L10n.t("cli.help.names.hint"), ""]
            let sections: [(String, CLICommand.Kind)] = [
                (L10n.t("cli.help.read.title"), .read),
                (L10n.t("cli.help.interact.title"), .act),
                (L10n.t("cli.help.write.title"), .write),
            ]
            for (title, kind) in sections {
                let group = commands.filter { $0.kind == kind }
                guard !group.isEmpty else { continue }
                lines.append(title)
                lines += CLIText.columns(group.map { [$0.usage, $0.hint] }, indent: "  ")
                lines.append("")
            }
            lines.append(L10n.t("cli.help.forms.hint"))
            lines.append(L10n.t("cli.help.one.hint"))
            lines.append(L10n.t("cli.help.doc.more.hint"))
            return CLIReply(lines: lines, data: ["commands": commands.map {
                ["usage": $0.usage, "does": $0.hint, "writes": $0.writes, "kind": $0.kind.rawValue]
            }])
        }
        var family = commands.filter { $0.name == name || $0.name.hasPrefix(name + " ") }
        let matchedModule = CLIDocs.module(for: name)
        if family.isEmpty, let mod = matchedModule {
            family = commands.filter { cmd in
                let root = cmd.name.split(separator: " ").first.map(String.init) ?? ""
                return mod.commands.contains(root)
            }
        }
        guard !family.isEmpty else {
            let problem = noCommand(name)
            return CLIReply(code: problem.code, lines: problem.lines, subject: name)
        }
        var lines: [String] = []
        for c in family { lines += [c.usage, "  " + c.hint] }
        switch name {
        case "bind", "unbind", "key":
            lines += ["", L10n.t("cli.help.inputs.title")]
            lines += wrap(CLISpell.inputs.map(\.spelling), indent: "  ")
            lines += ["", L10n.t("cli.help.gestures.title")]
            lines += CLIText.columns([
                ["<input>", L10n.t("cli.help.gesture.tap.hint")], ["double <input>", L10n.t("cli.help.gesture.double.hint")],
                ["hold <input>", L10n.t("cli.help.gesture.hold.hint")], ["hold <input>+<input> for 1.0", L10n.t("cli.help.gesture.holdFor.hint")],
                ["<input>+<input>", L10n.t("cli.help.gesture.chord.hint")], ["hold <input> then <input> …", L10n.t("cli.help.gesture.seq.hint")],
            ], indent: "  ")
            if name == "bind" {
                lines += ["", L10n.t("cli.help.actions.title")]
                lines += CLIText.columns([
                    ["action <name>", L10n.t("cli.help.action.builtIn.hint")], ["keys cmd+shift+t", L10n.t("cli.help.action.keys.hint")],
                    ["type <text>", L10n.t("cli.help.action.type.hint")], ["open <url|app|file>", L10n.t("cli.help.action.open.hint")],
                    ["macro <macro>", L10n.t("cli.help.action.macro.hint")], ["loadout <name>", L10n.t("cli.help.action.wheel.hint")],
                ], indent: "  ")
                lines += ["", L10n.t("cli.help.name.hint"), L10n.t("cli.help.quote.hint")]
                lines += ["", L10n.t("cli.help.examples.title")] + ["cli.help.example1.hint", "cli.help.example2.hint", "cli.help.example3.hint"].map { "  " + L10n.t($0) }
            }
        case let name where PickRegistry.commandNames.contains(name):
            lines += ["", L10n.t("cli.pick.kinds.hint", ["list": PickRegistry.listed(PickRegistry.kinds)])]
            lines += [L10n.t("cli.pick.actions.hint", ["list": PickRegistry.listed(PickRegistry.actions)])]
            lines += [L10n.t("cli.help.pick.ids.hint")]
            lines += [L10n.t("cli.help.pick.scroll.hint", [
                "directions": PickRegistry.scrollDirections.joined(separator: "|"), "max": PickRegistry.maxScrollPages,
            ])]
            lines += [L10n.t("cli.help.pick.scrollIn.hint", ["option": PickRegistry.scrollAreaOption])]
            lines += [L10n.t("cli.help.pick.keys.hint"), L10n.t("cli.help.pick.clipboard.hint")]
            lines += [L10n.t("cli.help.pick.tiers.hint")]
            lines += [L10n.t("cli.help.pick.subcommands.hint", ["list": PickRegistry.subcommands.joined(separator: ", ")])]
            lines += [L10n.t("cli.help.pick.doubleDash.hint")]
            lines += [L10n.t("cli.help.pick.refusals.hint")]
            lines += ["", L10n.t("cli.help.examples.title")] + [
                "  dsctl pick target chrome",
                "  dsctl pick read",
                "  dsctl pick list cancel --kind button",
                "  dsctl pick show 1:2",
                "  dsctl pick 1:0 --why \"Submit changes\"",
                "  dsctl pick 1:2 fill -- \"--verbose\"",
                "  dsctl pick scroll down 2 --why \"Find submit button\"",
                "  dsctl pick keys cmd+a cmd+c --why \"Copy the terminal's text\"",
                "  dsctl pick clipboard",
            ]
        case "agent":
            lines += ["", L10n.t("cli.help.agent.tiers.hint")]
            lines += [L10n.t("cli.help.agent.humanOnly.hint")]
        case "set", "settings":
            lines += ["", L10n.t("cli.help.values.hint"), L10n.t("cli.help.areas.hint", ["list": CLISettings.areas.joined(separator: " · ")])]
        case "apply":
            lines += ["", L10n.t("cli.help.applyFile.hint")]
        case "undo", "history":
            lines += ["", L10n.t("cli.help.versions.hint")]
        default: break
        }
        var data: [String: Any] = ["commands": family.map { ["usage": $0.usage, "does": $0.hint, "kind": $0.kind.rawValue] }]
        if let mod = matchedModule {
            lines += ["", L10n.t("cli.help.moduleDoc.hint", ["module": mod.id, "ref": mod.referencePath])]
            data["module"] = mod.id
            data["reference"] = mod.referencePath
        }
        return CLIReply(lines: lines, data: data)
    }

    /// `--help` / `-h` on any command or module: returns focused command usage plus that module's full progressive-disclosure guide.
    package static func flagHelp(command: String, words: [String], ui: String) throws -> CLIReply {
        guard !command.isEmpty else { return help(nil, ui: ui) }
        let matched = CLICommands.find(command, words)
        let topic: String
        if let matched, !matched.name.isEmpty {
            topic = matched.name
        } else {
            topic = ([command] + words).joined(separator: " ")
        }
        let base = help(topic, ui: ui)
        guard base.ok else {
            if let mod = CLIDocs.module(for: command) {
                return try CLIDocs.show(mod.id, ui: ui)
            }
            return base
        }
        let mod = CLIDocs.module(for: topic) ?? CLIDocs.module(for: command)
        guard let mod else { return base }
        let guide = try CLIDocs.render(mod, ui: ui)
        var lines = base.lines
        lines += ["", "---", ""]
        lines += guide.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var data = base.data
        data["module"] = mod.id
        data["reference"] = mod.referencePath
        data["guide"] = guide
        return CLIReply(lines: lines, data: data)
    }

    /// Words laid out in lines of at most 100 columns.
    static func wrap(_ words: [String], indent: String, width: Int = 100) -> [String] {
        var lines: [String] = [], line = indent
        for word in words {
            if line.count + word.count + 1 > width, line != indent { lines.append(line); line = indent }
            line += (line == indent ? "" : " ") + word
        }
        if line != indent { lines.append(line) }
        return lines
    }
}
