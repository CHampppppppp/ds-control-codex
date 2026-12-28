// XP-312: the usage log and the HID counters on Windows. Both are DSRuntime's (UsageLog.swift, UsageReport.swift,
// HIDStats.swift), and DSApp connects them (ControllerWiring); here are the launch's options and a place for the log (five runs kept in the logs folder, as on a Mac).
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PlatformWindows

package enum WindowsUsage {
    /// The launch's usage options; nil when the launch only asked for help or a report (printed, then the program ends
    /// with `exit`) or gave wrong options (said on standard error).
    package static func options(arguments: [String], logs: URL) -> (options: UsageOptions?, exit: Int32?) {
        do { _ = try HIDStats.Options.parse(arguments) } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return (nil, 64)
        }
        var options: UsageOptions
        do { options = try UsageOptions.parse(arguments) } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n" + UsageOptions.helpText + "\n").utf8))
            return (nil, 64)
        }
        if options.help { print(UsageOptions.helpText); return (nil, 0) }
        if options.report {
            let result = UsageReport.read(url: options.url, shortMS: options.shortMS, lowCount: options.lowCount)
            print(result.text)
            return (nil, result.exitCode)
        }
        // The app's own log, unless the launch named one.
        if !arguments.contains("--usage-log") {
            guard let next = nextRun(in: logs) else { return (nil, nil) }
            options.url = next
        }
        return (options, nil)
    }

    /// The run folder to write next: an unused one of five, or the one written longest ago (emptied).
    package static func nextRun(in logs: URL) -> URL? {
        let slots = logs.appendingPathComponent("usage", isDirectory: true), files = FileManager.default
        guard (try? files.createDirectory(at: slots, withIntermediateDirectories: true)) != nil else { return nil }
        let runs = (0..<5).map { slots.appendingPathComponent("run-\($0)", isDirectory: true) }
        let written = runs.map { (try? files.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date) ?? nil }
        let pick = written.firstIndex { $0 == nil } ?? written.indices.min { written[$0]! < written[$1]! }!
        try? files.removeItem(at: runs[pick])
        guard (try? files.createDirectory(at: runs[pick], withIntermediateDirectories: false)) != nil else { return nil }
        return runs[pick].appendingPathComponent("usage.jsonl")
    }
}
