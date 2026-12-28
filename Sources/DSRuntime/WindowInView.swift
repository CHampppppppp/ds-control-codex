// WindowInView.swift — whether anything of the main window can be seen, so that its page draws and is told things only then.
// Closing, minimizing and hiding are said by the system; that other windows cover it all, that it is on another desktop, or that
// Stage Manager put it aside is not, so an open window is looked at twice a second. What there is to see is the system's
// (`WindowSight`); when the page may stop is decided here, for both.
import Foundation

/// What the system says of an open window at one moment.
package struct WindowSight {
    /// The key window of the active app: the user is in it, whatever the rest says.
    package var front: Bool
    /// Some of it is on a screen (`NSWindow.occlusionState`, where a thumbnail in Stage Manager's strip counts as seen;
    /// `ds5_window_seen`).
    package var seen: Bool
    /// Its own size, and the size the window server draws it at (`CGWindowListCopyWindowInfo`; nil: not told). They are the same
    /// but for Stage Manager's thumbnail, which is about a tenth (115 by 125 for 1180 by 780, macOS 27).
    package var size: CGSize, drawn: CGSize?
    package init(front: Bool, seen: Bool, size: CGSize = .zero, drawn: CGSize? = nil) { self.front = front; self.seen = seen; self.size = size; self.drawn = drawn }

    package var inView: Bool {
        if front { return true }
        guard seen else { return false }
        guard let drawn else { return true }
        return drawn.width > size.width / 2 || drawn.height > size.height / 2
    }
}

/// Says when an open window goes out of view and when it is back.
package final class WindowInView {
    static let every = 0.5, answersWithin = 10.0   // the page itself waits that long (ui/src/bridge.ts)
    private let look: () -> WindowSight, tasks: ConnectionTasks, changed: (Bool) -> Void
    private var open = false, inView = false, gone = false
    private var asked: [String: Double] = [:]

    package init(look: @escaping () -> WindowSight, scheduler: ConnectionScheduler = .live, changed: @escaping (Bool) -> Void) {
        self.look = look; tasks = ConnectionTasks(scheduler); self.changed = changed
    }
    deinit { tasks.cancel() }

    /// The window was shown (or brought back), or closed, minimized, hidden: said at once.
    package func opened(_ value: Bool) {
        open = value; inView = value; gone = false; asked = [:]
        tasks.cancel()
        if value { tasks.add(Self.every, repeating: Self.every) { [weak self] in self?.check() } }
        changed(value)
    }
    /// A page out of view fails the requests it still waits for, so it goes only once they are answered.
    package func ask(_ id: String) { asked[id] = tasks.scheduler.now() }
    package func answer(_ id: String) { asked[id] = nil }
    package var waited: Bool { !asked.isEmpty }

    /// Back in view: at once. Out of view: seen so twice, as a window on its way is small or covered for a moment.
    package func check() {
        guard open else { return }
        let now = look().inView
        if now { gone = false; if !inView { inView = true; changed(true) }; return }
        guard inView else { return }
        guard gone else { gone = true; return }
        let since = tasks.scheduler.now() - Self.answersWithin
        guard !asked.values.contains(where: { $0 > since }) else { return }
        inView = false; asked = [:]; changed(false)
    }
}
