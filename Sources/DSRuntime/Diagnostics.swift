import DSConfig
import Foundation

/// A "running" marker beside the logs: still present on the next launch means the last run did not quit cleanly.
/// Fatal signals append their number to it before the system's own crash report is produced (each app arms its own).
package enum RunMarker {
    package static let fileName = "running"
    /// What the previous run left behind, kept for the diagnostics copy.
    nonisolated(unsafe) package static var previous: String?

    /// Starts a new marker and returns a description of the previous unfinished run, or nil after a clean exit.
    package static func begin(in directory: URL) throws -> String? {
        let url = directory.appendingPathComponent(fileName)
        var report: String?
        if let data = FileManager.default.contents(atPath: url.path) {
            let signal = String(decoding: data, as: UTF8.self).split(separator: "\n").last { $0.hasPrefix("signal ") }
            report = signal.map { L10n.t("app.diagnostics.exit.signal.status", ["signal": $0.dropFirst(7)]) } ?? L10n.t("app.diagnostics.exit.unclean.status")
        }
        try Data().write(to: url, options: .atomic)
        return report
    }
    package static func finish(in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
    }
}

package enum Diagnostics {
    /// Plain text for the clipboard: versions, the last unclean exit, the log tail and a crash report head.
    package static func report(version: String, system: String, uncleanExit: String?, link: Double? = nil, log: [String], crash: [String]) -> String {
        var text=[L10n.t("app.diagnostics.report.title"),L10n.t("app.diagnostics.report.version.label", ["version": version]),L10n.t("app.diagnostics.report.system.label", ["system": system]),L10n.t("app.diagnostics.report.exit.label", ["exit": uncleanExit ?? L10n.t("app.diagnostics.exit.clean.status")]),L10n.t("app.diagnostics.report.link.label", ["link": linkRhythm(link)]),"",L10n.t("app.diagnostics.report.log.title")]
        text+=log.suffix(200)
        if !crash.isEmpty {text+=["",L10n.t("app.diagnostics.report.crash.title")]+crash.prefix(120)}
        return text.joined(separator:"\n")+"\n"
    }
    /// B10: the latest measured report step of the controller's link (LinkRhythmWatch), e.g. 30.0 ms (33 Hz).
    package static func linkRhythm(_ interval: Double?) -> String {
        guard let interval, interval > 0 else { return L10n.t("app.diagnostics.link.none.status") }
        return L10n.t("app.diagnostics.link.rhythm.status", ["ms": String(format: "%.1f", interval * 1000), "hz": String(Int((1 / interval).rounded()))])
    }
    package static func lines(_ url: URL?) -> [String] {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) } ?? []
    }
    /// The report of this run. `crash`: the system's own report of the last crash, where there is one.
    package static func collect(logs: URL, version: String, system: String, crash: URL? = nil) -> String {
        report(version: version, system: system, uncleanExit: RunMarker.previous, link: LinkRhythmReading.interval,
               log: lines(logs.appendingPathComponent("runtime.log")), crash: lines(crash))
    }
}
