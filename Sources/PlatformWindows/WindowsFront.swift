// How a floating window of DS Control gets in front of everything on Windows, and when something else came there: the one place
// that says so for the loadout, the floating keyboard, the marks, Snap Memo, AIDA and the guide. When to do it: `PageFront` (DSApp).
import WinSDK

public final class WindowsFront: @unchecked Sendable {
    /// Of every such window from the start: one made an ordinary window and raised later stays under a full screen.
    static let style = DWORD(WS_EX_TOPMOST | WS_EX_TOOLWINDOW)
    /// In front of everything there now, the keyboard left where it is. On the interface thread.
    static func lift(_ window: HWND, showing: Bool) {
        SetWindowPos(window, HWND(bitPattern: -1), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER) | (showing ? UINT(SWP_SHOWWINDOW) : 0))         // HWND_TOPMOST
        guard showing else { return }
        shown.insert(window)
        if timer == 0 { timer = SetTimer(nil, 0, 50, { _, _, _, _ in WindowsFront.look() }) }          // milliseconds
    }

    // A program that fills the screen may be topmost too, and raise itself again without coming in front: no event says so, so it is
    // looked for while a window of ours is shown.
    private static func look() {
        shown = shown.filter { IsWindowVisible($0) }
        if shown.isEmpty { KillTimer(nil, timer); timer = 0 } else if shown.contains(where: { covered($0) }) { watching.values.forEach { $0() } }
    }
    /// Only another program's window that fills the screen counts: its menus, and the candidates of an input method, belong over ours.
    static func covered(_ window: HWND, own: DWORD = GetCurrentProcessId()) -> Bool {
        guard IsWindowVisible(window) else { return false }
        var screen = MONITORINFO()
        screen.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        guard GetMonitorInfoW(MonitorFromWindow(window, DWORD(MONITOR_DEFAULTTONEAREST)), &screen) else { return false }
        var above = GetWindow(window, UINT(GW_HWNDPREV)), left = 256          // the order may change on the way
        while let one = above, left > 0 {
            if fills(one, screen.rcMonitor, own) { return true }
            above = GetWindow(one, UINT(GW_HWNDPREV)); left -= 1
        }
        return false
    }
    private static func fills(_ window: HWND, _ screen: RECT, _ own: DWORD) -> Bool {
        guard IsWindowVisible(window), !IsIconic(window) else { return false }
        // The pointer goes through it: another program's overlay, clear for the most part.
        guard GetWindowLongW(window, GWL_EXSTYLE) & LONG(WS_EX_TRANSPARENT) == 0 else { return false }
        var at = RECT(), process: DWORD = 0, cloaked: DWORD = 0
        guard GetWindowRect(window, &at), at.left <= screen.left, at.top <= screen.top, at.right >= screen.right, at.bottom >= screen.bottom else { return false }
        GetWindowThreadProcessId(window, &process)
        guard process != own else { return false }
        // Shown, and yet nowhere: a Store program put away, or on another desktop.
        DwmGetWindowAttribute(window, DWORD(DWMWA_CLOAKED.rawValue), &cloaked, DWORD(MemoryLayout<DWORD>.size))
        return cloaked == 0
    }

    // Interface thread only.
    nonisolated(unsafe) private static var shown: Set<HWND> = [], timer: UINT_PTR = 0
    nonisolated(unsafe) private static var watching: [ObjectIdentifier: () -> Void] = [:]
    nonisolated(unsafe) private static var hook: HWINEVENTHOOK?
    private let interface: WindowsInterface

    /// `changed` on the interface thread, each time another window came in front, of the same program too, or fills the screen over one of ours; until this is let go of.
    public init(interface: WindowsInterface, changed: @escaping () -> Void) {
        self.interface = interface
        let me = ObjectIdentifier(self)
        interface.post {
            Self.watching[me] = changed
            guard Self.hook == nil else { return }
            Self.hook = SetWinEventHook(DWORD(EVENT_SYSTEM_FOREGROUND), DWORD(EVENT_SYSTEM_FOREGROUND), nil, { _, _, _, _, _, _, _ in
                WindowsFront.watching.values.forEach { $0() }
            }, 0, 0, DWORD(WINEVENT_OUTOFCONTEXT))
        }
    }
    deinit {
        let me = ObjectIdentifier(self)
        interface.post {
            Self.watching[me] = nil
            if Self.watching.isEmpty, let hook = Self.hook { UnhookWinEvent(hook); Self.hook = nil }
        }
    }
}
