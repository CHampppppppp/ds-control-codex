import XCTest
import Foundation
@testable import DSBase

/// XP-106: the timer thread of our own (roadmap.md §9 R22). The checks are "never early" and "in order"; none sets a
/// tight upper limit, because the machine may be busy.
final class TimerThreadTests: XCTestCase {
    func testRunsInOrderAndNeverEarly() {
        let timer = TimerThread(name: "test.timers")
        defer { timer.stop() }
        let ran = Lock(initialState: [(Int, Double)]())
        let done = DispatchSemaphore(value: 0)
        let began = Monotonic.seconds()
        timer.schedule(after: 0.06) { ran.withLock { $0.append((3, Monotonic.seconds())) }; done.signal() }
        timer.schedule(after: 0.02) { ran.withLock { $0.append((1, Monotonic.seconds())) } }
        timer.schedule(after: 0.04) { ran.withLock { $0.append((2, Monotonic.seconds())) } }
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success)
        let got = ran.withLock { $0 }
        XCTAssertEqual(got.map(\.0), [1, 2, 3])
        for (number, time) in got { XCTAssertGreaterThanOrEqual(time - began, 0.02 * Double(number) - 0.000_5, "timer \(number)") }
    }

    func testWorkRunsOnTheTimersThread() {
        let timer = TimerThread(name: "test.timers.thread")
        defer { timer.stop() }
        XCTAssertFalse(timer.isCurrent)
        let done = DispatchSemaphore(value: 0)
        let seen = Lock(initialState: [Bool]())
        timer.schedule(after: 0) { seen.withLock { $0.append(timer.isCurrent) }; done.signal() }
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(seen.withLock { $0 }, [true])
        XCTAssertFalse(timer.isCurrent)
    }

    func testCancelledWorkDoesNotRun() {
        let timer = TimerThread(name: "test.timers.cancel")
        defer { timer.stop() }
        let ran = Lock(initialState: [Int]())
        let done = DispatchSemaphore(value: 0)
        let cancel = timer.schedule(after: 0.03) { ran.withLock { $0.append(1) } }
        timer.schedule(after: 0.08) { ran.withLock { $0.append(2) }; done.signal() }
        cancel(); cancel()
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(ran.withLock { $0 }, [2])
    }

    func testRepeatsOnItsGridUntilCancelled() {
        let timer = TimerThread(name: "test.timers.repeat")
        defer { timer.stop() }
        let times = Lock(initialState: [Double]())
        let done = DispatchSemaphore(value: 0)
        let began = Monotonic.seconds()
        var cancel: (() -> Void)?
        let ready = DispatchSemaphore(value: 0)
        cancel = timer.schedule(after: 0.02, repeating: 0.02) {
            ready.wait(); ready.signal()                               // `cancel` is set before the first run reads it
            let count: Int = times.withLock { $0.append(Monotonic.seconds()); return $0.count }
            if count == 5 { cancel?(); done.signal() }
        }
        ready.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success)
        Thread.sleep(forTimeInterval: 0.1)
        let got = times.withLock { $0 }
        XCTAssertEqual(got.count, 5, "cancelled from inside its fifth run")
        // Run n is never before grid point n; a late run does not pull the later ones early.
        for (index, time) in got.enumerated() { XCTAssertGreaterThanOrEqual(time - began, 0.02 * Double(index + 1) - 0.000_5) }
        XCTAssertEqual(got, got.sorted())
        cancel = nil
    }

    /// A run that takes longer than the interval leaves out the grid points it covered; they are not made up after.
    func testASlowRunSkipsWhatItCovered() {
        let timer = TimerThread(name: "test.timers.slow")
        defer { timer.stop() }
        let times = Lock(initialState: [Double]())
        let done = DispatchSemaphore(value: 0)
        let began = Monotonic.seconds()
        let cancel = timer.schedule(after: 0.01, repeating: 0.01) {
            let count: Int = times.withLock { $0.append(Monotonic.seconds()); return $0.count }
            if count == 1 { Thread.sleep(forTimeInterval: 0.1) }       // covers about ten grid points
            if count == 3 { done.signal() }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success)
        cancel()
        let got = times.withLock { $0 }
        XCTAssertGreaterThanOrEqual(got[1] - got[0], 0.1 - 0.000_5)
        // Made up, runs two and three would both come as the slow one ends; left out, the third waits for the grid point
        // after the second's. The grid is counted from before the timer was set, so it is never later than the timer's
        // own, and a late thread only makes the third later: this holds under load. (Counting 0.11 s from the first run
        // assumed the first came on its grid point; on a Mac it comes a little after, and the third at 0.108 s.)
        let next = ((got[1] - began) / 0.01).rounded(.down) * 0.01 + 0.01
        XCTAssertGreaterThanOrEqual(got[2] - began, next - 0.000_5, "the runs the slow one covered were made up at once")
    }

    func testStopDropsWhatWaits() {
        let timer = TimerThread(name: "test.timers.stop")
        let ran = Lock(initialState: 0)
        timer.schedule(after: 0.05) { ran.withLock { $0 += 1 } }
        timer.stop()
        timer.schedule(after: 0) { ran.withLock { $0 += 1 } }           // after stop nothing runs
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(ran.withLock { $0 }, 0)
    }

    /// Dispatch's queues full of work do not hold the timer back (the reason it exists). A record with a loose limit:
    /// 64 timers of 20 ms each while every core is busy must all run, and none early.
    func testKeepsTimeWhileDispatchIsBusy() {
        let timer = TimerThread(name: "test.timers.busy")
        defer { timer.stop() }
        let stop = Lock(initialState: false)
        let busy = DispatchGroup()
        for _ in 0..<(ProcessInfo.processInfo.activeProcessorCount * 2) {
            DispatchQueue.global().async(group: busy) {
                var x = 0.0
                while !stop.withLock({ $0 }) { for i in 0..<20_000 { x += Double(i).squareRoot() } }
                _ = x
            }
        }
        let late = Lock(initialState: [Double]())
        let done = DispatchSemaphore(value: 0)
        let began = Monotonic.seconds()
        for number in 1...64 {
            let due = 0.02 * Double(number)
            timer.schedule(after: due) {
                late.withLock { $0.append(Monotonic.seconds() - began - due) }
                if number == 64 { done.signal() }
            }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 60), .success)
        stop.withLock { $0 = true }
        busy.wait()
        let got = late.withLock { $0 }.sorted()
        XCTAssertEqual(got.count, 64)
        XCTAssertGreaterThanOrEqual(got[0], -0.000_5, "a timer ran early")
        print("TIMERTHREAD busy: median late \(String(format: "%.1f", got[32] * 1000)) ms, worst \(String(format: "%.1f", got[63] * 1000)) ms")
        XCTAssertLessThan(got[63], 5, "a timer of our own thread was held back for seconds")
    }
}
