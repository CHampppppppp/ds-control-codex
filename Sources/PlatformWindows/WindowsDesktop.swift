// The Windows half of PAL's Screens and SessionEvents (XP-205; the session is XP-208's too, but the injector may not send
// anything into a locked one). Both listen on the interface thread's hidden window and tell the engine.
import CWinShim
import DSBase
import Foundation
import PAL
import WinSDK

/// Who is told, and in which order. Any thread adds and removes; they are called on the engine.
final class Listeners<Event>: @unchecked Sendable {
    private let engine: any EngineLoop
    private let all = Lock(initialState: (next: 0, calls: [Int: (Event) -> Void]()))
    init(_ engine: any EngineLoop) { self.engine = engine }

    func add(_ call: @escaping (Event) -> Void) -> Cancellation {
        let key = all.withLock { all -> Int in
            all.next += 1
            all.calls[all.next] = call
            return all.next
        }
        return Cancellation { [weak self] in
            let gone = self?.all.withLock { $0.calls.removeValue(forKey: key) }
            _ = gone
        }
    }
    func tell(_ event: Event) {
        engine.post { [self] in
            for key in all.withLock({ $0.calls.keys.sorted() }) { all.withLock { $0.calls[key] }?(event) }
        }
    }
}

public final class WindowsScreens: Screens, @unchecked Sendable {
    private let listeners: Listeners<Void>
    /// Asked for at every move of the pointer, so what the system said is kept until it says something changed.
    private let known = Lock(initialState: [Screen]?.none)

    /// On the interface thread, before it runs.
    public init(interface: WindowsInterface, engine: any EngineLoop) {
        listeners = Listeners(engine)
        interface.parts.append { [weak self] message, wParam, _ in
            // The resolution, the arrangement or a scale; and the taskbar's place, which is a setting.
            if message == UINT(WM_DISPLAYCHANGE) || (message == UINT(WM_SETTINGCHANGE) && wParam == WPARAM(SPI_SETWORKAREA)) { self?.look() }
            return nil
        }
    }

    public var all: [Screen] {
        if let screens = known.withLock({ $0 }) { return screens }
        let screens = Self.now()
        known.withLock { $0 = screens }
        return screens
    }
    public func onChange(_ changed: @escaping () -> Void) -> Cancellation { listeners.add { _ in changed() } }

    private func look() {
        let screens = Self.now()
        let changed = known.withLock { known -> Bool in
            defer { known = screens }
            return known != screens
        }
        if changed { listeners.tell(()) }
    }

    private final class Found { var screens: [Screen] = [] }
    static func now() -> [Screen] {
        let found = Found()
        EnumDisplayMonitors(nil, nil, { monitor, _, _, context in
            var info = MONITORINFOEXW()
            info.cbSize = DWORD(MemoryLayout<MONITORINFOEXW>.size)
            let answered = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: MONITORINFO.self, capacity: 1) { GetMonitorInfoW(monitor, $0) }
            }
            guard answered else { return true }
            // "\\.\DISPLAY1": the system's number, kept while the screen stays connected.
            let name = withUnsafeBytes(of: info.szDevice) { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) }
            let id = UInt32(name.reversed().prefix(while: \.isNumber).reversed().map(String.init).joined()) ?? 0
            func rect(_ r: RECT) -> CGRect { CGRect(x: Double(r.left), y: Double(r.top), width: Double(r.right - r.left), height: Double(r.bottom - r.top)) }
            let dpi = ds5_monitor_dpi(UnsafeMutableRawPointer(monitor))
            Unmanaged<Found>.fromOpaque(UnsafeRawPointer(bitPattern: Int(context))!).takeUnretainedValue().screens.append(
                Screen(id: id, frame: rect(info.rcMonitor), visibleFrame: rect(info.rcWork), unitsPerPoint: dpi == 0 ? 1 : Double(dpi) / 96,
                       isPrimary: info.dwFlags & DWORD(MONITORINFOF_PRIMARY) != 0))
            return true
        }, LPARAM(Int(bitPattern: Unmanaged.passUnretained(found).toOpaque())))
        return found.screens.filter(\.isPrimary) + found.screens.filter { !$0.isPrimary }
    }
}

public final class WindowsSession: SessionEvents, @unchecked Sendable {
    private let listeners: Listeners<SessionEvent>
    private let state: Lock<(locked: Bool, away: Bool)>

    /// On the interface thread, before it runs.
    public init(interface: WindowsInterface, engine: any EngineLoop) {
        listeners = Listeners(engine)
        // Asked first, told from then on: the App may be started by a task while the screen is locked.
        state = Lock(initialState: (locked: Self.lockedNow, away: false))
        _ = ds5_session_watch(UnsafeMutableRawPointer(interface.window))
        interface.parts.append { [weak self] message, wParam, _ in
            self?.heard(message, wParam)
            return nil
        }
    }

    static var lockedNow: Bool { ds5_session_locked() == 1 }
    public var isActive: Bool { state.withLock { !$0.locked && !$0.away } }
    public func subscribe(_ receive: @escaping (SessionEvent) -> Void) -> Cancellation { listeners.add(receive) }

    private func heard(_ message: UINT, _ wParam: WPARAM) {
        switch (message, Int32(truncatingIfNeeded: wParam)) {
        case (UINT(WM_WTSSESSION_CHANGE), WTS_SESSION_LOCK): state.withLock { $0.locked = true }; listeners.tell(.locked)
        case (UINT(WM_WTSSESSION_CHANGE), WTS_SESSION_UNLOCK): state.withLock { $0.locked = false }; listeners.tell(.unlocked)
        case (UINT(WM_WTSSESSION_CHANGE), WTS_CONSOLE_DISCONNECT), (UINT(WM_WTSSESSION_CHANGE), WTS_REMOTE_DISCONNECT):
            state.withLock { $0.away = true }; listeners.tell(.switchedAway)
        case (UINT(WM_WTSSESSION_CHANGE), WTS_CONSOLE_CONNECT), (UINT(WM_WTSSESSION_CHANGE), WTS_REMOTE_CONNECT):
            state.withLock { $0.away = false }; listeners.tell(.switchedBack)
        case (UINT(WM_POWERBROADCAST), PBT_APMSUSPEND): listeners.tell(.willSleep)
        case (UINT(WM_POWERBROADCAST), PBT_APMRESUMEAUTOMATIC): listeners.tell(.didWake)
        case (UINT(WM_DISPLAYCHANGE), _): listeners.tell(.screensChanged)
        case (UINT(WM_ENDSESSION), let ending) where ending != 0: listeners.tell(.willQuit)
        default: break
        }
    }
}
