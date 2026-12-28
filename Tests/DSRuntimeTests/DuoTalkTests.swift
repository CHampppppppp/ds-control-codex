import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// DUO-TALK (B4): one controller driving the other Mac. Its reports come over Wi-Fi/TCP: late and in bursts, never lost.
final class DuoTalkTests: XCTestCase {
    private let touch = Desk.control.touchConfiguration
    override func tearDown() { Desk.control.touchConfiguration = touch; super.tearDown() }
    private func moved(_ rig: ConnectionRig) -> Int64 {
        rig.events.filter { $0.type == .mouseMoved }.map { $0.dx }.reduce(0, +)
    }

    /// Hold-to-talk on the touchpad (the default voice button). A 2 s gap, as when the owner opens its microphone,
    /// used to make the link stale after 1.5 s; rearming then ended the held dictation without sending it.
    func testHoldToTalkOverTheLinkSurvivesAGapAndEndsOnRelease() {
        let fixture = BluetoothFixture(transport: "remote"), rig = fixture.rig, pad = fixture.pad
        defer { rig.close() }; fixture.connect()
        deliverPress(pad.touchpadButton, 1); rig.clock.advance(0.8)
        XCTAssertTrue(rig.voice.held)
        fixture.available = false; rig.clock.advance(2)
        XCTAssertTrue(rig.voice.held, "a late link is not a released button")
        fixture.available = true; rig.clock.advance(0.3)
        XCTAssertTrue(rig.voice.held)
        XCTAssertTrue(rig.notices.contains { $0.contains("多机切换输入晚到") }, "the gap is logged for the real test")
        deliverPress(pad.touchpadButton, 0); rig.clock.advance(0.3)
        XCTAssertFalse(rig.voice.held, "the release ends it as on this Mac")
    }

    /// A Bluetooth controller on this Mac still drops a held dictation after a quarter second of silence.
    func testHoldToTalkOnThisMacStillEndsWhenBluetoothGoesQuiet() {
        let fixture = BluetoothFixture(), rig = fixture.rig, pad = fixture.pad
        defer { rig.close() }; fixture.connect()
        deliverPress(pad.touchpadButton, 1); rig.clock.advance(0.8)
        XCTAssertTrue(rig.voice.held)
        fixture.available = false; rig.clock.advance(0.5)
        XCTAssertFalse(rig.voice.held)
    }

    /// A touchpad stroke whose reports stall 0.2 s and then arrive together. By arrival time the stall broke the stroke
    /// and the burst had no spacing, so none of its 200 points of movement reached the pointer.
    func testTouchpadMovementThatArrivesInABurstIsKept() {
        Desk.control.touchConfiguration = .init(sensitivity: 1, deadzone: 0)
        let fixture = BluetoothFixture(transport: "remote"), rig = fixture.rig, pad = fixture.pad
        defer { rig.close() }; pad.clockStep = 30_000; fixture.connect()   // 10 ms of sensor clock a report
        pad.touch([(7, 100, 100)]); rig.clock.advance(0.05)
        XCTAssertEqual(moved(rig), 0)
        fixture.available = false; rig.clock.advance(0.2)
        for step in 1...20 { pad.touch([(7, 100 + step * 10, 100)]) }
        fixture.available = true; rig.clock.advance(0.05)
        XCTAssertEqual(moved(rig), 200)
    }

    /// On this Mac the stroke is timed by arrival, as before: a real 0.2 s pause still starts a new stroke.
    func testTouchpadOnThisMacStillBreaksTheStrokeAfterAPause() {
        Desk.control.touchConfiguration = .init(sensitivity: 1, deadzone: 0)
        let fixture = BluetoothFixture(), rig = fixture.rig, pad = fixture.pad
        defer { rig.close() }; pad.clockStep = 30_000; fixture.connect()
        pad.touch([(7, 100, 100)]); rig.clock.advance(0.05)
        fixture.available = false; rig.clock.advance(0.2)
        pad.touch([(7, 110, 100)]); pad.touch([(7, 120, 100)])
        XCTAssertEqual(moved(rig), 0)
        fixture.available = true
    }

    func testSensorClockFollowsTheControllerAndFallsBackToArrival() {
        var clock = TouchpadInput.SensorClock()
        let tick = UInt32(30_000)   // 10 ms
        XCTAssertEqual(clock.time(sensor: 0, arrived: 5), 5)
        // A burst: three reports arrive at once, spaced by the controller's clock.
        XCTAssertEqual(clock.time(sensor: tick, arrived: 5.2), 5.01, accuracy: 1e-9)
        XCTAssertEqual(clock.time(sensor: 2 * tick, arrived: 5.2), 5.02, accuracy: 1e-9)
        // The 32-bit clock wraps.
        var wrapping = TouchpadInput.SensorClock()
        _ = wrapping.time(sensor: UInt32.max - 10, arrived: 1)
        XCTAssertEqual(wrapping.time(sensor: tick - 11, arrived: 1.01), 1.01, accuracy: 1e-9)
        // A clock that does not move (USB fixtures, old firmware) is arrival time.
        var frozen = TouchpadInput.SensorClock()
        _ = frozen.time(sensor: 7, arrived: 1)
        XCTAssertEqual(frozen.time(sensor: 7, arrived: 1.3), 1.3)
        // Too far from the arrivals: start again from the arrival.
        XCTAssertEqual(clock.time(sensor: 3 * tick, arrived: 9), 9)
        XCTAssertEqual(clock.time(sensor: 4 * tick, arrived: 9.01), 9.01, accuracy: 1e-9)
    }
}
