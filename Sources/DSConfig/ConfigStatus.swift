import Foundation

/// AC-SAFE: what `status` reports about the configuration besides its version — the warnings of what runs now, the
/// last change made in `config.json` from outside the App (loaded or refused, and why), and the last history write
/// that failed. One shape for the page (`configStatus`) and `dsctl status` (AC-CLI reads it, never builds its own).
package struct ConfigStatus {
    package var warnings: [ConfigProblem]
    package var lastExternalChange: ExternalChange?
    package var historyError: String?
    package init(warnings: [ConfigProblem], lastExternalChange: ExternalChange?, historyError: String?) {
        self.warnings = warnings; self.lastExternalChange = lastExternalChange; self.historyError = historyError
    }
    /// `{warnings, lastExternalChange: {at, accepted, version, problems} | null, historyError: string | null}`.
    package var json: [String: Any] {
        ["warnings": warnings.map(\.json), "lastExternalChange": lastExternalChange?.json ?? NSNull(),
         "historyError": historyError ?? NSNull()]
    }
}

/// A change written into `config.json` by something other than the App, as the watcher found it.
package struct ExternalChange: Equatable {
    package var at: Date
    /// Loaded (true), or refused and the configuration before it kept (false).
    package var accepted: Bool
    /// The version now running when loaded; nil when refused.
    package var version: String?
    /// Why it was refused (field path and reason each); empty when loaded.
    package var problems: [ConfigProblem]
    package init(at: Date, accepted: Bool, version: String?, problems: [ConfigProblem]) {
        self.at = at; self.accepted = accepted; self.version = version; self.problems = problems
    }
    package var json: [String: Any] {
        ["at": ISO8601DateFormatter().string(from: at), "accepted": accepted, "version": version ?? NSNull(),
         "problems": problems.map(\.json)]
    }
}
