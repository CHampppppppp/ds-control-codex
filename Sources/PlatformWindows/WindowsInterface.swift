// The interface thread (XP-201): the thread the program starts on, its Win32 message
// loop, and one hidden window that the tray and the system's broadcasts talk to. The runtime's work is not done here.
import DSBase
import Foundation
import PAL
import WinSDK

func wide(_ text: String) -> [WCHAR] { Array(text.utf16) + [0] }

private let runPostedMessage = UINT(WM_APP) + 1
private let windowProcedure: WNDPROC = { window, message, wParam, lParam in
    // One interface for one process: the window procedure is a C function and finds it here.
    guard let interface = WindowsInterface.current else { return DefWindowProcW(window, message, wParam, lParam) }
    return interface.handle(window, message, wParam, lParam)
}

public final class WindowsInterface: @unchecked Sendable {
    /// The window's class name: how another program (the installer) finds a running DS Control. WM_CLOSE to that window asks it to quit.
    public static let windowClass = "DSControl.Interface"
    static let openMessage = RegisterWindowMessageW(wide("DSControl.Open"))
    /// Set before the window exists and read on the interface thread only.
    nonisolated(unsafe) fileprivate static var current: WindowsInterface?

    /// On the interface thread: the program is asked to end from outside (WM_CLOSE), or the session is ending. When it
    /// returns after the latter, the system may end the process.
    public var onQuit: ((_ sessionEnding: Bool) -> Void)?
    /// On the interface thread: DS Control was started again while this one runs (WindowsSingleInstance).
    public var onOpen: (() -> Void)?
    /// A message for a part that lives on this thread; nil when it is not that part's.
    var parts: [(UINT, WPARAM, LPARAM) -> LRESULT?] = []

    private(set) var window: HWND?
    private let posted = Lock(initialState: [() -> Void]())

    /// On the program's first thread. nil when the system gave no window; `GetLastError` says why.
    public init?() {
        precondition(Self.current == nil, "one interface for one process")
        // Before any window: coordinates are physical pixels, on every screen its own scale (design.md §3.2). The
        // manifest says the same; this is for a program built without it.
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))       // PER_MONITOR_AWARE_V2
        Self.current = self
        let instance = GetModuleHandleW(nil), name = wide(Self.windowClass)
        var description = WNDCLASSEXW()
        description.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        description.lpfnWndProc = windowProcedure
        description.hInstance = instance
        let registered = name.withUnsafeBufferPointer { name -> ATOM in
            description.lpszClassName = name.baseAddress
            return RegisterClassExW(&description)
        }
        // An ordinary top-level window that is never shown, not a message-only one: those do not get the broadcasts
        // (TaskbarCreated, WM_ENDSESSION).
        if registered != 0 { window = CreateWindowExW(0, name, name, 0, 0, 0, 0, 0, nil, nil, instance, nil) }
        if window == nil { Self.current = nil; return nil }
    }

    /// Runs the message loop until `quit`.
    public func run() {
        var message = MSG()
        while GetMessageW(&message, nil, 0, 0) {
            TranslateMessage(&message)
            DispatchMessageW(&message)
        }
        if let window { DestroyWindow(window) }
        window = nil
        _ = wide(Self.windowClass).withUnsafeBufferPointer { UnregisterClassW($0.baseAddress, GetModuleHandleW(nil)) }
        Self.current = nil
    }

    /// Any thread. The work runs on the interface thread, also while a menu is open or a window is dragged.
    public func post(_ work: @escaping () -> Void) {
        posted.withLock { $0.append(work) }
        PostMessageW(window, runPostedMessage, 0, 0)
    }

    /// Any thread.
    public func quit() { post { PostQuitMessage(0) } }

    fileprivate func handle(_ window: HWND?, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        if message == Self.openMessage { onOpen?(); return 0 }
        for part in parts { if let answer = part(message, wParam, lParam) { return answer } }
        switch message {
        case runPostedMessage:
            let work = posted.withLock { held -> [() -> Void] in
                defer { held.removeAll() }
                return held
            }
            for item in work { item() }
            return 0
        case UINT(WM_CLOSE):
            onQuit?(false)
            return 0
        case UINT(WM_ENDSESSION):
            if wParam != 0 { onQuit?(true) }
            return 0
        default:
            return DefWindowProcW(window, message, wParam, lParam)
        }
    }
}
