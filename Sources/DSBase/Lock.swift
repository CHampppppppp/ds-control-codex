// Lock (XP-103): a lock that owns what it guards, the same call on both systems.
//
// The code used OSAllocatedUnfairLock(initialState:) for this, which only macOS has. On macOS this is still an unfair
// lock (os_unfair_lock, the thing OSAllocatedUnfairLock wraps), so what the audio thread meets is what it met before.
// On Windows it is a slim reader/writer lock taken exclusively: as small, never fair, no handle to close. Neither may
// be taken again by the thread that holds it.
//
import Foundation
#if os(Windows)
import WinSDK
#endif

package final class Lock<State>: @unchecked Sendable {
    private var state: State
    #if os(Windows)
    private let raw: UnsafeMutablePointer<SRWLOCK>
    #else
    private let raw: UnsafeMutablePointer<os_unfair_lock>
    #endif

    package init(initialState: State) {
        state = initialState
        raw = .allocate(capacity: 1)
        #if os(Windows)
        InitializeSRWLock(raw)
        #else
        raw.initialize(to: os_unfair_lock())
        #endif
    }

    deinit {
        raw.deinitialize(count: 1)
        raw.deallocate()
    }

    /// Runs `body` with the state, alone. What `body` returns or throws comes back; the lock is let go either way.
    package func withLock<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        #if os(Windows)
        AcquireSRWLockExclusive(raw)
        defer { ReleaseSRWLockExclusive(raw) }
        #else
        os_unfair_lock_lock(raw)
        defer { os_unfair_lock_unlock(raw) }
        #endif
        return try body(&state)
    }
}

extension Lock where State == Void {
    /// A lock that guards something kept elsewhere.
    package convenience init() { self.init(initialState: ()) }

    package func withLock<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withLock { (_: inout Void) in try body() }
    }
}
