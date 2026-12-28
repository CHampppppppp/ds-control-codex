// The one thread UI Automation is used on (XP-305): never the interface thread, which other programs' answers would hold
// up. It has a message queue because the system tells it there what changed (WindowsTree.watch).
import DSBase
import Foundation
import WinSDK

public final class WindowsTreeThread: @unchecked Sendable {
    private struct Waiting { var works: [() -> Void] = [], timed: [(at: Double, order: Int, work: () -> Void)] = [], order = 0 }
    private let waiting = Lock(initialState: Waiting()), wake = CreateEventW(nil, false, false, nil)
    /// Grows with each piece of work; this thread only.
    private(set) var turn = 1

    public init(name: String = "DS Control.tree") {
        let thread = Thread { [self] in while true { step() } }
        thread.name = name
        thread.start()
    }
    private static var now: Double { Double(GetTickCount64()) / 1000 }

    public func async(_ work: @escaping () -> Void) {
        waiting.withLock { $0.works.append(work) }
        SetEvent(wake)
    }
    public func after(_ seconds: Double, _ work: @escaping () -> Void) {
        waiting.withLock { state in
            state.order += 1
            state.timed.append((Self.now + seconds, state.order, work))
        }
        SetEvent(wake)
    }

    private func step() {
        var handle = wake, message = MSG()
        let next = waiting.withLock { state in state.works.isEmpty ? state.timed.map(\.at).min().map { max(0, $0 - Self.now) } : 0 }
        MsgWaitForMultipleObjects(1, &handle, false, next.map { DWORD(($0 * 1000).rounded(.up)) } ?? INFINITE, DWORD(QS_ALLINPUT))
        while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) { DispatchMessageW(&message) }
        let due = waiting.withLock { state -> [() -> Void] in
            let now = Self.now, late = state.timed.filter { $0.at <= now }.sorted { ($0.at, $0.order) < ($1.at, $1.order) }
            state.timed.removeAll { $0.at <= now }
            defer { state.works = [] }
            return state.works + late.map(\.work)
        }
        for work in due { turn += 1; work() }
    }
}
