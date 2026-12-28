import XCTest
import Foundation
import PAL
import PALTesting
import PlatformHost

/// XP-106: the virtual loop, and the contract every engine keeps (PALTesting.EngineLoopContract), run against the
/// virtual loop and against this system's real one.
final class EngineLoopTests: XCTestCase {
    func testVirtualLoopKeepsTheContract() {
        let loop = VirtualLoop(now: 100)
        let failures = EngineLoopContract.failures(loop: loop, clock: loop, exact: true) { seconds, _ in loop.advance(by: seconds) }
        XCTAssertEqual(failures, [])
        XCTAssertEqual(loop.waiting, 0, "the contract left work behind")
    }

    /// The system's engine, as shared code gets it without a composition root. On macOS this is the first check of
    /// PlatformMac.MacEngineLoop, which was written where it could not be compiled.
    func testHostLoopKeepsTheContract() {
        XCTAssertTrue(Thread.isMainThread)
        let loop = PlatformHost.engineLoop, clock = PlatformHost.engineClock
        XCTAssertTrue(loop.isOnEngine)
        let failures = EngineLoopContract.failures(loop: loop, clock: clock, exact: false) { seconds, until in
            // Turn the main run loop for at least `seconds`; then until the awaited thing happened, for a busy machine.
            let began = clock.now
            while clock.now - began < seconds || (until.map { !$0() } ?? false && clock.now - began < 20) {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
        }
        XCTAssertEqual(failures, [])
    }

    func testHostLoopIsNotTheEngineOnAnotherThread() {
        let loop = PlatformHost.engineLoop
        let answered = expectation(description: "asked on another thread")
        Thread.detachNewThread {
            XCTAssertFalse(loop.isOnEngine)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 30)
    }

    func testVirtualTimeOnlyMovesWhenMoved() {
        let loop = VirtualLoop()
        var ran: [String] = []
        loop.post { ran.append("posted") }
        loop.schedule(after: 1) { ran.append("one") }
        loop.schedule(after: 0) { ran.append("zero") }
        XCTAssertEqual(ran, [])
        XCTAssertEqual(loop.now, 0)
        XCTAssertEqual(loop.nextDue, 0)
        loop.runDue()
        XCTAssertEqual(ran, ["posted", "zero"])
        XCTAssertEqual(loop.now, 0)
        loop.advance(by: 0.999)
        XCTAssertEqual(ran, ["posted", "zero"])
        loop.advance(by: 0.001)
        XCTAssertEqual(ran, ["posted", "zero", "one"])
        XCTAssertEqual(loop.now, 1, accuracy: 1e-12)
        XCTAssertEqual(loop.ran, 3)
        XCTAssertNil(loop.nextDue)
    }

    /// Each piece of work sees the instant it was due at, not the instant the test advanced to.
    func testWorkSeesItsOwnInstant() {
        let loop = VirtualLoop(now: 10)
        var seen: [Double] = []
        loop.schedule(after: 0.25, repeating: 0.25) { seen.append(loop.now) }
        loop.schedule(after: 0.6) {
            seen.append(loop.now)
            loop.schedule(after: 0.05) { seen.append(loop.now) }      // scheduled from inside, counted from that instant
        }
        loop.run(until: 11)
        XCTAssertEqual(seen, [10.25, 10.5, 10.6, 10.65, 10.75, 11.0])
        XCTAssertEqual(loop.now, 11)
        loop.run(until: 5)                                             // never back
        XCTAssertEqual(loop.now, 11)
    }

    /// Two things due at the same instant run in the order they were scheduled, whatever their kind.
    func testSameInstantRunsInScheduledOrder() {
        let loop = VirtualLoop()
        var ran: [Int] = []
        loop.schedule(after: 1) { ran.append(1) }
        loop.schedule(after: 0.5, repeating: 0.5) { ran.append(2) }
        loop.schedule(after: 1) { ran.append(3) }
        loop.advance(by: 1)
        XCTAssertEqual(ran, [2, 1, 2, 3])
    }

    func testSleepMovesOnlyTheClocksThatCountIt() {
        let wall = Date(timeIntervalSince1970: 1_800_000_000)
        let loop = VirtualLoop(now: 50, wall: wall)
        var ran = 0
        loop.schedule(after: 5) { ran += 1 }
        loop.sleep(for: 3600)
        XCTAssertEqual(loop.now, 50)
        XCTAssertEqual(loop.nowAcrossSleep, 3650)
        XCTAssertEqual(loop.wallNow, wall.addingTimeInterval(3600))
        XCTAssertEqual(ran, 0)
        loop.advance(by: 5)
        XCTAssertEqual(ran, 1)
        XCTAssertEqual(loop.wallNow, wall.addingTimeInterval(3605))
    }

    func testPostFromOtherThreadsWaitsForTheTest() {
        let loop = VirtualLoop()
        let count = 200
        var ran = 0
        DispatchQueue.concurrentPerform(iterations: count) { _ in
            XCTAssertFalse(loop.isOnEngine && false)                  // any thread may post
            loop.post { ran += 1 }                                     // runs on the test's thread only: no lock needed
        }
        XCTAssertEqual(ran, 0)
        loop.runDue()
        XCTAssertEqual(ran, count)
    }

    func testVirtualTickerBeatsOnTheGrid() {
        let loop = VirtualLoop(now: 2)
        let ticker = VirtualTicker(loop)
        var deadlines: [Double] = []
        ticker.start(period: 0.01) { deadlines.append($0) }
        loop.advance(by: 0.035)
        XCTAssertEqual(deadlines.count, 3)
        for (index, deadline) in deadlines.enumerated() { XCTAssertEqual(deadline, 2 + 0.01 * Double(index + 1), accuracy: 1e-12) }
        ticker.stop()
        loop.advance(by: 1)
        XCTAssertEqual(deadlines.count, 3)
        XCTAssertEqual(ticker.ticks, 3)
        XCTAssertEqual(loop.waiting, 0)
    }
}
