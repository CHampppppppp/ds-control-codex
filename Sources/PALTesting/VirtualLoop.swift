// VirtualLoop (XP-106): the engine for tests. Time is a number the test moves; what is due runs in the order it is
// due, and what is due at the same instant in the order it was scheduled. Nothing waits and nothing depends on the
// machine, so a test gives the same result on every system, every time.
import Foundation
import DSBase
import PAL

public final class VirtualLoop: EngineLoop, EngineClock, @unchecked Sendable {
    private struct Entry {
        var due: Double
        let order: UInt64
        let interval: Double?
        let work: () -> Void
    }
    private struct State {
        var now: Double
        var asleep: Double = 0
        var order: UInt64 = 0
        var entries: [UInt64: Entry] = [:]
        var running = false
        var ran = 0
    }
    private let state: Lock<State>
    private let wallStart: Date
    private let start: Double
    private let engineThread = Lock<Thread?>(initialState: nil)

    /// `now` is where the clock starts; `wall` is the calendar time at that instant.
    public init(now: Double = 0, wall: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        state = Lock(initialState: State(now: now))
        start = now
        wallStart = wall
    }

    // MARK: EngineClock

    public var now: Double { state.withLock { $0.now } }
    public var nowAcrossSleep: Double { state.withLock { $0.now + $0.asleep } }
    public var wallNow: Date { state.withLock { wallStart.addingTimeInterval($0.now - start + $0.asleep) } }

    // MARK: EngineLoop

    public func post(_ work: @escaping () -> Void) { _ = add(after: 0, repeating: nil, work) }

    public func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation {
        let id = add(after: max(0, after), repeating: repeating.map { max($0, .leastNonzeroMagnitude) }, work)
        return Cancellation { [weak self] in self?.state.withLock { $0.entries[id] = nil } }
    }

    /// True while the loop is running something, on the thread that runs it; and on the thread that drives the loop
    /// when it is not running, so that code a test calls directly passes the check.
    public var isOnEngine: Bool { engineThread.withLock { $0 == nil || $0 === Thread.current } }

    private func add(after: Double, repeating: Double?, _ work: @escaping () -> Void) -> UInt64 {
        state.withLock { state in
            state.order += 1
            state.entries[state.order] = Entry(due: state.now + after, order: state.order, interval: repeating, work: work)
            return state.order
        }
    }

    // MARK: Driving it

    /// How many pieces of work have run since the loop was made.
    public var ran: Int { state.withLock { $0.ran } }
    /// How many are waiting (a repeating one counts once).
    public var waiting: Int { state.withLock { $0.entries.count } }
    /// When the next one is due, nil when nothing waits.
    public var nextDue: Double? { state.withLock { $0.entries.values.map(\.due).min() } }

    /// Runs what is due now, and what that posts for now, until nothing is due. Time does not move.
    public func runDue() { run(until: now) }

    /// Moves time forward by `seconds`, running everything that comes due on the way, each at its own instant.
    public func advance(by seconds: Double) { run(until: now + max(0, seconds)) }

    /// Moves time to `time` (never back), running everything due up to and including it.
    public func run(until time: Double) {
        let nested: Bool = state.withLock { state in
            if state.running { return true }
            state.running = true
            return false
        }
        precondition(!nested, "VirtualLoop: advancing from inside work the loop is running")
        engineThread.withLock { $0 = Thread.current }
        defer {
            engineThread.withLock { $0 = nil }
            state.withLock { $0.running = false }
        }
        while true {
            let next: Entry? = state.withLock { state in
                guard let entry = state.entries.values.min(by: { ($0.due, $0.order) < ($1.due, $1.order) }), entry.due <= time else {
                    state.now = max(state.now, time)
                    return nil
                }
                state.now = max(state.now, entry.due)
                if let interval = entry.interval {
                    // The fixed grid: the next run is the first grid point after now.
                    var again = entry
                    again.due = entry.due + interval
                    state.entries[entry.order] = again
                } else {
                    state.entries[entry.order] = nil
                }
                state.ran += 1
                return entry
            }
            guard let next else { return }
            next.work()
        }
    }

    /// The machine sleeps for `seconds`: `now` stands still (as on macOS), `nowAcrossSleep` and the calendar go on,
    /// and nothing runs meanwhile.
    public func sleep(for seconds: Double) { state.withLock { $0.asleep += max(0, seconds) } }
}

/// The beat for tests: `tick` runs when the test moves the loop's time across a beat, on the test's thread.
public final class VirtualTicker: PrecisionTicker {
    private let loop: VirtualLoop
    private var running: Cancellation?
    public private(set) var ticks = 0

    public init(_ loop: VirtualLoop) { self.loop = loop }

    public func start(period: Double, _ tick: @escaping (_ deadline: Double) -> Void) {
        stop()
        let began = loop.now
        var beat = 0
        running = loop.schedule(after: period, repeating: period) { [weak self] in
            beat += 1
            self?.ticks += 1
            tick(began + Double(beat) * period)
        }
    }

    public func stop() {
        running?.cancel()
        running = nil
    }
}
