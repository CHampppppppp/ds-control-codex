// The controller at work, whole: PadSession and the hosts of the input rules on fakes. Both systems run this same code.
import DSConfig
import DSProtocol
import PAL
import PALTesting
import VoiceCoil
import XCTest
@testable import DSTesting
@testable import DSApp
@testable import DSRuntime

final class PadSessionTests: XCTestCase {
    /// Slice 2.2: Windows kept the last battery of a controller that was gone.
    func testAControllerThatIsGoneTakesItsBatteryAlong() {
        let rig = PadRig(); defer { rig.close() }
        rig.pad.connection.onFrame = { Reminders.shared.frame($0, at: $1) }
        rig.plugIn(); rig.report()
        XCTAssertNotNil(Reminders.shared.battery)
        rig.pads.detach(1)
        XCTAssertNil(Reminders.shared.battery)
    }

    func testTheProgramHearsWhenTheControllerComesAndGoes() {
        let rig = PadRig(); defer { rig.close() }
        var changes = 0
        rig.pad.onStatus = { changes += 1 }
        rig.plugIn()
        XCTAssertGreaterThan(changes, 0); XCTAssertFalse(rig.said.isEmpty)
        let before = changes
        rig.pads.detach(1)
        XCTAssertGreaterThan(changes, before)
    }

    /// B9: a desktop that starts off is only off in the application; the bare command line leaves input out of it.
    func testADesktopThatStartsOffCanBeTurnedOn() {
        var off = Configuration.shipped; off.input.desktopAtLaunch = false
        let rig = PadRig(configuration: off); defer { rig.close() }
        XCTAssertFalse(rig.desk.session.state.enabled); XCTAssertTrue(rig.pad.connection.desktopEnabled)
        XCTAssertFalse(LaunchOptions(arguments: [], app: false).routesInput(desktopAtLaunch: false))
        XCTAssertTrue(LaunchOptions(arguments: [], app: false).routesInput(desktopAtLaunch: true))
    }

    /// Over Hop the last words come after the button (`VoiceParts.tail`): the voice key asks the system's part how long, each time.
    func testTheVoiceKeyWaitsAsLongAsTheSystemSays() {
        let rig = PadRig(); defer { rig.close() }
        XCTAssertEqual(rig.pad.voice.tail(), 0)
        rig.tail = 300
        XCTAssertEqual(rig.pad.voice.tail(), 300, "the last words of a held dictation are lost over Hop")
    }

    /// The other computer drives the controller: its microphone goes there, from the capture over Bluetooth, from its own
    /// USB microphone over the cable (which Windows did not send).
    func testTheMicrophoneGoesToTheOtherComputer() throws {
        let clock = VirtualLoop(), kept = AppEngine.loop
        AppEngine.loop = clock; defer { AppEngine.loop = kept }
        var transport: ControllerTransport? = .bluetooth, leases: [Bool] = [], opened = 0, closed = 0, sent: [Int] = [], take: (([Float]) -> Void)?
        let microphone = OtherMicrophone(transport: { transport }, bluetooth: { leases.append($0) },
                                         usb: { take = $0; opened += 1; return Cancellation { closed += 1 } }, log: { _ in }, send: { sent.append($0.count) })
        microphone.set(true); microphone.set(false)
        XCTAssertEqual(leases, [true, false]); XCTAssertEqual(opened, 0)
        transport = .usb
        microphone.set(true); microphone.set(true)
        XCTAssertEqual(opened, 1)
        try XCTUnwrap(take)([Float](repeating: 0, count: 1500)); clock.advance(by: 0.01)
        XCTAssertEqual(sent, [960])
        try XCTUnwrap(take)([Float](repeating: 0, count: 500)); clock.advance(by: 0.01)
        XCTAssertEqual(sent, [960, 960], "what was left over goes with the next")
        microphone.set(false)
        XCTAssertEqual(closed, 1); XCTAssertEqual(leases, [true, false])
    }
}

/// REMIND-WHEEL (maintainer 12-08): at the top or the bottom the clicks stop and the end is felt once.
final class StickScrollTests: XCTestCase {
    func testTheScrollStopsClickingAtTheEnd() {
        var end = ScrollEndState()
        XCTAssertTrue(end.scrolling(dx: 0, dy: -3))
        XCTAssertFalse(end.read(0.6, dx: 0, dy: -3), "moving")
        XCTAssertFalse(end.read(1, dx: 0, dy: -3), "just arrived: not yet known to be stuck")
        XCTAssertTrue(end.read(1, dx: 0, dy: -3), "pushed on and it did not move: the end")
        XCTAssertFalse(end.scrolling(dx: 0, dy: -3), "no clicks while pushing on")
        XCTAssertFalse(end.read(1, dx: 0, dy: -3), "the end is felt once")
        XCTAssertTrue(end.scrolling(dx: 0, dy: 4), "back the other way: clicking again")
        var none = ScrollEndState()
        XCTAssertFalse(none.read(nil, dx: 0, dy: 2)); XCTAssertFalse(none.read(nil, dx: 0, dy: 2))
        XCTAssertTrue(none.scrolling(dx: 0, dy: 2), "no scroll bar to ask: clicks as before")
    }

    func testTheCoilsFollowTheScrollBarUnderThePointer() {
        let rig = PadRig(); defer { rig.close() }
        var cues = 0
        HapticEvents.shared.playCoils = { _, _ in cues += 1; return true }
        var bar: Double? = 0.5
        let stick = StickScroll(send: { _, _ in true }, location: { .zero }, bar: { _, _, answer in answer(bar) })
        func push(_ seconds: Double) -> Int {
            let before = cues
            for _ in 0..<Int(seconds * 100) { stick.scroll(dx: 0, dy: -12); rig.clock.advance(by: 0.01) }
            return cues - before
        }
        XCTAssertGreaterThan(push(1), 5, "it clicks as it moves")
        bar = 1
        _ = push(0.5)
        XCTAssertEqual(push(1), 0, "at the end it is quiet")
        bar = nil; rig.clock.advance(by: 1)
        XCTAssertGreaterThan(push(1), 5, "nothing to ask: it clicks")
    }
}
