// What every EngineLoop and EngineClock must do (XP-106): one set
// of checks, run against the virtual loop and against each system's real one.
import Foundation
import DSBase
import PAL

public enum EngineLoopContract {
    /// - `exact`: the loop's time is the test's (VirtualLoop), so counts and instants are checked to the number. A
    ///   real loop is checked for order and for "never early", with no upper limit on lateness: the machine may be busy.
    /// - `pass`: lets at least that many seconds of the loop's time go by with the loop running. A real loop given a
    ///   second argument goes on after those seconds until it says the awaited thing has happened (or a long safety
    ///   limit): a busy machine delivers late.
    /// Returns what failed, empty when all held. Call it from the engine's own thread, or, for an engine that has a
    /// thread to itself, from any other one.
    public static func failures(loop: EngineLoop, clock: EngineClock, exact: Bool,
                                pass: (_ seconds: Double, _ until: (() -> Bool)?) -> Void) -> [String] {
        var failed: [String] = []
        func expect(_ condition: Bool, _ what: @autoclosure () -> String) { if !condition { failed.append(what()) } }
        // What has to be one piece for the engine runs on it: at once when this is its thread.
        func onEngine(_ work: @escaping () -> Void) {
            if loop.isOnEngine { work(); return }
            let done = DispatchSemaphore(value: 0)
            loop.post { work(); done.signal() }
            done.wait()
        }
        let early = exact ? 1e-9 : 0.002       // a real timer may fire a hair before its date; never more (virtual: rounding)

        // Posted work runs on the engine, in the order posted; work posted by work runs after what was already waiting.
        do {
            let order = Lock(initialState: [Int]()), sawEngine = Lock(initialState: [Bool]())
            onEngine {
                for number in 1...3 {
                    loop.post {
                        order.withLock { $0.append(number) }
                        sawEngine.withLock { $0.append(loop.isOnEngine) }
                        if number == 1 { loop.post { order.withLock { $0.append(4) } } }
                    }
                }
                expect(order.withLock { $0.isEmpty }, "post ran the work before returning")
            }
            pass(0.01) { order.withLock { $0.count } == 4 }
            expect(order.withLock { $0 } == [1, 2, 3, 4], "post order: \(order.withLock { $0 })")
            expect(sawEngine.withLock { $0 } == [true, true, true], "posted work did not see isOnEngine")
        }

        // Posted from another thread, it still runs on the engine.
        do {
            let seen = Lock(initialState: [Bool]())
            let posted = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                loop.post { seen.withLock { $0.append(loop.isOnEngine) } }
                posted.signal()
            }
            posted.wait()
            pass(0.01) { !seen.withLock { $0.isEmpty } }
            expect(seen.withLock { $0 } == [true], "post from another thread: \(seen.withLock { $0 })")
        }

        // A delay is never early, runs once, and delays run in the order they are due.
        do {
            let ran = Lock(initialState: [(Int, Double)]())
            let began = clock.now
            loop.schedule(after: 0.06) { ran.withLock { $0.append((2, clock.now)) } }
            loop.schedule(after: 0.02) { ran.withLock { $0.append((1, clock.now)) } }
            expect(ran.withLock { $0.isEmpty }, "schedule ran the work before returning")
            pass(0.1) { ran.withLock { $0.count } == 2 }
            let got = ran.withLock { $0 }
            expect(got.map(\.0) == [1, 2], "delays ran as \(got.map(\.0))")
            if got.count == 2 {
                expect(got[0].1 - began >= 0.02 - early, "a 0.02 s delay ran after \(got[0].1 - began) s")
                expect(got[1].1 - began >= 0.06 - early, "a 0.06 s delay ran after \(got[1].1 - began) s")
                if exact { expect(abs(got[0].1 - began - 0.02) < 1e-9 && abs(got[1].1 - began - 0.06) < 1e-9, "virtual delays ran at \(got.map { $0.1 - began })") }
            }
            pass(0.05, nil)
            expect(ran.withLock { $0.count } == 2, "a delay ran more than once")
        }

        // Cancelled work does not run; cancelling again, or after the run, is harmless.
        do {
            let ran = Lock(initialState: 0)
            let cancelled = loop.schedule(after: 0.02) { ran.withLock { $0 += 1 } }
            let kept = loop.schedule(after: 0.02) { ran.withLock { $0 += 10 } }
            expect(!cancelled.isCancelled, "isCancelled before cancel")
            cancelled.cancel(); cancelled.cancel()
            expect(cancelled.isCancelled, "isCancelled after cancel")
            pass(0.06) { ran.withLock { $0 } >= 10 }
            kept.cancel()
            expect(ran.withLock { $0 } == 10, "after one cancel of two: \(ran.withLock { $0 })")
            Cancellation.none.cancel()
        }

        // A repeat keeps running on its grid until cancelled, and can cancel itself from inside its own work.
        do {
            let times = Lock(initialState: [Double]())
            let began = clock.now
            var handle: Cancellation?
            handle = loop.schedule(after: 0.02, repeating: 0.02) {
                let count: Int = times.withLock { $0.append(clock.now); return $0.count }
                if count == 4 { handle?.cancel() }
            }
            pass(0.09) { times.withLock { $0.count } >= 4 }
            pass(0.06, nil)
            let got = times.withLock { $0 }
            expect(got.count == 4, "a repeat cancelled in its 4th run ran \(got.count) times")
            for (index, time) in got.enumerated() {
                expect(time - began >= 0.02 * Double(index + 1) - early, "repeat \(index + 1) ran after \(time - began) s")
            }
            if exact {
                let expected = (1...4).map { began + 0.02 * Double($0) }
                expect(zip(got, expected).allSatisfy { abs($0 - $1) < 1e-9 }, "virtual repeats ran at \(got.map { $0 - began })")
            }
            handle = nil
        }

        // A first delay different from the interval.
        do {
            let times = Lock(initialState: [Double]())
            let began = clock.now
            let handle = loop.schedule(after: 0.05, repeating: 0.01) { times.withLock { $0.append(clock.now) } }
            pass(0.075) { times.withLock { $0.count } >= 3 }
            onEngine { handle.cancel() }
            let got = times.withLock { $0 }
            expect(got.count >= (exact ? 3 : 1), "a repeat with a first delay ran \(got.count) times")
            if let first = got.first { expect(first - began >= 0.05 - early, "its first run came after \(first - began) s") }
            if exact { expect(got.count == 3, "virtual: \(got.count) runs in 0.075 s of a 0.05 + n × 0.01 grid") }
            let count = got.count
            pass(0.04, nil)
            expect(times.withLock { $0.count } == count, "a cancelled repeat ran again")
        }

        // The clocks do not go back.
        do {
            var last = clock.now, lastAcross = clock.nowAcrossSleep
            for _ in 0..<1000 {
                let now = clock.now, across = clock.nowAcrossSleep
                expect(now >= last && across >= lastAcross, "a clock went back")
                last = now; lastAcross = across
            }
            let before = clock.now, wall = clock.wallNow
            pass(0.02, nil)
            expect(clock.now - before >= 0.02 - early, "0.02 s passed and now moved by \(clock.now - before)")
            expect(clock.wallNow >= wall, "the calendar went back")
        }
        return failed
    }
}
