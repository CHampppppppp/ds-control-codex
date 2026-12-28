// What this run leaves behind (XP-208): its log, a mark that says it is running, and the text for a bug report.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PlatformWindows

package final class WindowsRun {
    package let logs: URL
    private var recorder: AppLogRecorder?, begun = false, ended = false
    package init(logs: URL = URL(fileURLWithPath: AppFolders.logs(), isDirectory: true)) { self.logs = logs }

    /// What the menu says of the log. A build in a build folder keeps none, and says nothing.
    package var notices: [String] { [begun && recorder == nil ? AppLogRecorder.unwritable : recorder?.problem].compactMap { $0 } }

    /// Everything printed goes to the log's filter from now on, which keeps fixed events only. `changed`: `notices` did, on some thread.
    package func begin(changed: @escaping () -> Void) {
        begun = true
        guard let recorder = try? AppLogRecorder(root: logs, changed: changed) else { return }
        self.recorder = recorder
        // DS_CONTROL_TRACE=<file>: everything printed, whole, for finding out what went wrong on the machine.
        if let path = ProcessInfo.processInfo.environment["DS_CONTROL_TRACE"], FileManager.default.createFile(atPath: path, contents: nil),
           let trace = FileHandle(forWritingAtPath: path) {
            _ = WindowsOutput.take { recorder.printed($0); trace.write($0) }
        } else {
            _ = WindowsOutput.take { recorder.printed($0) }
        }
        recorder.record(.started)
        KeyLog.shared.start(root: logs)
        RunMarker.previous = try? RunMarker.begin(in: logs)
        if RunMarker.previous != nil { recorder.record(.uncleanExit) }
        WindowsOutput.noteCrash(in: logs.appendingPathComponent(RunMarker.fileName))
    }
    package func end() {
        guard let recorder, !ended else { return }
        ended = true
        recorder.record(.stopped)
        RunMarker.finish(in: logs)
        recorder.writer.sync {}
    }
    package func report(version: String) -> String {
#if arch(arm64)
        let machine = "arm64"
#else
        let machine = "x86_64"
#endif
        return Diagnostics.collect(logs: logs, version: version, system: ProcessInfo.processInfo.operatingSystemVersionString + " " + machine)
    }
}
