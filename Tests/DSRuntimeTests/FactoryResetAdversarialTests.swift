import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// AC-RED I10 at the confirmation: 恢复出厂设置 runs only on a PICK-GUARD confirmation of its own — not a gesture made
/// before it was asked, not one from a remote link, not one cancelled, and one confirmation resets once.
final class FactoryResetAdversarialTests: XCTestCase {
    final class Counted {
        let rig = ConfirmRig(targets: [2, 6])
        var resets = 0, backups = 0, removed = 0
        lazy var subject = FactoryReset(environment: .init(
            confirm: { [unowned self] in rig.confirm },
            backup: { [unowned self] in backups += 1; return "20261127-000000" },
            reset: { [unowned self] _, done in resets += 1; done(.success(.shipped)) },
            removeAssets: { [unowned self] in removed += 1 },
            emit: { _ in }, after: { $1() }, now: { Date(timeIntervalSince1970: 0) }, log: { _ in }))
        var touched: Int { resets + backups + removed }
    }
    func gesture(seed: UInt64 = 7) -> [Frame] {
        var hand = Hand(seed: seed)
        return hand.gesture(left: 90, right: 270, holdSeconds: FactoryReset.hold + 0.4)
    }

    /// The gesture made before 恢复出厂设置 was asked for does not count once it is.
    func testAGestureBeforeTheRequestDoesNotCount() {
        let f = Counted()
        f.rig.feed(gesture())
        XCTAssertEqual(f.touched, 0)
        XCTAssertTrue(f.subject.start())
        XCTAssertEqual(f.touched, 0, "a gesture from before the request was taken as the confirmation")
        f.rig.confirm.cancel()
        XCTAssertEqual(f.touched, 0)
    }

    /// One confirmation resets once; asking again needs a new one.
    func testOneConfirmationResetsOnce() {
        let f = Counted()
        XCTAssertTrue(f.subject.start()); f.rig.feed(gesture())
        XCTAssertEqual(f.resets, 1)
        XCTAssertTrue(f.subject.start())
        XCTAssertEqual(f.resets, 1, "a second request reused the first confirmation")
        f.rig.confirm.cancel()
        XCTAssertEqual(f.resets, 1)
    }

    /// Held for less than the 5 seconds 恢复出厂设置 asks for: nothing (and the hold it asks for is 5 seconds).
    func testAShortHoldDoesNothing() {
        XCTAssertGreaterThanOrEqual(FactoryReset.hold, 5)
        let f = Counted(); f.subject.start()
        var hand = Hand(seed: 7)
        f.rig.feed(hand.gesture(left: 90, right: 270, holdSeconds: 2.5))
        XCTAssertEqual(f.touched, 0, "a 2.5 s hold confirmed")
        f.rig.confirm.cancel()
    }

    /// A remote (untrusted) link, a cancel half way, the wrong directions: nothing.
    func testUntrustedCancelledOrWrongTouchNothing() {
        let remote = Counted(); remote.subject.start(); remote.rig.feed(gesture(), as: .remote)
        XCTAssertEqual(remote.touched, 0)
        let half = Counted(); half.subject.start(); half.rig.feed(Array(gesture().prefix(200))); half.rig.confirm.cancel()
        half.rig.feed(Array(gesture().dropFirst(200)))
        XCTAssertEqual(half.touched, 0, "the rest of a cancelled gesture finished it")
        let wrong = Counted(); wrong.subject.start()
        var hand = Hand(seed: 9)
        wrong.rig.feed(hand.gesture(left: 270, right: 90, holdSeconds: FactoryReset.hold + 0.4))
        XCTAssertEqual(wrong.touched, 0, "the wrong directions confirmed")
        wrong.rig.confirm.cancel()
    }
}
