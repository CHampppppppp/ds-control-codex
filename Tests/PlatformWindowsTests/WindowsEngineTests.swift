import DSBase
import Foundation
import PAL
import PALTesting
import PlatformWindows
import XCTest

/// XP-201: the engine on a thread of its own, against the contract every engine keeps, and what only it promises.
final class WindowsEngineTests: XCTestCase {
    private func running(_ body: (WindowsEngineLoop) throws -> Void) rethrows {
        let loop = WindowsEngineLoop()
        XCTAssertTrue(loop.start())
        defer { XCTAssertTrue(loop.stop()) }
        try body(loop)
    }
    private func wait(_ seconds: Double = 20, until: () -> Bool) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !until(), Date() < end { Thread.sleep(forTimeInterval: 0.001) }
    }

    func testKeepsTheContract() {
        running { loop in
            XCTAssertFalse(loop.isOnEngine)
            let failures = EngineLoopContract.failures(loop: loop, clock: WindowsEngineClock(), exact: false) { seconds, until in
                Thread.sleep(forTimeInterval: seconds)
                if let until { wait(until: until) }
            }
            XCTAssertEqual(failures, [])
        }
    }

    func testTheSystemGaveWhatTheEngineNeeds() {
        running { loop in
            XCTAssertTrue(loop.standing.highResolutionTimer)
            XCTAssertEqual(loop.standing.mmcssError, 0)
        }
    }

    func testWorkPostedBeforeTheStartRunsAfterIt() {
        let loop = WindowsEngineLoop(), ran = Lock(initialState: false)
        loop.post { ran.withLock { $0 = true } }
        Thread.sleep(forTimeInterval: 0.02)
        XCTAssertFalse(ran.withLock { $0 })
        XCTAssertTrue(loop.start())
        wait { ran.withLock { $0 } }
        XCTAssertTrue(ran.withLock { $0 })
        XCTAssertTrue(loop.stop())
    }

    /// A run that takes several periods: the ones it covered are left out, and the next is on the grid.
    func testMissedRunsAreLeftOut() {
        running { loop in
            let clock = WindowsEngineClock(), times = Lock(initialState: [Double]()), began = clock.now
            let handle = loop.schedule(after: 0.05, repeating: 0.05) {
                if times.withLock({ $0.append(clock.now); return $0.count }) == 1 { Thread.sleep(forTimeInterval: 0.17) }
            }
            wait { times.withLock { $0.count } >= 2 }
            handle.cancel()
            // The first ran at 0.05 or later and held the engine 0.17 s, so 0.10, 0.15 and 0.20 had gone by.
            XCTAssertGreaterThanOrEqual(times.withLock { $0[1] } - began, 0.25 - 0.002)
        }
    }

    func testNothingRunsAfterStop() {
        let loop = WindowsEngineLoop(), count = Lock(initialState: 0)
        XCTAssertTrue(loop.start())
        loop.schedule(after: 0, repeating: 0.001) { count.withLock { $0 += 1 } }
        wait { count.withLock { $0 } > 3 }
        XCTAssertTrue(loop.stop())
        let after = count.withLock { $0 }
        loop.post { count.withLock { $0 += 1000 } }
        Thread.sleep(forTimeInterval: 0.03)
        XCTAssertEqual(count.withLock { $0 }, after)
    }

    func testPostsFromManyThreadsAllRunOnTheEngine() {
        running { loop in
            let onEngine = Lock(initialState: 0), threads = 8, each = 500
            for _ in 0..<threads {
                Thread.detachNewThread {
                    for _ in 0..<each { loop.post { if loop.isOnEngine { onEngine.withLock { $0 += 1 } } } }
                }
            }
            wait { onEngine.withLock { $0 } == threads * each }
            XCTAssertEqual(onEngine.withLock { $0 }, threads * each)
        }
    }
}
