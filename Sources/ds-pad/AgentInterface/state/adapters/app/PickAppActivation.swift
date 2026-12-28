// PICK-EGO state/adapters/app: bringing an app to the front (AX frontmost + NSRunningApplication / LaunchServices).
import AppKit
import ApplicationServices
import Foundation

extension AgentPickService {
    /// Takes the bring-forward's announcement: nothing is brought forward that was not announced first.
    static func liveActivateProcess(_ proof: Announced, _ pid: pid_t, forceLaunchServices: Bool) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        let axApp = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if !forceLaunchServices {
            if #available(macOS 14.0, *), let donor = NSWorkspace.shared.frontmostApplication {
                _ = app.activate(from: donor, options: [.activateAllWindows])
            }
            let ok = app.activate(options: [.activateAllWindows])
            if ok || app.isActive { return true }
        }
        if let bundleURL = app.bundleURL {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: cfg, completionHandler: nil)
            return true
        }
        return app.isActive
    }
}
