import Foundation

/// Progressive-disclosure module guides for Agents (`dsctl doc [module]` and `<command> --help`).
///
/// Each module's guide lives once in `agent-skill/ds-control/references/<module>.md` (packaged into
/// `Contents/Resources/agent-skill/ds-control/references/` by `scripts/package-app.sh`). Reading them on demand keeps
/// the top-level `SKILL.md` a lean index while ensuring CLI queries, `--help` flags, and sibling reference files stay
/// in exact sync.
package enum CLIDocs {
    package struct Module: Equatable {
        package let id: String
        /// Top-level command roots belonging to this module (used for routing `dsctl doc <command>` and `<cmd> --help`).
        package let commands: [String]
        package var referencePath: String { "references/\(id).md" }
        package var summary: String { L10n.of("cli.doc.module", "\(id).hint") }
    }

    package static let modules: [Module] = [
        .init(id: "keys", commands: ["keys", "key", "free", "bind", "unbind", "actions", "keyboard", "apps", "profile", "macros", "macro"]),
        .init(id: "feel", commands: ["feel", "cues", "cue", "materials", "material", "events", "event", "trigger", "try"]),
        .init(id: "alarms", commands: ["alarms", "alarm", "voices", "voice"]),
        .init(id: "light", commands: ["light"]),
        .init(id: "wheels", commands: ["wheels", "wheel"]),
        .init(id: "pick", commands: ["agent", "pick", "go"]),
        .init(id: "memo", commands: ["memo"]),
        .init(id: "mac", commands: ["handoff", "microphones", "web", "hand-back"]),
        .init(id: "settings", commands: ["settings", "set", "human-only", "history", "undo", "usage", "apply", "skill", "doc"]),
    ]

    /// The app's bundled `Resources/agent-skill/ds-control/references`; from a source checkout (`swift run`, `swift test`)
    /// the repository's `agent-skill/ds-control/references`.
    package static let directory: URL = {
        if let bundled = AppBundle.resources()?.appendingPathComponent("agent-skill/\(ToolSkill.name)/references"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("keys.md").path) {
            return bundled
        }
        return AppBundle.sourceFolder("agent-skill/\(ToolSkill.name)/references")
    }()

    /// Resolves either a module id (`wheels`, `mac`) or a command name (`bind`, `pick scroll`, `trigger effect`) to its module.
    package static func module(for topic: String) -> Module? {
        let normalized = topic.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        // What it is called to the user; not `dsctl free`.
        if ["free dive", "freedive", "free-dive"].contains(normalized) { return modules.first { $0.id == "pick" } }
        if normalized.hasPrefix("try light") { return modules.first { $0.id == "light" } }
        if normalized.hasPrefix("try alarm") || normalized.hasPrefix("try voice") { return modules.first { $0.id == "alarms" } }
        if let direct = modules.first(where: { $0.id == normalized }) { return direct }
        let root = normalized.split(separator: " ").first.map(String.init) ?? normalized
        if let byCommand = modules.first(where: { $0.commands.contains(root) }) { return byCommand }
        return nil
    }

    /// Reads and renders one module's guide from disk. Fails explicitly if the reference file is missing.
    package static func render(_ module: Module, ui: String, in folder: URL = directory) throws -> String {
        let url = folder.appendingPathComponent("\(module.id).md")
        guard let template = try? String(contentsOf: url, encoding: .utf8) else {
            throw CLIProblem("NO_DOC", subject: module.id, [
                L10n.t("cli.doc.missing.error", ["module": module.id, "path": url.path]),
            ])
        }
        return CLISkill.fill(template, ui: ui).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package static func list() -> CLIReply {
        var lines = [L10n.t("cli.doc.title.status"), ""]
        lines += CLIText.columns(modules.map { [$0.id, $0.summary, $0.referencePath] }, indent: "  ")
        lines += ["", L10n.t("cli.doc.read.hint"), L10n.t("cli.doc.helpFlag.hint")]
        return CLIReply(lines: lines, data: [
            "modules": modules.map { [
                "id": $0.id,
                "summary": $0.summary,
                "commands": $0.commands,
                "reference": $0.referencePath,
            ] },
        ])
    }

    package static func show(_ topic: String?, ui: String) throws -> CLIReply {
        guard let topic, !topic.isEmpty else { return list() }
        guard let mod = module(for: topic) else {
            var lines = [L10n.t("cli.doc.unknown.error", ["topic": topic])]
            if let near = CLISpell.nearest(topic, in: modules.map(\.id) + modules.flatMap(\.commands)) {
                lines.append(L10n.t("cli.nearest.hint", ["name": near]))
            }
            lines.append(L10n.t("cli.doc.list.hint"))
            throw CLIProblem("USAGE", subject: topic, lines)
        }
        let body = try render(mod, ui: ui)
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return CLIReply(lines: lines, data: [
            "module": mod.id,
            "reference": mod.referencePath,
            "commands": mod.commands,
            "content": body,
        ])
    }

    static let commands: [CLICommand] = [
        .read("doc", "dsctl doc [module|command]", readsFile: false) { c in
            try show(c.rest.isEmpty ? nil : c.rest.joined(separator: " "), ui: c.ui)
        },
    ]
}
