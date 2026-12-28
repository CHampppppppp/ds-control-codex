import XCTest
import ApplicationServices
@testable import ds_pad

final class SessionAvailabilityTests: XCTestCase {
    private func event(_ type: CGEventType = .keyDown) -> CGEvent {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: type != .keyUp)!
        e.type = type; return e
    }
    func testLeaseUsesStartAndStopsActualSubmissionsAtExpiryWithoutRefresh() throws {
        let saved = Desktop.postEvent
        defer { Desktop.postEvent = saved }
        for age in [0.199, 0.200, 0.201, 0.249, 0.250, 0.251, 0.300] {
            var now = 0.0, entries: [Double] = []
            let lease = SessionAvailability(now: { now }, read: { true })
            lease.refresh()
            Desktop.postEvent = { _ in entries.append(now) }
            now = age
            if age < 0.200 { try Desktop.submit(event(), permitted: { lease.allowed }) }
            else { XCTAssertThrowsError(try Desktop.submit(event(), permitted: { lease.allowed })) }
            XCTAssertEqual(entries, age < 0.200 ? [age] : [])
        }
    }
    func testSlowReadCannotRestartTTLAtCompletion() {
        var now = 0.0
        let lease = SessionAvailability(now: { now }, read: { now = 0.150; return true })
        lease.refresh()
        XCTAssertTrue(lease.allowed)
        now = 0.200; XCTAssertFalse(lease.allowed)
    }
    func testLateNegativeCrossStateAndInvalidClockReadsFailClosed() {
        for mode in 0..<6 {
            var now = 0.0
            var lease: SessionAvailability!
            lease = SessionAvailability(now: { now }, read: {
                switch mode {
                case 0: now = 0.201
                case 1: lease.invalidate()
                case 2: now = .nan
                case 3: now = -.infinity
                case 4: now = -1
                default: return false
                }
                return true
            })
            lease.refresh(); XCTAssertFalse(lease.allowed)
        }
    }
    func testExpiryRejectsInflightOldGenerationAndNewReadRestores() {
        var now = 0.0, reads = 0
        let lease = SessionAvailability(now: { now }, read: {
            reads += 1
            if reads == 2 { now = 0.210 }
            return true
        })
        lease.refresh(); now = 0.150; lease.refresh()
        XCTAssertFalse(lease.allowed)
        lease.refresh(); XCTAssertTrue(lease.allowed)
        now = 0.199; XCTAssertFalse(lease.allowed) // backwards time cannot revive a lease
    }
    func testInvalidationDuringReadCannotReviveAndReadFailureRevokes() {
        var invalidate = false, positive = true
        var lease: SessionAvailability!
        lease = SessionAvailability(now: { 1 }, read: {
            if invalidate { lease.invalidate() }
            return positive
        })
        lease.refresh(); XCTAssertTrue(lease.allowed)
        invalidate = true; lease.refresh(); XCTAssertFalse(lease.allowed)
        invalidate = false; lease.refresh(); XCTAssertTrue(lease.allowed)
        positive = false; lease.refresh(); XCTAssertFalse(lease.allowed)
    }
    func testReadNeverHoldsStateLockAndConcurrentRefreshDoesNotQueue() {
        let entered = DispatchSemaphore(value: 0), finish = DispatchSemaphore(value: 0)
        let done = expectation(description: "reader")
        let lease = SessionAvailability(now: { 0 }, read: {
            entered.signal(); _ = finish.wait(timeout: .now() + 2); return true
        })
        DispatchQueue.global().async { lease.refresh(); done.fulfill() }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        lease.refresh(); lease.invalidate(); XCTAssertFalse(lease.allowed)
        finish.signal(); wait(for: [done], timeout: 2)
        XCTAssertFalse(lease.allowed)
    }
    func testReleaseSubmissionDoesNotRequirePositiveLease() throws {
        let saved = Desktop.postEvent
        defer { Desktop.postEvent = saved }
        var entries: [CGEventType] = []
        Desktop.postEvent = { entries.append($0.type) }
        for type in [CGEventType.keyUp, .leftMouseUp, .rightMouseUp, .otherMouseUp] {
            try Desktop.submit(event(type), permitted: { false })
        }
        let fn = event(.flagsChanged); fn.flags = []
        try Desktop.submit(fn, permitted: { false })
        fn.flags = .maskSecondaryFn
        XCTAssertThrowsError(try Desktop.submit(fn, permitted: { false }))
        XCTAssertEqual(entries, [.keyUp, .leftMouseUp, .rightMouseUp, .otherMouseUp, .flagsChanged])
    }
}
extension SessionAvailabilityTests {
    func testEachReportRetainsKeyboardEdges() {
        var posted: [CGEventType] = []
        let keyboard = KeyboardOutput(post: { posted.append($0.type) })
        let c = Desktop.InputCoordinator(keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
            sessionAvailable: { true }, notifications: false)
        c.begin(.init(), at: 0)
        c.receive(.init(buttons: [.options]), cause: .input, at: 0.01)
        c.receive(.init(), cause: .input, at: 0.02)
        XCTAssertEqual(posted, [.keyDown, .keyUp])
        c.end(at: 0.03)
    }
    func testSubmissionObserverDistinguishesPreEntryApplicationWaitFromPostEntrySystemWork() throws {
        let saved = Desktop.postEvent
        defer { Desktop.postEvent = saved }
        for waitBeforeEntry in [true, false] {
            var time = 0.0, entries: [Double] = []
            let lease = SessionAvailability(now: { time }, read: { true }); lease.refresh(); time = 0.140
            // Mutant external adapter: queueing before the actual SDK entry is an
            // application wait. Delaying after recording entry is OS processing.
            Desktop.postEvent = { _ in
                if waitBeforeEntry { time = 0.300 }
                entries.append(time)
                if !waitBeforeEntry { time = 0.300 }
            }
            try Desktop.submit(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!,
                permitted: { lease.allowed })
            let violations = entries.filter { $0 - 0.001 >= 0.250 }
            XCTAssertEqual(violations.count, waitBeforeEntry ? 1 : 0)
        }
    }
}

extension SessionAvailabilityTests {
    func testBackgroundReaderCannotBlockInputOrExtendPermitAcrossMainThreadStall() {
        let entered = DispatchSemaphore(value: 0), finish = DispatchSemaphore(value: 0)
        var first = true
        let lease = SessionAvailability(read: {
            if first { first = false; return true }
            XCTAssertFalse(Thread.isMainThread)
            entered.signal(); _ = finish.wait(timeout: .now() + 2)
            return true
        })
        lease.refresh(); lease.start()
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        defer { finish.signal() }
        Thread.sleep(forTimeInterval: 0.260)
        let saved = Desktop.postEvent
        defer { Desktop.postEvent = saved }
        var entries: [CGEventType] = []
        Desktop.postEvent = { entries.append($0.type) }
        XCTAssertThrowsError(try Desktop.submit(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!,
            permitted: { lease.allowed }))
        XCTAssertNoThrow(try Desktop.submit(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)!,
            permitted: { lease.allowed }))
        XCTAssertEqual(entries, [.keyUp])
    }

    /// GO-3: a revocation (a lock, sleep, a session switch) is told to listeners after the cleanup, on the main thread;
    /// `sessionOpenNow` reads the system once.
    func testRevocationIsToldToListenersAfterCleanup() {
        var order: [String] = []
        var open = true
        let lease = SessionAvailability(now: { 0 }, read: { open }, cleanup: { order.append("cleanup") })
        let told = expectation(description: "listener")
        lease.onRevoked {
            XCTAssertTrue(Thread.isMainThread)
            order.append("listener")
            told.fulfill()
        }
        XCTAssertTrue(lease.sessionOpenNow())
        open = false
        XCTAssertFalse(lease.sessionOpenNow())
        lease.invalidate()
        wait(for: [told], timeout: 2)
        XCTAssertEqual(order, ["cleanup", "listener"])
    }
}
