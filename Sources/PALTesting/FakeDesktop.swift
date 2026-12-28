// The desktop for tests (XP-109): screens a test lays out, the application it puts in front, the installed and
// running ones it lists, and session events it sends. Everything is delivered on the calling thread, in order.

import Foundation
import DSBase
import PAL

/// Subscribers of one kind of event, called in the order they subscribed; a cancel takes one out.
final class Subscribers<Event> {
    private var receivers: [Int: (Event) -> Void] = [:], next = 0
    var count: Int { receivers.count }
    func add(_ receive: @escaping (Event) -> Void) -> Cancellation {
        next += 1; let key = next
        receivers[key] = receive
        return Cancellation { [weak self] in self?.receivers[key] = nil }
    }
    func send(_ event: Event) { for key in receivers.keys.sorted() { receivers[key]?(event) } }
}

public final class FakeScreens: Screens {
    private let subscribers = Subscribers<Void>()
    public private(set) var all: [Screen]
    public init(_ screens: [Screen] = [Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), isPrimary: true)]) {
        all = screens
    }
    public func onChange(_ changed: @escaping () -> Void) -> Cancellation { subscribers.add { changed() } }
    /// A display was plugged in, pulled out, moved or rescaled.
    public func set(_ screens: [Screen]) { all = screens; subscribers.send(()) }
    public var listeners: Int { subscribers.count }
}

public final class FakeDesktopApps: ForegroundApp, AppCatalog, WindowSwitching {
    private let front = Subscribers<RunningApp?>(), exits = Subscribers<RunningApp>()
    public private(set) var current: RunningApp?
    public var installedApps: [InstalledApp]
    public private(set) var runningApps: [RunningApp] = []
    public var icons: [String: Data] = [:]
    /// Applications the system refuses to start or bring forward.
    public var refused: Set<String> = []
    /// What was asked of the system, in order: "launch <id>", "activate <id>", "app +", "window -".
    public private(set) var asked: [String] = []
    private var nextProcess: Int32 = 100

    public init(installed: [InstalledApp] = []) { installedApps = installed }

    public func onChange(_ changed: @escaping (RunningApp?) -> Void) -> Cancellation { front.add(changed) }
    public func installed() -> [InstalledApp] { installedApps.sorted { $0.name < $1.name } }
    public func running() -> [RunningApp] { runningApps }
    public func icon(of id: String, size: Int) -> Data? { icons[id] }
    public func onExit(_ exited: @escaping (RunningApp) -> Void) -> Cancellation { exits.add(exited) }

    public func launch(_ id: String) -> Bool {
        asked.append("launch \(id)")
        guard !refused.contains(id), let app = installedApps.first(where: { $0.id == id }) else { return false }
        if let running = runningApps.first(where: { $0.id == id }) { bring(running) }
        else { bring(start(id, name: app.name)) }
        return true
    }
    public func activate(_ app: RunningApp) -> Bool {
        asked.append("activate \(app.id)")
        guard !refused.contains(app.id), runningApps.contains(app) else { return false }
        bring(app)
        return true
    }
    public func switchApplication(forward: Bool) -> Bool {
        asked.append("app \(forward ? "+" : "-")")
        guard runningApps.count > 1, let current, let index = runningApps.firstIndex(of: current) else { return false }
        bring(runningApps[(index + (forward ? 1 : runningApps.count - 1)) % runningApps.count])
        return true
    }
    public func switchWindow(forward: Bool) -> Bool { asked.append("window \(forward ? "+" : "-")"); return current != nil }

    /// The user (or the system) started an application without bringing it forward.
    @discardableResult public func start(_ id: String, name: String? = nil) -> RunningApp {
        nextProcess += 1
        let app = RunningApp(id: id, processID: nextProcess, name: name ?? id)
        runningApps.append(app)
        return app
    }
    /// The user brought an application to the front (nil: the lock screen, nothing).
    public func bring(_ app: RunningApp?) {
        guard app != current else { return }
        current = app; front.send(app)
    }
    public func quit(_ app: RunningApp) {
        guard let index = runningApps.firstIndex(of: app) else { return }
        runningApps.remove(at: index)
        exits.send(app)
        if current == app { bring(runningApps.last) }
    }
}

public final class FakeSession: SessionEvents {
    private let subscribers = Subscribers<SessionEvent>()
    public private(set) var isActive = true
    public private(set) var sent: [SessionEvent] = []
    public init() {}
    public func subscribe(_ receive: @escaping (SessionEvent) -> Void) -> Cancellation { subscribers.add(receive) }
    /// The event happened. Locking and switching away make the session inactive; unlocking and coming back, active.
    public func send(_ event: SessionEvent) {
        switch event {
        case .locked, .switchedAway: isActive = false
        case .unlocked, .switchedBack: isActive = true
        default: break
        }
        sent.append(event); subscribers.send(event)
    }
    public var listeners: Int { subscribers.count }
}
