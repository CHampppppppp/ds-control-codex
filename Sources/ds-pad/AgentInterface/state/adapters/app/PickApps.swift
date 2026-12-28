// PICK-EGO state/adapters/app: the running apps as the system reports them (front app, regular apps, activation and
// quit notifications). Reads only; bringing an app forward is `PickAppActivation`.
import AppKit
import Foundation

enum PickApps {
    static func frontmost() -> AgentPickService.AppRef? {
        NSWorkspace.shared.frontmostApplication.map { ($0.processIdentifier, $0.bundleIdentifier, $0.localizedName) }
    }

    static func running() -> [AgentPickService.AppRef] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { ($0.processIdentifier, $0.bundleIdentifier, $0.localizedName) }
    }

    /// Calls `changed` on the main queue with the app that came to the front.
    static func observeActivation(_ changed: @escaping (AgentPickService.AppRef?) -> Void) -> NSObjectProtocol {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            changed(app.map { ($0.processIdentifier, $0.bundleIdentifier, $0.localizedName) })
        }
    }

    /// Calls `quit` with the pid of each app that terminates.
    static func observeQuit(_ quit: @escaping (pid_t) -> Void) -> NSObjectProtocol {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                          object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            quit(app.processIdentifier)
        }
    }

    /// The window-list fallback of the cover check (`PickCover`): the app owning the top normal (layer 0) on-screen
    /// window under `point` (CGEvent space, top-left global), ignoring this App's own windows. System overlays such as
    /// the Dock's transparent full-screen window sit above layer 0 and do not take the click, so they never count.
    static func windowOwner(at point: CGPoint) -> (pid: pid_t, name: String?)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return PickCover.topNormalWindow(in: list, at: point, ownPid: ProcessInfo.processInfo.processIdentifier)
    }

    /// An app as the system names it: name, bundle id and bundle path (nil: no such process).
    static func identity(pid: pid_t) -> PickPointApp? {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return PickPointApp(pid: pid, name: app.localizedName, bundle: app.bundleIdentifier, bundlePath: app.bundleURL?.path)
    }
}
