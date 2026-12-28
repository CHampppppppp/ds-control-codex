// The macOS half of PAL's desktop interfaces (XP-109): screens, the application in front, session events.
// `AppCatalog` and `WindowSwitching` have no macOS implementation here yet: what they would replace
// (InstalledApplications.swift, PickApps.swift, PickAppActivation.swift) is still the App's own code.
//
// All three are for the main thread, where AppKit is.
//
import AppKit
import Foundation
import PAL

/// NSScreen under the global space of PAL: top-left origin, y downwards, points (`unitsPerPoint` is 1 on macOS).
public final class MacScreens: Screens {
    public static let shared = MacScreens()
    public init() {}

    public var all: [Screen] {
        let screens = NSScreen.screens
        // AppKit's first screen is the one with the menu bar; its frame's origin is the origin of AppKit's space.
        guard let primary = screens.first else { return [] }
        let height = Double(primary.frame.maxY)
        return screens.enumerated().map { index, screen in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? UInt32(index)
            var top = 0.0
            if #available(macOS 12.0, *) { top = Double(screen.safeAreaInsets.top) }
            return Screen(id: number, frame: ScreenGeometry.fromBottomLeft(screen.frame, primaryHeight: height),
                          visibleFrame: ScreenGeometry.fromBottomLeft(screen.visibleFrame, primaryHeight: height),
                          unitsPerPoint: 1, topInset: top, isPrimary: index == 0)
        }
    }

    public func onChange(_ changed: @escaping () -> Void) -> Cancellation {
        let observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                              object: nil, queue: .main) { _ in changed() }
        return Cancellation { NotificationCenter.default.removeObserver(observer) }
    }
}

/// The application in front, from NSWorkspace. `id` is the bundle identifier; an application without one (a bare
/// executable) is named by its path.
public final class MacForegroundApp: ForegroundApp {
    public static let shared = MacForegroundApp()
    public init() {}

    public static func app(_ application: NSRunningApplication) -> RunningApp {
        RunningApp(id: application.bundleIdentifier ?? application.bundleURL?.path ?? application.executableURL?.path ?? "",
                   processID: application.processIdentifier, name: application.localizedName ?? "")
    }

    public var current: RunningApp? { NSWorkspace.shared.frontmostApplication.map(Self.app) }

    public func onChange(_ changed: @escaping (RunningApp?) -> Void) -> Cancellation {
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            changed((note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).map(Self.app))
        }
        return Cancellation { center.removeObserver(observer) }
    }
}

/// Session events from the notifications SessionAvailability listened to itself, plus screen changes and quitting.
/// Each is delivered on the thread that posts it (the main thread), with no hop through a queue, as before.
public final class MacSessionEvents: SessionEvents {
    public static let shared = MacSessionEvents()
    public init() {}

    public func subscribe(_ receive: @escaping (SessionEvent) -> Void) -> Cancellation {
        let workspace = NSWorkspace.shared.notificationCenter, distributed = DistributedNotificationCenter.default()
        let fromWorkspace: [(Notification.Name, SessionEvent)] = [
            (NSWorkspace.sessionDidResignActiveNotification, .switchedAway),
            (NSWorkspace.sessionDidBecomeActiveNotification, .switchedBack),
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.didWakeNotification, .didWake)]
        let fromLock: [(Notification.Name, SessionEvent)] = [
            (Notification.Name("com.apple.screenIsLocked"), .locked),
            (Notification.Name("com.apple.screenIsUnlocked"), .unlocked)]
        let fromApp: [(Notification.Name, SessionEvent)] = [
            (NSApplication.didChangeScreenParametersNotification, .screensChanged),
            (NSApplication.willTerminateNotification, .willQuit)]
        let workspaceObservers = fromWorkspace.map { name, event in
            workspace.addObserver(forName: name, object: nil, queue: nil) { _ in receive(event) }
        }
        let lockObservers = fromLock.map { name, event in
            distributed.addObserver(forName: name, object: nil, queue: nil) { _ in receive(event) }
        }
        let appObservers = fromApp.map { name, event in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in receive(event) }
        }
        return Cancellation {
            for observer in workspaceObservers { workspace.removeObserver(observer) }
            for observer in lockObservers { distributed.removeObserver(observer) }
            for observer in appObservers { NotificationCenter.default.removeObserver(observer) }
        }
    }

    /// On the console and not locked, from the session dictionary (the keys are CoreGraphics' own strings).
    public var isActive: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool ?? false
        let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        return onConsole && !locked
    }
}
