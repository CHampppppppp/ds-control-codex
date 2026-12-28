// What the controller answers, on the whole connection with nothing of a system behind it: reports go in at the bottom, and
// what is written to the controller comes out. Both systems run this same code.
import PALTesting
import XCTest
@testable import DSTesting
@testable import DSApp

final class DesktopFeedbackTests: XCTestCase {
    func testSpeakingIsFeltAndTheLightFollowsTheVoice() {
        let rig = PadRig(); defer { rig.close() }
        rig.plugIn(); rig.clock.advance(by: 0.1)
        XCTAssertGreaterThan(rig.light, 0)
        XCTAssertEqual(rig.rightTrigger, 0)

        rig.loudness = 0
        rig.report(more: 0x02); rig.clock.advance(by: 1)
        XCTAssertTrue(rig.feedback.listening); XCTAssertTrue(rig.metering)
        XCTAssertNotEqual(rig.rightTrigger, 0, "R2 pulses while it records")
        let quiet = rig.light
        rig.loudness = 1; rig.clock.advance(by: 0.3)
        XCTAssertGreaterThan(rig.light, quiet)

        rig.report(); rig.clock.advance(by: 1)
        XCTAssertFalse(rig.feedback.listening); XCTAssertFalse(rig.metering)
        XCTAssertEqual(rig.rightTrigger, 0)
    }

    func testAControllerPulledOutWhileSpeakingLeavesNothingOn() {
        let rig = PadRig(); defer { rig.close() }
        rig.plugIn(); rig.report(more: 0x02); rig.clock.advance(by: 1)
        XCTAssertTrue(rig.metering)
        rig.pads.detach(1)
        XCTAssertFalse(rig.metering); XCTAssertFalse(rig.feedback.listening)
        let written = rig.pads.writes.count
        rig.clock.advance(by: 1)
        XCTAssertEqual(rig.pads.writes.count, written)
    }

    func testTheSelfTestShowsEachColourAndEnds() {
        let rig = PadRig(arguments: ["--test-feedback"]); defer { rig.close() }
        rig.plugIn()
        XCTAssertTrue(rig.feedback.testing)
        var seen: [[UInt8]] = []
        for _ in 0..<3 { rig.clock.advance(by: 1.01); seen.append(Array(rig.pads.writes.last!.bytes[45...47])) }
        XCTAssertEqual(seen, [[255, 0, 0], [0, 255, 0], [0, 0, 255]])
        rig.clock.advance(by: 4)
        XCTAssertFalse(rig.feedback.testing)
    }
}
