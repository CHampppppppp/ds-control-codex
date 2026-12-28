import Foundation

/// AC-TEXT (coverage.md §四): what only a person changes, in one table. Three places read it, so they never disagree:
/// the refusal `dsctl` gives, `dsctl human-only`, and the section of the Agent Skill generated from it.
///
/// Each row's texts are dictionary keys `cli.humanOnly.<name>.*`; its place in the app is the page's own labels
/// (`ui`), rendered in DS Control's language, so the Agent can repeat exactly what the user sees.
package enum CLIHumanOnly {
    package struct Row {
        package let name: String
        /// The page's labels along the way, as dictionary keys; `cli.place.*` for places that are not the page's.
        /// Empty when it is not in the app (a terminal command).
        package let ui: [String]
        /// Whether the controller asks for a confirmation (`cli.humanOnly.<name>.confirm.hint` says when and how).
        package let confirm: Bool
        /// Whether `cli.humanOnly.<name>.instead.hint` says what an Agent may still do.
        package let instead: Bool
        /// Configuration blocks only a person writes (`ToolHumanOnly`).
        package let blocks: [String]
        /// Commands an Agent might try for it (their first words).
        package let commands: [[String]]
        /// Setting names an Agent might try with `set`.
        package let settings: [String]

        package var what: String { L10n.of("cli.humanOnly", name + ".name") }
        package var refusal: String { L10n.of("cli.humanOnly", name + ".error") }
        package var why: String { L10n.of("cli.humanOnly", name + ".why.hint") }
        package var whereEnglish: String { L10n.of("cli.humanOnly", name + ".where.hint") }
        package var confirmation: String? { confirm ? L10n.of("cli.humanOnly", name + ".confirm.hint") : nil }
        package var insteadText: String? { instead ? L10n.of("cli.humanOnly", name + ".instead.hint") : nil }
        /// The place as the app shows it, in `language`; nil when it is the same as the English one or not in the app.
        package func whereShown(_ language: String) -> String? {
            guard !ui.isEmpty else { return nil }
            let shown = L10n.using(language) { ui.map { L10n.t($0) }.joined(separator: " › ") }
            return shown == whereEnglish ? nil : shown
        }
    }

    package static let rows: [Row] = [
        .init(name: "agent-permissions", ui: ["app.tab.settings.name", "settings.tab.agent.name"], confirm: true, instead: true,
              blocks: ["agent"], commands: [["permissions"], ["permission"]], settings: ["agent", "agent-permissions", "permissions"]),
        .init(name: "agent-skill", ui: ["app.tab.settings.name", "settings.tab.agent.name", "agent.skill.label"], confirm: false, instead: true,
              blocks: [], commands: [["skill", "install"], ["skill", "uninstall"], ["skill", "remove"]], settings: ["skill", "agent-skill"]),
        .init(name: "memo-tidy", ui: ["app.tab.memo.name", "memo.settings.title", "memo.tidy.title"], confirm: true, instead: true,
              blocks: [], commands: [["memo", "tidy", "on"], ["memo", "tidy", "agent"], ["tidy"]], settings: ["memo-tidy", "tidy", "tidy-after-recording"]),
        .init(name: "aida-agent", ui: ["app.tab.settings.name", "settings.tab.agent.name", "agent.aida.title"], confirm: false, instead: false,
              blocks: [], commands: [["aida"]], settings: ["aida", "aida-agent", "aida-model", "aida-effort"]),
        .init(name: "handoff-passphrase", ui: ["app.tab.settings.name", "settings.tab.handoff.name", "handoff.passphrase.label"], confirm: false, instead: true,
              blocks: [], commands: [["handoff", "passphrase"], ["passphrase"], ["handoff", "on"], ["handoff", "off"], ["handoff", "enable"], ["handoff", "disable"]], settings: ["handoff-passphrase", "passphrase", "handoff"]),
        .init(name: "factory-reset", ui: ["app.tab.settings.name", "settings.tab.general.name", "factoryReset.title", "factoryReset.start.action"], confirm: true, instead: true,
              blocks: [], commands: [["factory-reset"], ["reset", "factory"], ["reset", "all"], ["factory"]], settings: []),
        .init(name: "setup-import", ui: ["app.tab.settings.name", "settings.tab.general.name", "setup.title", "setup.import.action"], confirm: true, instead: true,
              blocks: [], commands: [["setup", "import"], ["import"], ["restore"], ["backup", "restore"]], settings: []),
        .init(name: "trigger-calibration", ui: ["app.tab.workshop.name", "workshop.tool.trigger.name", "trigger.calibrate.action"], confirm: false, instead: true,
              blocks: [], commands: [["trigger", "calibrate"], ["calibrate", "trigger"], ["calibrate", "triggers"]], settings: []),
        .init(name: "browser-extension", ui: ["app.tab.settings.name", "settings.tab.input.name", "extension.title", "extension.steps.title"], confirm: false, instead: false,
              blocks: [], commands: [["extension", "install"], ["web", "install"]], settings: []),
        .init(name: "voice-recording", ui: ["app.tab.workshop.name", "workshop.tool.voice.name"], confirm: false, instead: true,
              blocks: [], commands: [["record"], ["voice", "record"], ["sound", "record"]], settings: []),
        .init(name: "git-sign-in", ui: [], confirm: false, instead: false,
              blocks: [], commands: [["login"], ["auth"], ["gh"], ["glab"], ["sign-in"]], settings: ["token", "gh-token", "glab-token"]),
        .init(name: "macos-permissions", ui: ["cli.place.systemSettings.name", "cli.place.privacy.name", "cli.place.privacyItem.name"], confirm: false, instead: false,
              blocks: [], commands: [["grant"], ["permissions", "grant"], ["accessibility"]], settings: ["accessibility", "input-monitoring"]),
        .init(name: "helper-install", ui: ["cli.place.topBar.name", "topbar.permissions.label"], confirm: false, instead: false,
              blocks: [], commands: [["helper"], ["install", "helper"]], settings: []),
        .init(name: "controller-pairing", ui: ["cli.place.systemSettings.name", "cli.place.bluetooth.name"], confirm: false, instead: false,
              blocks: [], commands: [["pair"], ["bluetooth"]], settings: []),
    ]

    package static func row(_ name: String) -> Row? { rows.first { $0.name == name } }
    package static func row(forBlock block: String) -> Row? { rows.first { $0.blocks.contains(block) } }
    package static func row(forSetting name: String) -> Row? { rows.first { $0.settings.contains(name.lowercased()) } }
    package static func row(forCommand command: String, _ words: [String]) -> Row? {
        let said = ([command] + words).map { $0.lowercased() }
        return rows.first { $0.commands.contains { said.starts(with: $0) } }
    }

    /// The full entry: the reason, why, where (in English and as the app shows it), the controller's confirmation,
    /// and what an Agent may still do.
    static func entry(_ row: Row, ui: String, first: String) -> [String] {
        var lines = [first]
        lines.append("  " + L10n.t("cli.humanOnly.why.label") + ": " + row.why)
        let label = L10n.t("cli.humanOnly.where.label") + ": "
        lines.append("  " + label + row.whereEnglish)
        if let shown = row.whereShown(ui) {
            lines.append("  " + String(repeating: " ", count: CLIText.width(label)) + L10n.t("cli.humanOnly.shown.label") + ": " + shown)
        }
        if let confirm = row.confirmation { lines.append("  " + confirm) }
        if let instead = row.insteadText { lines.append("  " + instead) }
        return lines
    }

    /// The refusal for `name`. `tried` is what was asked for, kept as the subject in the call log.
    package static func refusal(_ name: String, ui: String, tried: String?) -> CLIProblem {
        guard let row = row(name) else { return CLIProblem("HUMAN_ONLY", subject: name, [L10n.t("cli.humanOnly.unknown.error")]) }
        return CLIProblem("HUMAN_ONLY", subject: row.name, entry(row, ui: ui, first: row.refusal) + [L10n.t("cli.humanOnly.all.hint")])
    }

    /// `dsctl human-only [name]`.
    package static func list(_ name: String?, ui: String) throws -> CLIReply {
        if let name {
            guard let row = row(name) else {
                let near = CLISpell.nearest(name, in: rows.map(\.name))
                throw CLIProblem("NO_SETTING", subject: name, [L10n.t("cli.humanOnly.none.error", ["name": name])]
                                 + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.humanOnly.all.hint")])
            }
            return CLIReply(lines: entry(row, ui: ui, first: row.name + " — " + row.what), data: json(row, ui: ui))
        }
        var lines = [L10n.t("cli.humanOnly.title.status", ["count": rows.count]), ""]
        lines += CLIText.columns(rows.map { [$0.name, $0.what, $0.whereEnglish + ($0.confirm ? " · " + L10n.t("cli.humanOnly.confirms.status") : "")] }, indent: "  ")
        lines += ["", L10n.t("cli.humanOnly.one.hint"), L10n.t("cli.humanOnly.agent.hint")]
        return CLIReply(lines: lines, data: ["rows": rows.map { json($0, ui: ui) }])
    }

    static func json(_ row: Row, ui: String) -> [String: Any] {
        var o: [String: Any] = ["name": row.name, "what": row.what, "why": row.why, "where": row.whereEnglish, "confirm": row.confirm]
        if let shown = row.whereShown(ui) { o["whereShown"] = shown }
        if let confirm = row.confirmation { o["confirmation"] = confirm }
        if let instead = row.insteadText { o["instead"] = instead }
        return o
    }

    /// The words that would install, refresh, remove or switch the Skill: each is the user's (`agent-skill`).
    package static let skillVerbs: Set<String> = ["install", "reinstall", "uninstall", "remove", "delete", "add", "update", "refresh",
                                                  "enable", "disable", "on", "off"]

    /// `dsctl skill`: where the Skill is installed. Installing or removing it is the user's (`agent-skill`).
    package static func skill(_ status: [String: Any]) -> CLIReply {
        var lines: [String] = []
        let agents = status["agents"] as? [[String: Any]] ?? []
        if agents.isEmpty { lines.append(L10n.t("cli.skill.none.status")) }
        for agent in agents {
            let name = agent["label"] as? String ?? agent["id"] as? String ?? "?"
            let state = agent["state"] as? String ?? "absent"
            lines.append("  " + name + ": " + L10n.of("cli.skill.state", state + ".status", fallback: state))
        }
        lines.append(L10n.t("cli.skill.user.hint"))
        return CLIReply(lines: lines, data: status)
    }

    // MARK: The Skill's section

    /// The rows of the markdown table the Skill carries (in English, like the command line; its header is in the
    /// template), with the place as the app shows it.
    package static func skillTable(ui: String) -> String {
        rows.map { row in
            var place = row.whereEnglish
            if let shown = row.whereShown(ui) { place += " (" + L10n.t("cli.humanOnly.shown.label") + ": " + shown + ")" }
            return "| `\(row.name)` | \(row.what) | \(place) | \(row.confirmation ?? L10n.t("cli.humanOnly.noConfirm.status")) |"
        }.joined(separator: "\n")
    }
}
