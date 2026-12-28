// The desktop around the app: screens and their coordinates, which
// application is in front, which are installed and running, switching windows, and what happens to the session.
//
// Coordinates. One global space for everything the runtime computes with: the origin is the top-left corner of the
// primary screen, y grows downwards, and the unit is the "desktop unit" — whatever the system's own input and window
// calls count in. On macOS that is the point (`unitsPerPoint` is 1 on every screen); on Windows it is the physical
// pixel of a Per-Monitor-V2 process (`unitsPerPoint` is the screen's DPI ÷ 96). Rectangles and points are
// Foundation's `CGRect` and `CGPoint`, which exist on every system; `Vector` is here because `CGVector` does not.

import Foundation
import DSBase

/// A displacement in desktop units (a scroll, a shift). What `CGVector` was used for.
public struct Vector: Equatable, Sendable, Codable {
    public var dx: Double, dy: Double
    public init(dx: Double, dy: Double) { self.dx = dx; self.dy = dy }
    public static let zero = Vector(dx: 0, dy: 0)
}

public struct Screen: Equatable, Sendable {
    /// The system's number for the display; the same display keeps it while it stays connected.
    public var id: UInt32
    /// The whole screen in the global space.
    public var frame: CGRect
    /// The part applications get: without the menu bar and Dock, or the taskbar.
    public var visibleFrame: CGRect
    /// Desktop units in one logical point.
    public var unitsPerPoint: Double
    /// The strip at the top that is not for content (a camera housing), in desktop units. 0 for none.
    public var topInset: Double
    public var isPrimary: Bool
    public init(id: UInt32, frame: CGRect, visibleFrame: CGRect? = nil, unitsPerPoint: Double = 1, topInset: Double = 0,
                isPrimary: Bool = false) {
        self.id = id; self.frame = frame; self.visibleFrame = visibleFrame ?? frame
        self.unitsPerPoint = unitsPerPoint; self.topInset = topInset; self.isPrimary = isPrimary
    }
}

public protocol Screens {
    /// Every screen now, the primary one first.
    var all: [Screen] { get }
    /// Called on the engine whenever screens are added, removed, moved or rescaled.
    func onChange(_ changed: @escaping () -> Void) -> Cancellation
}

extension Screens {
    public var primary: Screen? { all.first(where: \.isPrimary) ?? all.first }
    public func screen(at point: CGPoint) -> Screen? { ScreenGeometry.screen(at: point, in: all) }
}

/// The arithmetic every system's screens share.
public enum ScreenGeometry {
    /// The screen a point belongs to: the one that contains it (left and top edges inclusive, right and bottom not,
    /// so a point on a shared edge has one owner), else the nearest one. Nil only when there is no screen.
    public static func screen(at point: CGPoint, in screens: [Screen]) -> Screen? {
        if let inside = screens.first(where: { contains($0.frame, point) }) { return inside }
        return screens.min { distance(point, $0.frame) < distance(point, $1.frame) }
    }

    /// The nearest point that is on some screen (a pointer may not leave the desktop).
    public static func clamped(_ point: CGPoint, to screens: [Screen]) -> CGPoint {
        guard let screen = screen(at: point, in: screens) else { return point }
        let frame = screen.frame
        return CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1))
    }

    /// A length in logical points as desktop units on that screen, and back.
    public static func units(points: Double, on screen: Screen) -> Double { points * screen.unitsPerPoint }
    public static func points(units: Double, on screen: Screen) -> Double { units / screen.unitsPerPoint }

    /// A rectangle given the way AppKit gives it (origin bottom-left of the primary screen, y upwards) in the global
    /// space. `primaryHeight` is the height of the primary screen.
    public static func fromBottomLeft(_ rect: CGRect, primaryHeight: Double) -> CGRect {
        CGRect(x: rect.minX, y: CGFloat(primaryHeight) - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x < frame.maxX && point.y >= frame.minY && point.y < frame.maxY
    }
    private static func distance(_ point: CGPoint, _ frame: CGRect) -> Double {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX), dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return Double(dx * dx + dy * dy)
    }
}

/// An application that is running. `id` is the system's stable name for the application: the bundle identifier on
/// macOS; on Windows, where an application has several names, `aumid:…` for a packaged one, else `path:…` of the program
/// (WindowsApps.swift). Turning it into the configuration's application reference is the runtime's (`AppRef.key`).
public struct RunningApp: Equatable, Hashable, Sendable {
    public var id: String
    public var processID: Int32
    public var name: String
    /// Every name a setting may have it under, the most particular first; `id` is one of them.
    public var names: [String]
    /// When its process started, in seconds since 1970; with `processID` it tells this run from a later one. 0: not known.
    public var startedAt: Double
    public init(id: String, processID: Int32, name: String, names: [String]? = nil, startedAt: Double = 0) {
        self.id = id; self.processID = processID; self.name = name; self.names = names ?? [id]; self.startedAt = startedAt
    }
}

public protocol ForegroundApp {
    /// The application in front now; nil when the system names none (the lock screen, the desktop itself).
    var current: RunningApp? { get }
    /// Called on the engine each time another application comes to the front.
    func onChange(_ changed: @escaping (RunningApp?) -> Void) -> Cancellation
}

public struct InstalledApp: Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// Where it is installed, when the system has such a place (a bundle path, a program path); nil for a packaged app.
    public var location: String?
    public init(id: String, name: String, location: String? = nil) { self.id = id; self.name = name; self.location = location }
}

public protocol AppCatalog {
    /// The applications a user would find in the system's own launcher, by display name.
    func installed() -> [InstalledApp]
    func running() -> [RunningApp]
    /// The application's icon as PNG, about `size` points square; nil when it has none.
    func icon(of id: String, size: Int) -> Data?
    /// Starts the application, or brings it forward when it runs already. False when the system refused.
    func launch(_ id: String) -> Bool
    /// Brings a running application to the front. False when the system refused (Windows may: foreground lock).
    func activate(_ app: RunningApp) -> Bool
    /// Called on the engine when an application quits.
    func onExit(_ exited: @escaping (RunningApp) -> Void) -> Cancellation
}

public protocol WindowSwitching {
    /// The next (or previous) application, as the system's own switcher would go. False when nothing changed.
    func switchApplication(forward: Bool) -> Bool
    /// The next (or previous) window of the application in front.
    func switchWindow(forward: Bool) -> Bool
}

/// What happens to the user's session, as one stream in the order it happened.
public enum SessionEvent: Equatable, Sendable {
    case locked, unlocked
    case willSleep, didWake
    case screensChanged
    case willQuit
    /// Another user's session came to the front (fast user switching, a remote session taking over), and back.
    case switchedAway, switchedBack
}

public protocol SessionEvents {
    /// Called on the engine for every event from now on.
    func subscribe(_ receive: @escaping (SessionEvent) -> Void) -> Cancellation
    /// Whether this session is the one in front of the user, unlocked, right now.
    var isActive: Bool { get }
}
