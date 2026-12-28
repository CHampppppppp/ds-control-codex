import XCTest
import Foundation
@testable import DSBase

final class LockTests: XCTestCase {
    private struct Refused: Error {}

    func testGuardsItsState() {
        let lock = Lock(initialState: (count: 0, names: [String]()))
        XCTAssertEqual(lock.withLock { $0.count }, 0)
        lock.withLock { $0.count += 5; $0.names.append("a") }
        let read: (Int, [String]) = lock.withLock { ($0.count, $0.names) }
        XCTAssertEqual(read.0, 5); XCTAssertEqual(read.1, ["a"])

        // What the body throws comes out, what it did before throwing stays, and the lock is free again.
        XCTAssertThrowsError(try lock.withLock { state -> Int in state.count = 9; throw Refused() }) { XCTAssertTrue($0 is Refused) }
        XCTAssertEqual(lock.withLock { $0.count }, 9)

        let optional = Lock<[String: Int]?>(initialState: nil)
        XCTAssertNil(optional.withLock { $0 })
        optional.withLock { $0 = ["x": 1] }
        XCTAssertEqual(optional.withLock { $0?["x"] }, 1)
    }

    /// Many threads adding to one number: without the lock, additions are lost.
    func testKeepsThreadsApart() {
        let lock = Lock(initialState: 0)
        let threads = 16, each = 50_000
        DispatchQueue.concurrentPerform(iterations: threads) { _ in
            for _ in 0..<each { lock.withLock { $0 += 1 } }
        }
        XCTAssertEqual(lock.withLock { $0 }, threads * each)

        // A longer hold, so that threads really wait for one another: a list that must come out whole.
        let list = Lock(initialState: [Int]())
        DispatchQueue.concurrentPerform(iterations: threads) { thread in
            for step in 0..<200 {
                list.withLock { items in
                    items.append(thread * 1000 + step)
                    if items.count % 64 == 0 { items.sort() }
                }
            }
        }
        XCTAssertEqual(Set(list.withLock { $0 }).count, threads * 200)
    }

    func testWithoutState() {
        let lock = Lock()
        var total = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0..<20_000 { lock.withLock { total += 1 } }
        }
        XCTAssertEqual(total, 160_000)
        XCTAssertEqual(lock.withLock { 7 }, 7)
    }

    /// Made and dropped in numbers, and what it costs when nobody else wants it (a record, not a limit).
    func testManyLocksAndSpeed() {
        for index in 0..<100_000 {
            let lock = Lock(initialState: index)
            if index % 10_000 == 0 { XCTAssertEqual(lock.withLock { $0 }, index) }
        }
        let lock = Lock(initialState: 0)
        let rounds = 2_000_000
        let started = Date()
        for _ in 0..<rounds { lock.withLock { $0 &+= 1 } }
        let each = Date().timeIntervalSince(started) / Double(rounds) * 1e9
        print("LOCK alone: \(Int(each.rounded())) ns to take and let go")
        XCTAssertEqual(lock.withLock { $0 }, rounds)
    }
}
