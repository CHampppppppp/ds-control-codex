import Foundation

/// AC-CORE: soft rules — what a plan reports as `warnings` without refusing it (design 5). A rule looks at the
/// configuration before and after and returns its warnings (`ConfigProblem` with code `WARNING`).
///
/// AC-SAFE: a rule may instead say what it finds in one configuration (`find`). Then `plan` / `commit` report only what
/// the change brought (found after, not before: `newOnly`), and `status` reports everything found now (`current`). A
/// rule about something outside the configuration (a changed asset file) reports what it finds every time.
package struct WarningRule {
    package let name: String
    package let check: (_ before: Configuration, _ after: Configuration) -> [ConfigProblem]
    package let find: ((Configuration) -> [ConfigProblem])?
    package init(_ name: String, check: @escaping (Configuration, Configuration) -> [ConfigProblem]) {
        self.name = name; self.check = check; find = nil
    }
    package init(_ name: String, newOnly: Bool = true, find: @escaping (Configuration) -> [ConfigProblem]) {
        self.name = name; self.find = find
        check = { before, after in
            let now = find(after)
            guard newOnly else { return now }
            let old = Set(find(before).map(WarningRules.identity))
            return now.filter { !old.contains(WarningRules.identity($0)) }
        }
    }
}

package enum WarningRules {
    /// AC-SAFE: one line each (Warnings+Rules.swift).
    package static let all: [WarningRule] = [.wheelEmpty, .macroUnused, .shadowed, .assetChanged, .keysCollide]

    package static func warnings(_ before: Configuration, _ after: Configuration) -> [ConfigProblem] {
        all.flatMap { $0.check(before, after) }
    }
    /// Every warning about `configuration` as it is (`status`, the diagnostics page).
    package static func current(_ configuration: Configuration) -> [ConfigProblem] {
        all.flatMap { $0.find?(configuration) ?? $0.check(configuration, configuration) }
    }
    static func identity(_ problem: ConfigProblem) -> String { problem.rule + "|" + (problem.ref ?? "") + "|" + (problem.path ?? "") }
}
