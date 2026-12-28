// EngineLoop, EngineClock, PrecisionTicker (XP-106): where the runtime's work runs and how it reads the time.
//
// Everything the runtime holds belongs to one executor, the engine. Shared code does not name the main queue, Timer,
// RunLoop or the system's clock: it posts and schedules through an EngineLoop and reads an EngineClock. On macOS the
// engine is the main run loop, as it always was (PlatformMac.MacEngineLoop). On Windows it gets a thread of its own
// (P2). In tests it is PALTesting.VirtualLoop, where time only moves when the test moves it.
import Foundation
import DSBase

/// The handle of something scheduled. Cancelling twice, or after the work ran, does nothing.
public final class Cancellation: @unchecked Sendable {
    private let pending: Lock<(() -> Void)?>

    public init(_ cancel: @escaping () -> Void) { pending = Lock(initialState: cancel) }

    /// Any thread. After this returns on the engine, the work does not run again. From another thread a run that has
    /// already begun finishes.
    public func cancel() {
        let cancel: (() -> Void)? = pending.withLock { held in
            let cancel = held
            held = nil
            return cancel
        }
        cancel?()
    }

    public var isCancelled: Bool { pending.withLock { $0 == nil } }

    /// Nothing to cancel.
    public static var none: Cancellation { Cancellation({}) }
}

public protocol EngineClock {
    /// Seconds on a clock that never goes back: what delays, gestures and timeouts are measured with. Whether it
    /// counts the time the machine was asleep is the system's (on macOS it does not, which is what the code read
    /// before; `nowAcrossSleep` does on every system).
    var now: Double { get }
    /// Seconds on a clock that never goes back and keeps counting while the machine sleeps: for a permission that must
    /// have run out when the machine wakes.
    var nowAcrossSleep: Double { get }
    /// The calendar's time, which the person or the network can set: for alarms, dates in files and names of days.
    var wallNow: Date { get }
}

public protocol EngineLoop: AnyObject {
    /// Any thread. `work` runs on the engine, after the work posted before it.
    func post(_ work: @escaping () -> Void)
    /// Any thread. `work` runs on the engine `after` seconds from now, and with `repeating` every that many seconds
    /// after that, on a fixed grid: a run that comes late does not push the next ones later, and the runs the engine
    /// was too busy for are left out, not made up. `tolerance` is how late the system may deliver to save power; 0
    /// asks for the best it has.
    func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation
    /// Whether the caller is on the engine.
    var isOnEngine: Bool { get }
}

extension EngineLoop {
    @discardableResult
    public func schedule(after: Double, repeating: Double? = nil, _ work: @escaping () -> Void) -> Cancellation {
        schedule(after: after, repeating: repeating, tolerance: 0, work)
    }
    /// Debug builds stop here when the caller is not on the engine.
    public func assertOnEngine(file: StaticString = #fileID, line: UInt = #line) {
        assert(isOnEngine, "not on the engine", file: file, line: line)
    }
    /// Runs `work` now when already on the engine, posts it otherwise.
    public func onEngine(_ work: @escaping () -> Void) {
        if isOnEngine { work() } else { post(work) }
    }
}

/// A steady beat for the Bluetooth audio packets, tighter than the engine's timers (design.md §2.2). `tick` runs on
/// the ticker's own high-priority thread, not on the engine: what it shares with the runtime goes through a lock-free
/// ring. It costs processor time while it runs, so it runs only while there are packets to send.
public protocol PrecisionTicker: AnyObject {
    /// `deadline` is the beat's time on the clock `EngineClock.now` reads: beat n is due at start + n × period.
    func start(period: Double, _ tick: @escaping (_ deadline: Double) -> Void)
    /// After this returns `tick` is not called again.
    func stop()
}
