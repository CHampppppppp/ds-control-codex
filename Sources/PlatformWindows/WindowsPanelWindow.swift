// A window with one page that the user works in (`PagePanel`, PAL): over the other windows, without a title bar, with the
// keyboard in the page while it is open. Clear, or a card whose margin round the page moves it and whose edges size it. Asked
// for from any thread; it lives on the interface thread, where `events` are delivered too.
import CWinShim
import DSBase
import Foundation
import WinSDK

nonisolated(unsafe) private var panelWindows: [HWND: WindowsPanelWindow] = [:]        // interface thread only
private let panelWindowProcedure: WNDPROC = { window, message, wParam, lParam in
    guard let window, let panel = panelWindows[window] else { return DefWindowProcW(window, message, wParam, lParam) }
    return panel.handle(window, message, wParam, lParam) ?? DefWindowProcW(window, message, wParam, lParam)
}

public final class WindowsPanelWindow: @unchecked Sendable {
    public typealias Colour = (UInt8, UInt8, UInt8)
    public struct Events {
        /// What the page posted, as JSON.
        public var message: (Data) -> Void
        public var resource: (URL) -> WindowsWebAnswer?
        /// The page's process went: it is not loaded again by itself.
        public var terminated: () -> Void
        /// The user asks to close it (Alt+F4); it stays until `hide`.
        public var closing: () -> Void
        /// The user moved or sized it: where it stands, in desktop pixels.
        public var moved: (CGRect) -> Void
        public init(message: @escaping (Data) -> Void, resource: @escaping (URL) -> WindowsWebAnswer?, terminated: @escaping () -> Void, closing: @escaping () -> Void,
                    moved: @escaping (CGRect) -> Void) {
            self.message = message; self.resource = resource; self.terminated = terminated; self.closing = closing; self.moved = moved
        }
    }
    /// Nothing of the window is seen but what the page draws (AIDA). In points of the page, from the window's top left.
    public struct Clear {
        /// Where the pointer meets the page: elsewhere it goes through.
        public var solid: [CGRect]
        /// The window is dragged by this.
        public var handle: CGRect
        public init(solid: [CGRect], handle: CGRect) { self.solid = solid; self.handle = handle }
    }
    /// The ground round the page, and how small the user can make the window; at 96 dots per inch.
    public struct Card {
        public var margin: Int32, least: (Int32, Int32)
        public init(margin: Int32, least: (Int32, Int32)) { self.margin = margin; self.least = least }
    }
    private let clear: Clear?, card: Card?
    private var grip: HWND?         // interface thread only
    private let environment: WindowsWebEnvironment, title: String, size: (Int32, Int32), events: Events
    private var interface: WindowsInterface { environment.interface }
    private let shown = Lock(initialState: false), active = Lock(initialState: false)
    // Interface thread only.
    private var window: HWND?, view: WindowsWebView?, before: HWND?
    private var paper: Colour = (255, 255, 255), dark = false
    private static let edge: Int32 = 6

    /// Sizes at 96 dots per inch. `clear` or `card`.
    public init(environment: WindowsWebEnvironment, title: String, size: (Int32, Int32), events: Events, clear: Clear? = nil, card: Card? = nil) {
        self.clear = clear; self.card = card
        self.environment = environment; self.title = title; self.size = size; self.events = events
    }

    public var visible: Bool { shown.withLock { $0 } }
    /// The keyboard is in it.
    public var focused: Bool { visible && active.withLock { $0 } }
    /// Interface thread only: the one in front, for a file panel to belong to.
    public static var front: HWND? { GetForegroundWindow().flatMap { panelWindows[$0] == nil ? nil : $0 } }

    private var passing = false, ways = 0, moving = false          // interface thread only
    /// In desktop pixels.
    public func put(_ frame: CGRect) {
        interface.post { [self] in
            guard let window = window ?? make() else { return }
            let x = Int32(frame.minX.rounded()), y = Int32(frame.minY.rounded()), quiet = UINT(SWP_NOACTIVATE | SWP_NOZORDER)
            // First there: a screen with another scale changes its size.
            SetWindowPos(window, nil, x, y, 0, 0, quiet | UINT(SWP_NOSIZE))
            SetWindowPos(window, nil, x, y, Int32(frame.width.rounded()), Int32(frame.height.rounded()), quiet)
        }
    }
    /// Where it stands, with the keyboard in the page.
    public func present() {
        shown.withLock { $0 = true }
        interface.post { [self] in
            guard let window = window ?? make() else { return }
            passing = false
            let front = GetForegroundWindow()
            if front != window { before = front }
            WindowsFront.lift(window, showing: true)
            fit()
            view?.show(true)
            if ds5_window_front(UnsafeMutableRawPointer(window)) == 0 { SetForegroundWindow(window) }
            view?.focus()
        }
    }
    /// Over everything there now again, the keyboard where it is; not on its way out. Not while the user types in it and nothing
    /// covers it either: the input method's window is over it.
    public func rise() {
        interface.post { [self] in
            guard let window, visible, IsWindowVisible(window), GetForegroundWindow() != window || WindowsFront.covered(window) else { return }
            WindowsFront.lift(window, showing: false)
        }
    }
    /// The window that was in front before gets the keyboard, the pointer goes through this one, and it can still be seen.
    public func handBack() {
        shown.withLock { $0 = false }
        interface.post { [self] in
            guard let window else { return }
            passing = true
            through(true)
            if GetForegroundWindow() == window, let before, IsWindow(before), IsWindowVisible(before) { SetForegroundWindow(before) }
            before = nil
        }
    }
    public func fade(_ alpha: Double) {
        interface.post { [self] in if let window, clear != nil { SetLayeredWindowAttributes(window, 0, BYTE((max(0, min(1, alpha)) * 255).rounded()), DWORD(LWA_ALPHA)) } }
    }
    /// With the screen's own beat; a frame of another height cuts the page or gives it back. `done` on the interface thread.
    public func animate(_ path: @escaping (Double) -> (CGRect, Double)?, _ done: @escaping () -> Void) {
        interface.post { [self] in
            ways += 1; moving = true
            step(ways, Self.now(), path, done)
        }
    }
    private func step(_ way: Int, _ began: Double, _ path: @escaping (Double) -> (CGRect, Double)?, _ done: @escaping () -> Void) {
        guard way == ways, let window else { return }
        guard let (frame, alpha) = path(Self.now() - began) else { moving = false; done(); return }
        SetWindowPos(window, nil, Int32(frame.minX.rounded()), Int32(frame.minY.rounded()), Int32(frame.width.rounded()), Int32(frame.height.rounded()), UINT(SWP_NOACTIVATE | SWP_NOZORDER))
        SetLayeredWindowAttributes(window, 0, BYTE((max(0, min(1, alpha)) * 255).rounded()), DWORD(LWA_ALPHA))
        let interface = interface
        Thread { [weak self] in
            DwmFlush()
            interface.post { self?.step(way, began, path, done) }
        }.start()
    }

    /// The window that was in front before gets the keyboard back.
    public func hide() {
        shown.withLock { $0 = false }
        interface.post { [self] in
            guard let window else { return }
            if GetForegroundWindow() == window, let before, IsWindow(before), IsWindowVisible(before) { SetForegroundWindow(before) }
            before = nil
            ShowWindow(window, SW_HIDE)
            view?.show(false)
        }
    }
    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }
    /// The keyboard into the page.
    public func focus() { interface.post { [self] in view?.focus() } }
    /// Ends the page that is there and starts a new one, each of `scripts` run before its own. `loaded` on the interface thread.
    public func load(_ url: String, filter: String, scripts: [String], loaded: @escaping () -> Void) {
        interface.post { [self] in
            guard let window = window ?? make() else { return }
            view?.close()
            let events = events, clear = clear
            let view = WindowsWebView(environment, in: window, scripts: scripts, filter: filter, start: .url(url), background: clear == nil ? paper : nil, events: .init(
                message: events.message, starting: { asked, _ in asked.absoluteString == url }, resource: events.resource, failed: {},
                terminated: { [interface] in interface.post { events.terminated() } }, loaded: { [weak self] in
                    self?.raise()
                    // `present` came before there was a page to give the keyboard to.
                    if let self, visible, GetForegroundWindow() == window { self.view?.focus() }
                    loaded()
                }))
            self.view = view
            view.show(visible)
            fit()
        }
    }
    public func unload() { interface.post { [self] in view?.close(); view = nil } }
    /// `done` on the interface thread, with the value as JSON; nil when it could not run.
    public func run(_ script: String, _ done: ((Data?) -> Void)? = nil) { interface.post { [self] in if let view { view.run(script, done) } else { done?(nil) } } }
    /// A card's ground.
    public func dress(paper: Colour, dark: Bool) {
        interface.post { [self] in
            self.paper = paper; self.dark = dark
            guard clear == nil else { return }
            view?.paint(paper)
            frame()
        }
    }
    public func close() {
        shown.withLock { $0 = false }
        interface.post { [self] in
            view?.close(); view = nil
            grip = nil
            if let window { panelWindows[window] = nil; DestroyWindow(window) }
            window = nil
        }
    }

    // MARK: Interface thread

    // The clear one

    private func scaled(_ rect: CGRect) -> RECT {
        RECT(left: pixels(Int32(rect.minX)), top: pixels(Int32(rect.minY)), right: pixels(Int32(rect.maxX)), bottom: pixels(Int32(rect.maxY)))
    }
    /// The page's own window takes every click over the whole of it. The handle is a window over that, as good as clear.
    private func raise() {
        guard let clear, let window else { return }
        if grip == nil {
            grip = CreateWindowExW(DWORD(WS_EX_LAYERED | WS_EX_NOACTIVATE), wide("DSControl.PanelGrip"), wide(""), DWORD(WS_CHILD | WS_VISIBLE), 0, 0, 0, 0, window, nil, GetModuleHandleW(nil), nil)
            if let grip { SetLayeredWindowAttributes(grip, 0, 1, DWORD(LWA_ALPHA)) }
        }
        let at = scaled(clear.handle)
        if let grip { SetWindowPos(grip, nil, at.left, at.top, at.right - at.left, at.bottom - at.top, UINT(SWP_NOACTIVATE)) }     // nil: on top
    }
    private static let watch: UINT_PTR = 1
    /// The pointer goes through the window or meets it.
    private func through(_ on: Bool) {
        guard let window else { return }
        let style = GetWindowLongPtrW(window, GWL_EXSTYLE), wanted = on ? style | LONG_PTR(WS_EX_TRANSPARENT) : style & ~LONG_PTR(WS_EX_TRANSPARENT)
        if style != wanted { SetWindowLongPtrW(window, GWL_EXSTYLE, wanted) }
    }
    private func watchPointer() {
        guard let clear, let window, GetAsyncKeyState(VK_LBUTTON) >= 0 else { return }
        var at = POINT()
        guard GetCursorPos(&at), ScreenToClient(window, &at) else { return }
        through(!clear.solid.contains { var rect = scaled($0); return PtInRect(&rect, at) })
    }

    private static let gripRegistered: Bool = {
        let name = wide("DSControl.PanelGrip")
        var description = WNDCLASSEXW()
        description.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        description.lpfnWndProc = { window, message, wParam, lParam in
            if message == UINT(WM_LBUTTONDOWN), let parent = GetParent(window) {
                ReleaseCapture()
                SendMessageW(parent, UINT(WM_NCLBUTTONDOWN), WPARAM(HTCAPTION), 0)
                return 0
            }
            return DefWindowProcW(window, message, wParam, lParam)
        }
        description.hInstance = GetModuleHandleW(nil)
        description.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))         // IDC_ARROW
        return name.withUnsafeBufferPointer { description.lpszClassName = $0.baseAddress; return RegisterClassExW(&description) != 0 }
    }()

    private static let registered: Bool = {
        let name = wide("DSControl.Panel")
        var description = WNDCLASSEXW()
        description.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        description.lpfnWndProc = panelWindowProcedure
        description.hInstance = GetModuleHandleW(nil)
        description.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))         // IDC_ARROW
        return name.withUnsafeBufferPointer { description.lpszClassName = $0.baseAddress; return RegisterClassExW(&description) != 0 }
    }()
    private func make() -> HWND? {
        guard Self.registered else { return nil }
        let dpi = Int32(GetDpiForSystem())
        if clear != nil {
            // No surface of its own, or it comes out black (WindowsOverlay); layered, so that the pointer can go through.
            guard Self.gripRegistered, let made = CreateWindowExW(WindowsFront.style | DWORD(WS_EX_NOREDIRECTIONBITMAP | WS_EX_LAYERED), wide("DSControl.Panel"), wide(title),
                                                                  DWORD(bitPattern: Int32(bitPattern: 0x8000_0000)), 0, 0, MulDiv(size.0, dpi, 96), MulDiv(size.1, dpi, 96), nil, nil, GetModuleHandleW(nil), nil) else { return nil }
            SetLayeredWindowAttributes(made, 0, 255, DWORD(LWA_ALPHA))
            window = made; panelWindows[made] = self
            SetTimer(made, Self.watch, 40, nil)
            return made
        }
        // The sizing frame gives it the system's shadow and round corners; WM_NCCALCSIZE takes the frame itself away.
        let style = DWORD(bitPattern: Int32(bitPattern: 0x8000_0000)) | DWORD(WS_THICKFRAME)
        guard let made = CreateWindowExW(WindowsFront.style, wide("DSControl.Panel"), wide(title), style, 0, 0,
                                         MulDiv(size.0, dpi, 96), MulDiv(size.1, dpi, 96), nil, nil, GetModuleHandleW(nil), nil) else { return nil }
        window = made
        panelWindows[made] = self
        var round: DWORD = 2                                                                                      // DWMWCP_ROUND
        DwmSetWindowAttribute(made, DWORD(33), &round, DWORD(MemoryLayout<DWORD>.size))                          // DWMWA_WINDOW_CORNER_PREFERENCE
        SetWindowPos(made, nil, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))
        frame()
        return made
    }
    private func frame() {
        guard let window else { return }
        var dark: WindowsBool = self.dark ? true : false
        DwmSetWindowAttribute(window, DWORD(20), &dark, DWORD(MemoryLayout<WindowsBool>.size))                    // DWMWA_USE_IMMERSIVE_DARK_MODE
        InvalidateRect(window, nil, true)
    }
    private func pixels(_ value: Int32) -> Int32 { window.map { MulDiv(value, Int32(GetDpiForWindow($0)), 96) } ?? value }

    /// The page inside the margin.
    private func fit() {
        guard let window, !moving else { return }
        var inside = RECT()
        GetClientRect(window, &inside)
        if clear != nil { view?.place(inside); raise(); return }
        let margin = pixels(card?.margin ?? 0)
        view?.place(RECT(left: margin, top: margin, right: inside.right - margin, bottom: inside.bottom - margin))
    }
    private static func reference(_ colour: Colour) -> COLORREF { COLORREF(colour.0) | COLORREF(colour.1) << 8 | COLORREF(colour.2) << 16 }

    /// The edges size it, the rest of its own ground moves it.
    private func part(_ window: HWND, _ lParam: LPARAM) -> LRESULT {
        var frame = RECT()
        GetWindowRect(window, &frame)
        let x = Int32(Int16(truncatingIfNeeded: lParam)), y = Int32(Int16(truncatingIfNeeded: lParam >> 16)), edge = pixels(Self.edge)
        let left = x < frame.left + edge, right = x >= frame.right - edge, top = y < frame.top + edge, bottom = y >= frame.bottom - edge
        switch (left, right, top, bottom) {
        case (true, _, true, _): return LRESULT(HTTOPLEFT)
        case (_, true, true, _): return LRESULT(HTTOPRIGHT)
        case (true, _, _, true): return LRESULT(HTBOTTOMLEFT)
        case (_, true, _, true): return LRESULT(HTBOTTOMRIGHT)
        case (true, _, _, _): return LRESULT(HTLEFT)
        case (_, true, _, _): return LRESULT(HTRIGHT)
        case (_, _, true, _): return LRESULT(HTTOP)
        case (_, _, _, true): return LRESULT(HTBOTTOM)
        default: return LRESULT(HTCAPTION)
        }
    }

    fileprivate func handle(_ window: HWND, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_NCCALCSIZE): return wParam != 0 ? 0 : nil
        case UINT(WM_TIMER) where wParam == WPARAM(Self.watch):
            if visible, !passing { watchPointer() }
            return 0
        case UINT(WM_NCHITTEST): return clear != nil ? LRESULT(HTCLIENT) : part(window, lParam)
        case UINT(WM_NCACTIVATE): return DefWindowProcW(window, message, wParam, -1)                 // no old frame drawn over it
        case UINT(WM_SIZE):
            fit()
            InvalidateRect(window, nil, true)
            return 0
        case UINT(WM_MOVE):
            view?.moved()
            return 0
        case UINT(WM_EXITSIZEMOVE):
            var frame = RECT()
            if GetWindowRect(window, &frame) { events.moved(CGRect(x: Double(frame.left), y: Double(frame.top), width: Double(frame.right - frame.left), height: Double(frame.bottom - frame.top))) }
            return 0
        case UINT(WM_DPICHANGED):
            if let to = UnsafePointer<RECT>(bitPattern: Int(lParam))?.pointee {
                SetWindowPos(window, nil, to.left, to.top, to.right - to.left, to.bottom - to.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            }
            return 0
        case UINT(WM_GETMINMAXINFO):
            guard let least = card?.least, let limits = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(lParam)) else { return nil }
            limits.pointee.ptMinTrackSize = POINT(x: pixels(least.0), y: pixels(least.1))
            return 0
        case UINT(WM_ACTIVATE):
            let now = wParam & 0xFFFF != 0 && wParam >> 16 == 0
            active.withLock { $0 = now }
            return nil                       // the system then moves the keyboard here: WM_SETFOCUS
        case UINT(WM_SETFOCUS):
            view?.focus()
            return 0
        case UINT(WM_ERASEBKGND):
            if clear != nil { return 1 }
            var inside = RECT()
            GetClientRect(window, &inside)
            let brush = CreateSolidBrush(Self.reference(paper))
            FillRect(HDC(bitPattern: UInt(wParam)), &inside, brush)
            DeleteObject(brush)
            return 1
        case UINT(WM_CLOSE):
            events.closing()
            return 0
        default: return nil
        }
    }
}
