// The whole output report with nothing of a system behind it: a controller is plugged into `FakeHID` and what is
// written to it is read back. The bytes themselves are tested in ds-padTests (macOS) through `DualSenseHID`; these run
// on every system and hold the seam (`connection`, `forwarding`, the light's `indicators`, the coils' closures).

import DSConfig
import DSProtocol
import PAL
import PALTesting
import VoiceCoil
import XCTest
@testable import DSRuntime

final class PadOutputTests: XCTestCase {
    private final class Rig {
        let pads = FakeHID(), clock = VirtualLoop()
        let connection: HIDConnection
        var forwarding = false, cleared = 0
        private(set) var output: PadOutput!
        init() {
            connection = HIDConnection(system: HIDSystem(pads))
            output = PadOutput(connection: { [connection] in connection }, forwarding: { [unowned self] in forwarding },
                               onClear: { [unowned self] in cleared += 1 })
            output.makeHaptics = { [unowned self] scheduler in
                HapticPlayback(scheduler: scheduler, motorPlayer: nil, write: { self.output.commitHaptics($0) })
            }
            connection.start(); pads.attach(id: 1); XCTAssertTrue(connection.activate(1))
        }
        var last: [UInt8] { pads.writes.last?.bytes ?? [] }
    }

    func testLightAndTriggersGoOutTogetherAndNeverSelectTheMotors() {
        let rig = Rig()
        rig.output.setLightbar(r: 1, g: 2, b: 3)
        rig.output.apply(.off, side: .right)
        XCTAssertEqual(rig.pads.writes.count, 2)
        XCTAssertEqual(Array(rig.last[45...47]), [1, 2, 3], "the trigger's report still carries the light")
        XCTAssertEqual(rig.last[1] & 0x04, 0x04)
        XCTAssertTrue(rig.pads.writes.allSatisfy { $0.bytes[1] & 0x03 == 0 && $0.bytes[39] & 0x04 == 0 })
    }

    func testANewConnectionIsUnlockedFirstAndNothingIsWrittenBefore() {
        let rig = Rig()
        rig.output.prepare(scheduler: .on(rig.clock, clock: rig.clock))
        XCTAssertEqual(rig.cleared, 1)
        XCTAssertFalse(rig.output.ready)
        XCTAssertEqual(rig.output.setLightbar(r: 9, g: 9, b: 9), HIDCode.notReady)
        XCTAssertTrue(rig.pads.writes.isEmpty)
        XCTAssertEqual(rig.output.commit(), HIDCode.success)
        XCTAssertEqual(rig.pads.writes.first?.bytes, OutputReport.unlock())
        XCTAssertEqual(rig.pads.writes.count, 2)
        XCTAssertTrue(rig.output.ready)
    }

    func testATriggerIsLetGoOfBeforeTheConnectionEnds() {
        let rig = Rig()
        rig.output.apply(.wall, side: .left)
        XCTAssertNotEqual(rig.last[22], 0)
        rig.output.suspend()
        XCTAssertEqual(rig.last[1] & 0x08, 0x08); XCTAssertEqual(Array(rig.last[11...32]), [UInt8](repeating: 0, count: 22))
        rig.output.suspend()
        XCTAssertEqual(rig.pads.writes.count, 2, "nothing to let go of any more")
    }

    func testWhileAnotherComputerDrivesNothingIsWritten() {
        let rig = Rig(); rig.forwarding = true
        XCTAssertEqual(rig.output.setLightbar(r: 1, g: 1, b: 1), HIDCode.success)
        XCTAssertTrue(rig.pads.writes.isEmpty)
        rig.forwarding = false; rig.output.flush()
        XCTAssertEqual(Array(rig.last[45...47]), [1, 1, 1], "the state was kept for when it comes back")
    }

    func testPlayerAndMicrophoneLightsAreLeftAloneUntilUsed() {
        let rig = Rig()
        rig.output.setLightbar(r: 0, g: 0, b: 0)
        XCTAssertEqual(rig.last[2] & 0x11, 0)
        rig.output.stageIndicators(player: 0b00100, mic: 1); rig.output.flush()
        XCTAssertEqual(rig.last[2] & 0x11, 0x11)
        XCTAssertEqual(rig.last[44], 0b00100); XCTAssertEqual(rig.last[9], 1)
        rig.output.stageIndicators(player: nil, mic: nil); rig.output.flush()
        XCTAssertEqual(rig.last[2] & 0x11, 0x11, "written once more, dark")
        XCTAssertEqual(rig.last[44], 0); XCTAssertEqual(rig.last[9], 0)
    }

    /// Without an app there is nowhere to play; with an output the cue starts it, unless another computer drives.
    func testCoilsNeedAnOutputAndStaySilentWhileForwarding() {
        XCTAssertFalse(VoiceCoilHaptics().tick(pan: 0))
        let started = expectation(description: "the output is started")
        let coils = VoiceCoilHaptics(output: .init(start: { started.fulfill() }, running: { false }))
        coils.prepareOutput()
        wait(for: [started], timeout: 5)
        for _ in 0..<500 where !coils.outputRunning { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertTrue(coils.outputRunning)
        coils.forwarding = { true }
        XCTAssertFalse(coils.tick(pan: 0))
    }
}
