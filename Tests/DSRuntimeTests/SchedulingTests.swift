import XCTest
import Foundation
import PAL
import PALTesting
@testable import DSRuntime

/// XP-106: ConnectionScheduler and ConnectionTasks on an engine. The engine here is the virtual loop, so the same
/// numbers come out on every system.
final class SchedulingTests: XCTestCase {
    func testSchedulerReadsTheEnginesClock() {
        let loop = VirtualLoop(now: 40)
        let scheduler = ConnectionScheduler.on(loop, clock: loop)
        XCTAssertEqual(scheduler.now(), 40)
        loop.advance(by: 2.5)
        XCTAssertEqual(scheduler.now(), 42.5)
    }

    func testADelayRunsOnceAndCanBeCancelled() {
        let loop = VirtualLoop()
        let scheduler = ConnectionScheduler.on(loop, clock: loop)
        var ran: [String] = []
        _ = scheduler.schedule(0.2, nil) { ran.append("kept") }
        let cancel = scheduler.schedule(0.1, nil) { ran.append("cancelled") }
        cancel()
        loop.advance(by: 0.199)
        XCTAssertEqual(ran, [])
        loop.advance(by: 0.001)
        XCTAssertEqual(ran, ["kept"])
        loop.advance(by: 10)
        XCTAssertEqual(ran, ["kept"])
        XCTAssertEqual(loop.waiting, 0)
    }

    /// With an interval the first run is one interval from now, whatever the delay says: what the App's live
    /// scheduler always did (a repeating Timer), kept when it moved onto the engine.
    func testARepeatStartsOneIntervalFromNowAndIgnoresTheDelay() {
        let loop = VirtualLoop(now: 7)
        let scheduler = ConnectionScheduler.on(loop, clock: loop)
        var times: [Double] = []
        let cancel = scheduler.schedule(5, 0.25) { times.append(loop.now) }
        loop.advance(by: 1)
        XCTAssertEqual(times, [7.25, 7.5, 7.75, 8.0])
        cancel()
        loop.advance(by: 1)
        XCTAssertEqual(times.count, 4)
    }

    func testTasksRunAndForgetOneShots() {
        let loop = VirtualLoop()
        let tasks = ConnectionTasks(.on(loop, clock: loop))
        var ran = 0
        tasks.add(0.5) { ran += 1 }
        tasks.add(0, repeating: 0.2) { ran += 10 }
        loop.advance(by: 0.5)
        XCTAssertEqual(ran, 21)
        XCTAssertEqual(loop.waiting, 1, "the one-shot is gone, the repeat waits")
        tasks.cancel()
        XCTAssertEqual(loop.waiting, 0)
        loop.advance(by: 5)
        XCTAssertEqual(ran, 21)
    }

    /// Cancel is a generation: work that was already handed to the loop when cancel came does not run, even with a
    /// scheduler whose own cancel does nothing.
    func testCancelStopsWorkTheSchedulerCouldNotTakeBack() {
        var held: [() -> Void] = []
        let deaf = ConnectionScheduler(now: { 0 }, schedule: { _, _, job in held.append(job); return {} })
        let tasks = ConnectionTasks(deaf)
        var ran = 0
        tasks.add(1) { ran += 1 }
        tasks.add(1) { ran += 1 }
        tasks.cancel()
        tasks.add(1) { ran += 100 }
        held.forEach { $0() }
        XCTAssertEqual(ran, 100, "only what was added after the cancel runs")
    }

    func testTasksCancelWhenTheyGoAway() {
        let loop = VirtualLoop()
        var ran = 0
        do {
            let tasks = ConnectionTasks(.on(loop, clock: loop))
            tasks.add(1) { ran += 1 }
            tasks.add(0, repeating: 1) { ran += 1 }
            XCTAssertEqual(loop.waiting, 2)
        }
        XCTAssertEqual(loop.waiting, 0)
        loop.advance(by: 3)
        XCTAssertEqual(ran, 0)
    }

    /// `ConnectionScheduler.live` is the App's engine at the moment of each use, so a test can own time by putting a
    /// virtual loop in `AppEngine` and putting the old one back.
    func testLiveFollowsTheEngine() {
        let oldLoop = AppEngine.loop, oldClock = AppEngine.clock
        defer { AppEngine.loop = oldLoop; AppEngine.clock = oldClock }
        let loop = VirtualLoop(now: 1000)
        AppEngine.loop = loop; AppEngine.clock = loop
        let live = ConnectionScheduler.live
        XCTAssertEqual(live.now(), 1000)
        var ran = 0
        _ = live.schedule(3, nil) { ran += 1 }
        loop.advance(by: 3)
        XCTAssertEqual(ran, 1)
        XCTAssertEqual(live.now(), 1003)
    }
}
