import Foundation
import PlatformHost

/// AC-TEXT: the parts of the `ds-control` Skill made from code, so the Skill never says something `dsctl` does not
/// accept: every input spelling, every setting with what it takes, and the things only the user can change. The
/// Skill is English, like the command line; the places in the app are also given as the app shows them (`ui`).
package enum CLISkill {
    package static func fill(_ template: String, ui: String) -> String {
        L10n.using(CLIEngine.language) {
            template.replacingOccurrences(of: "{{inputs}}", with: inputs())
                .replacingOccurrences(of: "{{settings}}", with: settings())
                .replacingOccurrences(of: "{{humanOnly}}", with: CLIHumanOnly.skillTable(ui: ui))
                .replacingOccurrences(of: "{{uiLanguage}}", with: language(ui))
        }.replacing(PlatformHost.skillWords).replacing(shell())   // last: `skillWords` would rename the other system in it
    }

    /// The system an Agent works on, and how `dsctl go` is given its program in the shell there.
    package static func shell(on system: KeyCatalog.System = .current) -> [(String, String)] {
        let go = CLIGo.around(on: system)
        return [("{{system}}", system == .win ? "Windows, not macOS" : "macOS, not Windows"), ("{{shell}}", system == .win ? "powershell" : "sh"),
                ("{{goBegin}}", go.begin), ("{{goEnd}}", go.end), ("{{goNote}}", system == .win ? " " + CLIGo.windowsNote : "")]
    }

    /// The UI language's English name (`Chinese`).
    package static func language(_ code: String) -> String {
        Locale(identifier: "en_US_POSIX").localizedString(forLanguageCode: code) ?? code
    }

    /// Every input spelling, each in backticks, the way `dsctl help bind` lists them.
    static func inputs() -> String {
        CLIHelp.wrap(CLISpell.inputs.map { "`" + $0.spelling + "`" }, indent: "", width: 110).joined(separator: "\n")
    }

    /// One table per area: the setting, what it takes, what it does.
    static func settings() -> String {
        var out: [String] = []
        for area in CLISettings.areas {
            out += ["", "**" + area + "** — " + L10n.of("cli.settings.area", area + ".title"), "",
                    "| setting | takes | what it does |", "| --- | --- | --- |"]
            for s in CLISettings.table where s.area == area {
                let takes = CLISettings.showRange(s)
                out.append("| `\(s.name)` | \(takes.isEmpty ? "-" : takes) | \(s.hint)\(s.perApp ? "" : " " + L10n.t("cli.settings.globalOnly.status")) |")
            }
        }
        return out.dropFirst().joined(separator: "\n")
    }
}

private extension String {
    func replacing(_ words: [(String, String)]) -> String { words.reduce(self) { $0.replacingOccurrences(of: $1.0, with: $1.1) } }
}
