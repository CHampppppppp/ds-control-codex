import Foundation

/// AC-CORE: the hard rules a configuration must keep, whoever writes it (the page, an import, an Agent, a hand-edited
/// file). They run inside validation, right after Global is read and before the Profiles, the interface keys and the
/// conflict checker, so every write path and every reader (the App, an offline `dsctl`) applies them the same way.
///
/// A rule throws `Configuration.Invalid` with its `rule` set; the error reaches the page as before (same field, same
/// words) and a plan reports it as `SAFETY_RULE` with the rule's name. A new rule is one line in `all` (AC-SAFE).
package struct SafetyRule {
    /// Stable, English: `safety.<name>`.
    package let name: String
    package let check: (Configuration) throws -> Void
    package init(_ name: String, check: @escaping (Configuration) throws -> Void) { self.name = name; self.check = check }
}

package enum SafetyRules {
    package static let all: [SafetyRule] = [.lockout, .reachable, .assets]   // AC-SAFE: reachable, assets (Safety+Rules.swift)

    /// Runs every rule on Global as read from a file.
    package static func check(_ configuration: Configuration) throws {
        for rule in all { try rule.check(configuration) }
    }
    /// `safety.lockout` → `lockout` (the dictionary's key part for the rule's `next`).
    package static func dictionaryKey(_ rule: String) -> String { String(rule.split(separator: ".").last ?? Substring(rule)) }
}

extension SafetyRule {
    /// CFG-INPUT, moved here by AC-CORE: desktop on / off and the stick lock each keep at least one gesture, or a wrong
    /// table would leave no way back from the controller.
    package static let lockout = SafetyRule("safety.lockout") { configuration in
        let bound = configuration.input.gestures.values
        for action in [Configuration.Action.system_desktop, .system_sticks] where !bound.contains(action) {
            throw Configuration.Invalid("input.gestures", action == .system_desktop ? L10n.t("app.config.input.gestures.desktopRequired.error")
                                        : L10n.t("app.config.input.gestures.sticksRequired.error"), rule: "safety.lockout")
        }
    }
}
