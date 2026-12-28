// The Windows half of PAL's EngineLoop and EngineClock (XP-201): a thread of its own,
// because the interface thread stops turning while a window is dragged or a menu is open.
//
// The thread waits on a high-resolution waitable timer and an event for work posted from other threads, and is in the
// MMCSS task "Games": with every processor busy that is the difference between 99.97% and 61% of beats on time
// (measured, gate.md, the XP-004 section). Nothing here uses dispatch's timers, which stop for seconds under a backlog
// (roadmap.md §9 R22).
import CWinShim
import DSBase
import Foundation
import PAL
import WinSDK

public struct WindowsEngineClock: EngineClock, Sendable {
    private static let frequency: Double = {
        var value = LARGE_INTEGER()
        QueryPerformanceFrequency(&value)
        return Double(value.QuadPart)
    }()

    public init() {}

    /// QueryPerformanceCounter keeps counting while the machine sleeps (measured, gate.md, the XP-006 section), so
    /// both readings are the same clock here.
    public var now: Double {
        var value = LARGE_INTEGER()
        QueryPerformanceCounter(&value)
        return Double(value.QuadPart) / Self.frequency
    }
    public var nowAcrossSleep: Double { now }
    public var wallNow: Date { Date() }
}

public final class WindowsEngineLoop: EngineLoop, @unchecked Sendable {
    /// How the system took the thread: what diagnostics show when the engine is late.
    public struct Standing: Equatable, Sendable {
        public var highResolutionTimer = false
        /// 0 when the thread is in the MMCSS task; otherwise the system's error, and the thread runs at the highest
        /// ordinary priority instead.
        public var mmcssError: UInt32 = 0
        public init() {}
    }

    private struct Entry {
        var due: Double
        var order: UInt64
        var repeating: Double?
        var work: () -> Void
    }
    private struct State {
        var posted: [() -> Void] = []
        var timed: [UInt64: Entry] = [:]
        var next: UInt64 = 0
        var threadID: DWORD = 0
        var thread: HANDLE?
        var standing = Standing()
    }

    private let state = Lock(initialState: State())
    private let clock = WindowsEngineClock()
    private let wake = CreateEventW(nil, false, false, nil)
    private let stopping = CreateEventW(nil, true, false, nil)
    private let ready = CreateEventW(nil, true, false, nil)
    private var timer: HANDLE?                             // engine only

    /// Work may be posted before `start`; it runs once the thread does.
    public init() {}

    deinit {
        // The thread holds the loop while it runs, so it has ended here.
        if let thread = state.withLock({ $0.thread }) { CloseHandle(thread) }
        for event in [wake, stopping, ready] { CloseHandle(event) }
    }

    /// Starts the engine's thread and returns once it is running. Once. False when the system gave no thread.
    public func start() -> Bool {
        let context = Unmanaged.passRetained(self)
        // 8 MB of stack, what the main thread has on macOS, where the same code runs.
        let thread = CreateThread(nil, 8 << 20, { parameter in
            Unmanaged<WindowsEngineLoop>.fromOpaque(parameter!).takeRetainedValue().run()
            return 0
        }, context.toOpaque(), DWORD(STACK_SIZE_PARAM_IS_A_RESERVATION), nil)
        guard let thread else { context.release(); return false }
        state.withLock { $0.thread = thread }
        WaitForSingleObject(ready, INFINITE)
        return true
    }

    /// Ends the thread after the work it is in; what was posted or scheduled and has not run is dropped. False when it
    /// did not end in time. Not from the engine itself: it would wait for its own end.
    public func stop(within seconds: Double = 5) -> Bool {
        SetEvent(stopping)
        guard let thread = state.withLock({ $0.thread }) else { return true }
        precondition(!isOnEngine, "the engine cannot wait for its own end")
        return WaitForSingleObject(thread, DWORD(seconds * 1000)) == WAIT_OBJECT_0
    }

    public var standing: Standing { state.withLock { $0.standing } }

    public var isOnEngine: Bool {
        let me = GetCurrentThreadId()
        return state.withLock { $0.threadID == me }
    }

    public func post(_ work: @escaping () -> Void) {
        state.withLock { $0.posted.append(work) }
        SetEvent(wake)
    }

    /// `tolerance` is not used: the thread always asks for the best the system has.
    public func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation {
        let due = clock.now + max(0, after)
        let id: UInt64 = state.withLock { state in
            state.next += 1
            state.timed[state.next] = Entry(due: due, order: state.next, repeating: repeating.map { max($0, 0.0001) }, work: work)
            return state.next
        }
        if !isOnEngine { SetEvent(wake) }        // on the engine the loop looks again before it waits
        return Cancellation { [weak self] in
            // The entry is let go outside the lock: what its work holds may cancel something else as it goes.
            let gone = self?.state.withLock { $0.timed.removeValue(forKey: id) }
            _ = gone
        }
    }

    // MARK: The thread

    private func run() {
        var error: UInt32 = 0
        let mmcss = "Games".withCString(encodedAs: UTF16.self) { ds5_mmcss_join($0, &error) }
        if mmcss == nil { SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST) }
        // CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, Windows 10 1803 and later; TIMER_ALL_ACCESS.
        var timer = CreateWaitableTimerExW(nil, nil, 0x0000_0002, 0x001F_0003)
        let fine = timer != nil
        if timer == nil { timer = CreateWaitableTimerW(nil, false, nil) }
        state.withLock {
            $0.threadID = GetCurrentThreadId()
            $0.standing.mmcssError = error
            $0.standing.highResolutionTimer = fine
        }
        SetEvent(ready)

        self.timer = timer
        turn { false }
        self.timer = nil

        // What never ran is let go on this thread, outside the lock.
        let left = state.withLock { state -> ([() -> Void], [UInt64: Entry]) in
            defer { state.posted = []; state.timed = [:]; state.threadID = 0 }
            return (state.posted, state.timed)
        }
        withExtendedLifetime(left) {}
        CloseHandle(timer)
        if let mmcss { _ = ds5_mmcss_leave(mmcss) }
    }

    private func turn(until done: () -> Bool) {
        let handles: [HANDLE?] = [stopping, wake, timer]
        while WaitForSingleObject(stopping, 0) != WAIT_OBJECT_0 {
            runPosted()
            runDue()
            if done() { return }
            guard let wait = untilNext() else { continue }
            if wait < .infinity {
                var due = LARGE_INTEGER()
                due.QuadPart = -max(1, Int64((min(wait, 86_400) * 10_000_000).rounded(.up)))     // relative, 100 ns units
                SetWaitableTimer(timer, &due, 0, nil, nil, false)
            } else {
                CancelWaitableTimer(timer)
            }
            _ = handles.withUnsafeBufferPointer { WaitForMultipleObjects(3, $0.baseAddress, false, INFINITE) }
        }
    }

    /// On the engine, from posted work (not a timer's): goes on running everything else until `done`, which something
    /// posted here makes true. For the system's panels, whose answer the caller waits for while the controller works on.
    public func runUntil(_ done: () -> Bool) { turn(until: done) }

    /// What was waiting when it is called; work those post waits for the next turn, so timers are not starved.
    private func runPosted() {
        let work = state.withLock { state -> [() -> Void] in
            defer { state.posted.removeAll() }
            return state.posted
        }
        for item in work { item() }
    }

    /// Everything due by now, earliest first; two due at one instant in the order they were scheduled.
    private func runDue() {
        let now = clock.now
        while true {
            let found = state.withLock { state -> (UInt64, Entry)? in
                guard let first = state.timed.min(by: { ($0.value.due, $0.value.order) < ($1.value.due, $1.value.order) }),
                      first.value.due <= now else { return nil }
                if first.value.repeating == nil { state.timed[first.key] = nil }
                return (first.key, first.value)
            }
            guard let (id, entry) = found else { return }
            entry.work()
            guard let period = entry.repeating else { continue }
            // On the grid: the runs whose time went by meanwhile are left out. Nothing to do when it cancelled itself.
            let steps = max(1, ((clock.now - entry.due) / period).rounded(.down) + 1)
            state.withLock { $0.timed[id]?.due = entry.due + steps * period }
        }
    }

    /// Seconds until the next thing is due, infinity when nothing is scheduled, nil when something waits already.
    private func untilNext() -> Double? {
        let (posted, due) = state.withLock { (!$0.posted.isEmpty, $0.timed.values.map(\.due).min()) }
        if posted { return nil }
        guard let due else { return .infinity }
        let wait = due - clock.now
        return wait > 0 ? wait : nil
    }
}
