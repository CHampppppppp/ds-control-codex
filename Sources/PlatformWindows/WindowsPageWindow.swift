// A window with one page in it (XP-207): the system's own frame without its title bar, the page up to the top edge as on a
// Mac, with the window's three buttons over its top right corner (2026-12-23). Asked for from
// any thread; the window lives on the interface thread, where `events` are delivered too.
import CWinShim
import DSBase
import Foundation
import WinSDK

nonisolated(unsafe) private var pageWindows: [HWND: WindowsPageWindow] = [:]          // interface thread only
private let pageWindowProcedure: WNDPROC = { window, message, wParam, lParam in
    guard let window, let page = pageWindows[window] else { return DefWindowProcW(window, message, wParam, lParam) }
    return page.handle(window, message, wParam, lParam) ?? DefWindowProcW(window, message, wParam, lParam)
}

public final class WindowsPageWindow: @unchecked Sendable {
    public struct Events {
        /// What the page posted, as JSON.
        public var message: (Data) -> Void
        /// The page wants to go somewhere: false refuses. `reload`: the user asked for the same page again.
        public var starting: (URL, _ reload: Bool) -> Bool
        public var resource: (URL) -> WindowsWebAnswer?
        public var failed: () -> Void, terminated: () -> Void
        /// Shown, restored; hidden, minimized, closed (which only hides it).
        public var visible: (Bool) -> Void
        /// The window became the one the user works in.
        public var activated: () -> Void
        public var retry: () -> Void
        /// Battery saver went on or off; also once when the window is made.
        public var power: () -> Void
        public init(message: @escaping (Data) -> Void, starting: @escaping (URL, Bool) -> Bool, resource: @escaping (URL) -> WindowsWebAnswer?,
                    failed: @escaping () -> Void, terminated: @escaping () -> Void, visible: @escaping (Bool) -> Void,
                    activated: @escaping () -> Void, retry: @escaping () -> Void, power: @escaping () -> Void) {
            self.message = message; self.starting = starting; self.resource = resource; self.failed = failed; self.terminated = terminated
            self.visible = visible; self.activated = activated; self.retry = retry; self.power = power
        }
    }
    private let environment: WindowsWebEnvironment, title: String, size: (Int32, Int32), least: (Int32, Int32), events: Events
    private var interface: WindowsInterface { environment.interface }
    private let active = Lock(initialState: false), number = Lock(initialState: UInt(0))
    // Interface thread only.
    private var window: HWND?, view: WindowsWebView?, notice: [HWND?] = [], shown = false
    private var paper: (UInt8, UInt8, UInt8) = (255, 255, 255), dark = false
    private static let retryButton = 1

    /// Sizes are of the inside, at 96 dots per inch.
    public init(environment: WindowsWebEnvironment, title: String, size: (Int32, Int32), least: (Int32, Int32), events: Events) {
        self.environment = environment; self.title = title; self.size = size; self.least = least; self.events = events
    }

    /// Any thread: it is in front of everything and not minimized.
    public var inFront: Bool { active.withLock { $0 } }

    /// Any thread: some of it can be seen.
    public var seen: Bool { number.withLock { HWND(bitPattern: $0) }.map { ds5_window_seen(UnsafeMutableRawPointer($0)) != 0 } ?? false }

    public func show() {
        interface.post { [self] in
            guard let window = window ?? make() else { return }
            if !IsWindowVisible(window) { ShowWindow(window, SW_SHOW) }
            if ds5_window_front(UnsafeMutableRawPointer(window)) == 0 { SetForegroundWindow(window) }
            tell(true)
        }
    }
    /// Interface thread only: what a panel belongs to.
    public var handle: HWND? { window }
    public func minimize() { interface.post { [self] in if let window { ShowWindow(window, SW_MINIMIZE) } } }
    /// Ends the page that is there and starts a new one, each of `scripts` run before its own.
    public func load(_ url: String, filter: String, scripts: [String]) {
        interface.post { [self] in
            guard let window = window ?? make() else { return }
            end()
            // What a view that has been ended still says is not heard.
            var mine: WindowsWebView?
            func current(_ body: @escaping () -> Void) -> () -> Void { { [weak self] in if let self, let mine, self.view === mine { body() } } }
            let events = events
            let view = WindowsWebView(environment, in: window, scripts: scripts, filter: filter, start: .url(url), background: paper, events: .init(
                message: { data in current { events.message(data) }() }, starting: events.starting, resource: events.resource,
                failed: { [weak self] in self?.interface.post(current { events.failed() }) },
                terminated: { [weak self] in self?.interface.post(current { events.terminated() }) }, loaded: { [weak self] in self?.interface.post { self?.fit() } }))
            mine = view
            self.view = view
            view.show(shown)
            fit()
        }
    }
    /// `done` on the interface thread, with the value as JSON; nil when it could not run, never when the page is gone.
    public func run(_ script: String, _ done: ((Data?) -> Void)? = nil) {
        interface.post { [self] in if let view { view.run(script, done) } }
    }
    /// The frame and what shows before the page paints.
    public func dress(paper: (UInt8, UInt8, UInt8), dark: Bool) {
        interface.post { [self] in
            self.paper = paper; self.dark = dark
            view?.paint(paper)
            frame()
        }
    }
    /// The page is gone: a line of text and a button in its place.
    public func fail(text: String, button: String) {
        interface.post { [self] in
            guard let window else { return }
            end()
            let instance = GetModuleHandleW(nil)
            let label = CreateWindowExW(0, wide("STATIC"), wide(text), DWORD(WS_CHILD | WS_VISIBLE | SS_CENTER), 0, 0, 0, 0, window, nil, instance, nil)
            let press = CreateWindowExW(0, wide("BUTTON"), wide(button), DWORD(WS_CHILD | WS_VISIBLE | WS_TABSTOP), 0, 0, 0, 0, window,
                                        HMENU(bitPattern: Self.retryButton), instance, nil)
            notice = [label, press]
            var metrics = NONCLIENTMETRICSW()
            metrics.cbSize = UINT(MemoryLayout<NONCLIENTMETRICSW>.size)
            if SystemParametersInfoForDpi(UINT(SPI_GETNONCLIENTMETRICS), metrics.cbSize, &metrics, 0, GetDpiForWindow(window)), let font = CreateFontIndirectW(&metrics.lfMessageFont) {
                for part in notice { SendMessageW(part, UINT(WM_SETFONT), WPARAM(UInt(bitPattern: font)), 1) }
            }
            fit()
            SetFocus(press)
        }
    }
    /// Before the program ends.
    public func close() {
        interface.post { [self] in
            end()
            if let window { pageWindows[window] = nil; DestroyWindow(window) }
            window = nil; strip = nil; number.withLock { $0 = 0 }
        }
    }

    /// What the page's top bar asks for while the button of the mouse is down.
    public enum Take: Sendable { case move, top, zoom }
    public func take(_ what: Take) {
        interface.post { [self] in
            guard let window else { return }
            if what == .zoom { ShowWindow(window, IsZoomed(window) ? SW_RESTORE : SW_MAXIMIZE); return }
            // Let go in the meantime: nothing to drag.
            guard GetAsyncKeyState(GetSystemMetrics(SM_SWAPBUTTON) != 0 ? VK_RBUTTON : VK_LBUTTON) < 0, what == .move || !IsZoomed(window) else { return }
            ReleaseCapture()
            SendMessageW(window, UINT(WM_NCLBUTTONDOWN), WPARAM(what == .move ? HTCAPTION : HTTOP), 0)
        }
    }

    // MARK: The window's buttons

    /// How wide the three are, in points of the page.
    public static let buttons: Int32 = 138
    private var under: (UInt8, UInt8, UInt8)?
    /// The page's colour under them; nil: the window's own.
    public func stand(on colour: (UInt8, UInt8, UInt8)?) {
        interface.post { [self] in under = colour; if let strip { InvalidateRect(strip, nil, false) } }
    }
    private var strip: HWND?, over = -1, down = -1
    private static let stripRegistered: Bool = {
        let name = wide("DSControl.PageButtons")
        var description = WNDCLASSEXW()
        description.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        description.lpfnWndProc = { strip, message, wParam, lParam in
            guard let strip, let parent = GetParent(strip), let page = pageWindows[parent] else { return DefWindowProcW(strip, message, wParam, lParam) }
            return page.button(strip, message, lParam) ?? DefWindowProcW(strip, message, wParam, lParam)
        }
        description.hInstance = GetModuleHandleW(nil)
        description.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))         // IDC_ARROW
        return name.withUnsafeBufferPointer { description.lpszClassName = $0.baseAddress; return RegisterClassExW(&description) != 0 }
    }()
    private func button(_ strip: HWND, _ message: UINT, _ lParam: LPARAM) -> LRESULT? {
        var inside = RECT()
        GetClientRect(strip, &inside)
        let x = Int32(Int16(truncatingIfNeeded: lParam)), y = Int32(Int16(truncatingIfNeeded: lParam >> 16))
        let at = x >= 0 && x < inside.right && y >= 0 && y < inside.bottom ? Int(x * 3 / max(1, inside.right)) : -1
        func set(_ over: Int, _ down: Int) {
            guard over != self.over || down != self.down else { return }
            self.over = over; self.down = down
            InvalidateRect(strip, nil, false)
        }
        switch message {
        case UINT(WM_MOUSEMOVE):
            var leave = TRACKMOUSEEVENT(cbSize: DWORD(MemoryLayout<TRACKMOUSEEVENT>.size), dwFlags: DWORD(TME_LEAVE), hwndTrack: strip, dwHoverTime: 0)
            TrackMouseEvent(&leave)
            set(at, down)
        case UINT(WM_MOUSELEAVE): set(-1, down)
        case UINT(WM_LBUTTONDOWN):
            SetCapture(strip)
            set(at, at)
        case UINT(WM_LBUTTONUP):
            let pressed = down
            set(at, -1)
            ReleaseCapture()
            guard let window, at >= 0, at == pressed else { return 0 }
            let command = at == 0 ? SC_MINIMIZE : at == 2 ? SC_CLOSE : IsZoomed(window) ? SC_RESTORE : SC_MAXIMIZE
            PostMessageW(window, UINT(WM_SYSCOMMAND), WPARAM(command), 0)
        case UINT(WM_ERASEBKGND): return 1
        case UINT(WM_PAINT):
            var paint = PAINTSTRUCT()
            guard let context = BeginPaint(strip, &paint) else { return 0 }
            draw(context, inside)
            EndPaint(strip, &paint)
        default: return nil
        }
        return 0
    }
    private func draw(_ context: HDC, _ inside: RECT) {
        func mixed(_ part: Double) -> COLORREF {
            let ground = under ?? paper, ink = Int(ground.0) * 3 + Int(ground.1) * 6 + Int(ground.2) < 1280 ? 255.0 : 0
            func one(_ value: UInt8) -> COLORREF { COLORREF((Double(value) * (1 - part) + ink * part).rounded()) }
            return one(ground.0) | one(ground.1) << 8 | one(ground.2) << 16
        }
        let dpi = window.map { Int32(GetDpiForWindow($0)) } ?? 96
        // Windows 11's own icon font, else Windows 10's.
        let font = CreateFontW(-MulDiv(10, dpi, 96), 0, 0, 0, FW_NORMAL, 0, 0, 0, DWORD(DEFAULT_CHARSET), 0, 0, DWORD(CLEARTYPE_QUALITY), 0, wide(Self.icons)), old = SelectObject(context, font)
        SetBkMode(context, TRANSPARENT)
        let signs: [WCHAR] = [0xE921, window.map { IsZoomed($0) } == true ? 0xE923 : 0xE922, 0xE8BB]
        for (index, sign) in signs.enumerated() {
            var part = RECT(left: inside.right * Int32(index) / 3, top: 0, right: inside.right * Int32(index + 1) / 3, bottom: inside.bottom), letter = [sign, 0]
            let hot = over == index && (down < 0 || down == index), close = hot && index == 2
            let brush = CreateSolidBrush(close ? 0x1C2BC4 : hot ? mixed(down == index ? 0.12 : 0.07) : mixed(0))
            FillRect(context, &part, brush)
            DeleteObject(brush)
            SetTextColor(context, close ? 0xFFFFFF : mixed(0.85))
            DrawTextW(context, &letter, 1, &part, UINT(DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX))
        }
        SelectObject(context, old)
        DeleteObject(font)
    }
    private static let icons = GetFileAttributesW(wide((ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\Fonts\\SegoeIcons.ttf")) == INVALID_FILE_ATTRIBUTES ? "Segoe MDL2 Assets" : "Segoe Fluent Icons"

    /// The window's frame around an inside of that size: no title bar.
    private static func around(_ width: Int32, _ height: Int32, _ dpi: UINT) -> RECT {
        var frame = RECT(left: 0, top: 0, right: MulDiv(width, Int32(dpi), 96), bottom: MulDiv(height, Int32(dpi), 96))
        AdjustWindowRectExForDpi(&frame, DWORD(WS_OVERLAPPEDWINDOW), false, 0, dpi)
        frame.top = 0
        return frame
    }

    // MARK: Interface thread

    private func end() {
        view?.close(); view = nil
        for part in notice { DestroyWindow(part) }
        notice = []
    }

    private static let registered: Bool = {
        let name = wide("DSControl.Page")
        var description = WNDCLASSEXW()
        description.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        description.lpfnWndProc = pageWindowProcedure
        description.hInstance = GetModuleHandleW(nil)
        description.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))         // IDC_ARROW
        description.hIcon = programIcon(GetSystemMetrics(SM_CXICON), GetSystemMetrics(SM_CYICON))
        description.hIconSm = programIcon(GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON))
        return name.withUnsafeBufferPointer { description.lpszClassName = $0.baseAddress; return RegisterClassExW(&description) != 0 }
    }()

    private func make() -> HWND? {
        guard Self.registered else { return nil }
        // In the middle of the screen the pointer is on, no larger than what is free there.
        var at = POINT(), info = MONITORINFO(), scaleX: UINT = 96, scaleY: UINT = 96
        GetCursorPos(&at)
        let monitor = MonitorFromPoint(at, DWORD(MONITOR_DEFAULTTOPRIMARY))
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        GetMonitorInfoW(monitor, &info)
        _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &scaleX, &scaleY)
        let frame = Self.around(size.0, size.1, scaleX), style = DWORD(WS_OVERLAPPEDWINDOW)
        let free = info.rcWork, width = min(frame.right - frame.left, free.right - free.left), height = min(frame.bottom - frame.top, free.bottom - free.top)
        guard let made = CreateWindowExW(0, wide("DSControl.Page"), wide(title), style, free.left + (free.right - free.left - width) / 2,
                                         free.top + (free.bottom - free.top - height) / 2, width, height, nil, nil, GetModuleHandleW(nil), nil) else { return nil }
        window = made; number.withLock { $0 = UInt(bitPattern: made) }
        pageWindows[made] = self
        _ = ds5_power_watch(UnsafeMutableRawPointer(made))
        // The title bar goes (WM_NCCALCSIZE) once the window is known here.
        SetWindowPos(made, nil, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))
        if Self.stripRegistered {
            // Clipped by nothing and on top of the page's own window, which is made later: `fit` puts it there again.
            strip = CreateWindowExW(0, wide("DSControl.PageButtons"), wide(""), DWORD(WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS), 0, 0, 0, 0, made, nil, GetModuleHandleW(nil), nil)
        }
        self.frame()
        return made
    }

    /// The frame, and the buttons: dark or light with the theme.
    private func frame() {
        guard let window else { return }
        var dark: WindowsBool = self.dark ? true : false
        var colour = COLORREF(paper.0) | COLORREF(paper.1) << 8 | COLORREF(paper.2) << 16
        DwmSetWindowAttribute(window, DWORD(20), &dark, DWORD(MemoryLayout<WindowsBool>.size))                  // DWMWA_USE_IMMERSIVE_DARK_MODE
        DwmSetWindowAttribute(window, DWORD(35), &colour, DWORD(MemoryLayout<COLORREF>.size))                   // DWMWA_CAPTION_COLOR
        InvalidateRect(window, nil, true)
        if let strip { InvalidateRect(strip, nil, false) }
    }

    private func fit() {
        guard let window else { return }
        var inside = RECT()
        GetClientRect(window, &inside)
        view?.place(inside)
        if let strip {
            let dpi = Int32(GetDpiForWindow(window)), width = MulDiv(Self.buttons, dpi, 96)
            SetWindowPos(strip, nil, inside.right - width, 0, width, MulDiv(32, dpi, 96), UINT(SWP_NOACTIVATE))          // nil: on top
        }
        guard notice.count == 2 else { return }
        let dpi = Int32(GetDpiForWindow(window)), middle = inside.bottom / 2, wide = MulDiv(140, dpi, 96)
        MoveWindow(notice[0], 0, middle - MulDiv(30, dpi, 96), inside.right, MulDiv(24, dpi, 96), true)
        MoveWindow(notice[1], (inside.right - wide) / 2, middle + MulDiv(8, dpi, 96), wide, MulDiv(32, dpi, 96), true)
    }

    private func tell(_ visible: Bool) {
        guard visible != shown else { return }
        shown = visible
        view?.show(visible)
        if !visible { active.withLock { $0 = false } }
        events.visible(visible)
    }

    fileprivate func handle(_ window: HWND, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_NCCALCSIZE) where wParam != 0:
            // The system's frame at the sides and below; above, the page goes to the edge. As large as the screen, the frame
            // hangs over it on every side, and there it is taken off.
            guard let size = UnsafeMutablePointer<NCCALCSIZE_PARAMS>(bitPattern: Int(lParam)) else { return nil }
            let top = size.pointee.rgrc.0.top, answer = DefWindowProcW(window, message, wParam, lParam), dpi = GetDpiForWindow(window)
            size.pointee.rgrc.0.top = top + (IsZoomed(window) ? GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi) : 0)
            return answer
        case UINT(WM_SIZE):
            if wParam == WPARAM(SIZE_MINIMIZED) { tell(false) } else { fit(); if IsWindowVisible(window) { tell(true) } }
            return 0
        case UINT(WM_MOVE):
            view?.moved()
            return 0
        case UINT(WM_DPICHANGED):
            if let to = UnsafePointer<RECT>(bitPattern: Int(lParam))?.pointee {
                SetWindowPos(window, nil, to.left, to.top, to.right - to.left, to.bottom - to.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            }
            return 0
        case UINT(WM_GETMINMAXINFO):
            guard let limits = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(lParam)) else { return nil }
            let dpi = GetDpiForWindow(window)
            let frame = Self.around(least.0, least.1, dpi)
            limits.pointee.ptMinTrackSize = POINT(x: frame.right - frame.left, y: frame.bottom - frame.top)
            return 0
        case UINT(WM_ACTIVATE):
            let now = wParam & 0xFFFF != 0 && wParam >> 16 == 0
            active.withLock { $0 = now }
            if now { events.activated() }
            return nil                       // the system then moves the keyboard here: WM_SETFOCUS
        case UINT(WM_SETFOCUS):
            view?.focus()
            return 0
        case UINT(WM_POWERBROADCAST) where Int32(truncatingIfNeeded: wParam) == PBT_POWERSETTINGCHANGE:
            events.power()                   // the only setting `ds5_power_watch` asks for
            return 1
        case UINT(WM_ERASEBKGND):
            var inside = RECT()
            GetClientRect(window, &inside)
            let brush = CreateSolidBrush(COLORREF(paper.0) | COLORREF(paper.1) << 8 | COLORREF(paper.2) << 16)
            FillRect(HDC(bitPattern: UInt(wParam)), &inside, brush)
            DeleteObject(brush)
            return 1
        case UINT(WM_COMMAND):
            if Int(wParam & 0xFFFF) == Self.retryButton { events.retry() }
            return 0
        case UINT(WM_CLOSE):
            // The program stays in the notification area.
            ShowWindow(window, SW_HIDE)
            tell(false)
            return 0
        default: return nil
        }
    }
}

/// The program's own icon at a size; the system's plain one in a build without resources. Shared: neither is freed.
func programIcon(_ width: Int32, _ height: Int32) -> HICON? {
    let own = LoadImageW(GetModuleHandleW(nil), UnsafePointer<WCHAR>(bitPattern: 1), UINT(IMAGE_ICON), width, height, UINT(LR_SHARED))
    if let own { return own.assumingMemoryBound(to: HICON__.self) }
    return LoadIconW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))              // IDI_APPLICATION
}
