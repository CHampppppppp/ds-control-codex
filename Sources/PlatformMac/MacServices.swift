// The system's services on macOS (XP-116): opening things, zip files through `ditto`, starting again after quitting.
// Each does what the App did itself before, call for call (AppMenu.swift, SetupPackage.swift).
//
import AppKit
import Foundation
import PAL

public final class MacShell: ShellServices {
    public static let shared = MacShell()

    public func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) }

    public func reveal(_ path: String) -> Bool {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        return true
    }

    /// The pane's name in System Settings' address, for the pages under Privacy & Security.
    public static func privacyPane(_ page: SettingsPage) -> String? {
        switch page {
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "ListenEvent"
        case .microphone: return "Microphone"
        case .speechRecognition: return "SpeechRecognition"
        case .localNetwork: return "LocalNetwork"
        case .bluetooth, .sound, .loginItems: return nil
        }
    }

    public func openSettings(_ page: SettingsPage) -> Bool {
        guard let pane = Self.privacyPane(page),
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) else { return false }
        return open(url)
    }
}

public struct MacArchiveError: Error, CustomStringConvertible {
    public enum Step: Sendable { case toolDidNotStart, toolFailed(Int32) }
    public let step: Step
    public var description: String {
        switch step {
        case .toolDidNotStart: return "ditto did not start"
        case .toolFailed(let status): return "ditto ended with \(status)"
        }
    }
}

/// Zip files through `/usr/bin/ditto`, with the switches the setup package has always used: no resource forks, no
/// extended attributes, no access lists.
///
/// `unpack` does not look at the entries first: the setup package checks the zip's directory itself before it
/// unpacks (`SetupPackage.checkZip`), and that check stays where it is.
public final class MacArchive: Archive {
    public static let shared = MacArchive()

    public static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw MacArchiveError(step: .toolDidNotStart) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MacArchiveError(step: .toolFailed(process.terminationStatus)) }
    }

    public func pack(folder: String, into archive: String) throws {
        try Self.ditto(["-c", "-k", "--norsrc", "--noextattr", "--noacl", folder, archive])
    }

    public func unpack(_ archive: String, into folder: String) throws {
        try Self.ditto(["-x", "-k", "--norsrc", "--noextattr", "--noacl", archive, folder])
    }
}

/// How the program ends.
public enum MacQuit {
    /// Runs `work` from the run loop instead of from a block of the main queue. A block that waits in a run loop of its own (a
    /// modal window, `terminate` after `.terminateLater`) holds back every other block of that queue until it returns.
    public static func fromRunLoop(_ work: @escaping () -> Void) { RunLoop.main.perform(work) }
    /// The only way the program itself quits. `terminate` straight from a posted block never ended (0.6.5, the App's own
    /// update): the controller was let go, and the last step of the clean-up waited for the block it was called from.
    public static func quit() { fromRunLoop { NSApplication.shared.terminate(nil) } }
    /// Once the clean-up has begun the program must go, whatever holds it up: the controller has been let go already.
    public static func endWithin(_ seconds: TimeInterval) {
        Thread.detachNewThread { Thread.sleep(forTimeInterval: seconds); exit(0) }
    }
}

/// Starting again: a shell that waits for this process to end, then opens the application bundle. Only a packaged
/// App can; the waiting shell gives up after 20 s, so a quit that was cancelled never reopens it later.
public final class MacRelaunch: Relaunch {
    public static let shared = MacRelaunch()

    public func relaunchAfterExit() -> Bool {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app") else { return false }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "i=0; while kill -0 \"$0\" 2>/dev/null; do i=$((i+1)); [ $i -gt 100 ] && exit 0; sleep 0.2; done; /usr/bin/open \"$1\"",
                             String(getpid()), path]
        return (try? process.run()) != nil
    }
}
