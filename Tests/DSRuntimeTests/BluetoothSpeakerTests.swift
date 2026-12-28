import DSAudio
import DSConfig
import DSProtocol
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// The speaker (Sources/ds-pad/BluetoothSpeaker.swift) over a fake ring and sender: it has no clock of its own and
/// hands the sender one report's two Opus frames per pull (BT-SPEAKER D2).
final class BluetoothSpeakerTests: XCTestCase {
    final class Fake {
        var ring: UInt32 = 0, reads: [UInt32] = [], streams: [Bool] = [], prepared = 0
        var pull: (() -> [UInt8]?)?
        var port: BluetoothSpeaker.Port {
            .init(available: { self.ring },
                  read: { buffer, count in
                      let got = min(count, self.ring); self.ring -= got; self.reads.append(count)
                      for index in 0..<Int(got) { buffer[index] = 0.1 }
                      return got },
                  skip: {},
                  stream: { self.pull = $0; self.streams.append($0 != nil) },
                  prepare: { self.prepared += 1 })
        }
    }
    let fake = Fake()
    lazy var speaker = BluetoothSpeaker(port: fake.port, encoder: PadSpeakerEncoder())
    let report = 2 * BluetoothComposer.speakerFrame

    func testAClipIsPulledOneReportAtATimeAndEndsTheStream() {
        XCTAssertFalse(speaker.play([0.2]), "no Bluetooth speaker yet")
        speaker.available = true; XCTAssertEqual(fake.streams, [])
        XCTAssertTrue(speaker.play([Float](repeating: 0.2, count: 2048 + 100)))
        XCTAssertEqual(fake.prepared, 1); XCTAssertEqual(fake.streams, [true])
        for _ in 0..<2 { XCTAssertEqual(fake.pull?()?.count, report) }
        XCTAssertEqual(fake.streams, [true]); XCTAssertTrue(speaker.speaking)
        XCTAssertEqual(fake.pull?()?.count, report, "the clip's tail, padded")
        XCTAssertEqual(fake.streams, [true, false]); XCTAssertFalse(speaker.playing); XCTAssertFalse(speaker.speaking)
        XCTAssertTrue(fake.reads.isEmpty, "no plug-in lease: the ring is not read")
    }

    func testThePlugInStreamPrimesThenMixesUnderTheClipAndStopsWithTheLease() {
        speaker.available = true; speaker.lease(true); XCTAssertEqual(fake.streams, [true])
        XCTAssertNil(fake.pull?(), "primes 2048 frames first"); XCTAssertTrue(fake.reads.isEmpty)
        fake.ring = 4096
        XCTAssertEqual(fake.pull?()?.count, report); XCTAssertEqual(fake.reads, [1024])
        XCTAssertTrue(speaker.play([Float](repeating: 0.2, count: 1024))); XCTAssertEqual(fake.streams, [true])
        XCTAssertEqual(fake.pull?()?.count, report); XCTAssertEqual(fake.reads, [1024, 1024], "mixed under the clip")
        XCTAssertFalse(speaker.speaking); XCTAssertEqual(fake.streams, [true], "the lease still plays")
        for _ in 0..<2 { XCTAssertEqual(fake.pull?()?.count, report, "primed again from the 2048 frames left") }
        XCTAssertEqual(fake.pull?()?.count, report, "an underrun plays what is there")
        XCTAssertNil(fake.pull?(), "then primes again")
        speaker.lease(false); XCTAssertEqual(fake.streams, [true, false])
        speaker.lease(true); speaker.available = false; XCTAssertEqual(fake.streams, [true, false, true, false])
    }

    /// BT-SPEAKER D1: the 7.5 ms link rhythm is held for as long as the App holds a Bluetooth controller, so every
    /// voice channel (the plug-in's speaker, the App's own clips, the microphone, the coils) gets it.
    func testTheFastLinkIsHeldWhileTheAppHoldsABluetoothController() {
        var link: [Bool] = []
        let audio = BluetoothAudioRegion(link: { link.append($0) })
        let fixture = BluetoothFixture(audio: audio), rig = fixture.rig
        defer { rig.close() }
        fixture.connect(); XCTAssertEqual(link, [], "BT-RHYTHM: not while the new link settles")
        rig.clock.advance(LinkRhythmWatch.settle); XCTAssertEqual(link, [true])
        rig.runtime.audioLease(mic: true, speaker: true); rig.runtime.audioLease(mic: false, speaker: false)
        XCTAssertEqual(link, [true], "capture and speaker leases leave the link alone")
        rig.unplug(); rig.clock.advance(0.5); XCTAssertEqual(link, [true, false])
        rig.connect(1, transport: "Bluetooth"); rig.unplug(); rig.clock.advance(LinkRhythmWatch.settle + 0.5)
        XCTAssertEqual(link, [true, false, false], "gone before it settled: never switched on")
        rig.connect(2, transport: "USB"); rig.clock.advance(LinkRhythmWatch.settle + 0.5)
        XCTAssertEqual(link, [true, false, false], "USB: no link")
    }

    /// BT-RHYTHM: when the controller's own clock still steps 15 ms with the rhythm held, it did not take (bluetoothd
    /// HCI STATUS 712); the switch goes off and on again on the settled link. At 7.5 ms nothing is touched.
    func testARhythmThatDidNotTakeIsSwitchedAgain() {
        for (step, expected) in [(UInt32(45_000), [true, false, true]), (UInt32(22_500), [true])] {
            var link: [Bool] = []
            let fixture = BluetoothFixture(audio: BluetoothAudioRegion(link: { link.append($0) })), rig = fixture.rig
            fixture.pad.clockStep = step
            fixture.connect()
            rig.clock.advance(LinkRhythmWatch.settle + LinkRhythmWatch.grace + 2.2 * LinkRhythmWatch.window)
            rig.clock.advance(LinkRhythmWatch.gap + 0.1)
            XCTAssertEqual(link, expected, "step \(step)")
            XCTAssertEqual(rig.notices.contains(L10n.t("app.connectionLifecycle.rhythmAgain.status")), expected.count > 1)
            rig.close()
        }
    }

    /// BT-RHYTHM: a rhythm that took and later fell back to 15 ms (the helper restarted during an update, another
    /// process switched console mode off) is switched again too.
    func testARhythmThatFallsBackLaterIsSwitchedAgain() {
        var link: [Bool] = []
        let fixture = BluetoothFixture(audio: BluetoothAudioRegion(link: { link.append($0) })), rig = fixture.rig
        defer { rig.close() }
        fixture.pad.clockStep = 22_500
        fixture.connect(); rig.clock.advance(LinkRhythmWatch.settle + 5)
        XCTAssertEqual(link, [true])
        fixture.pad.clockStep = 45_000
        rig.clock.advance(2.2 * LinkRhythmWatch.window + LinkRhythmWatch.gap + 0.1)
        XCTAssertEqual(link, [true, false, true])
    }

    /// The same while the other computer has the controller (Hop): its reports go there and this one acts on none of them,
    /// but the link is still this one's to keep. It was not watched then, and stayed slow until control came home.
    func testARhythmThatFallsBackWhileTheOtherComputerIsDrivenIsSwitchedAgain() {
        var link: [Bool] = []
        let fixture = BluetoothFixture(audio: BluetoothAudioRegion(link: { link.append($0) })), rig = fixture.rig
        defer { rig.close() }
        fixture.pad.clockStep = 22_500
        fixture.connect(); rig.clock.advance(LinkRhythmWatch.settle + 5)
        rig.runtime.forward = { _ in true }; rig.runtime.forwardingChanged(true)
        rig.clock.advance(5); XCTAssertEqual(link, [true])
        fixture.pad.clockStep = 45_000
        rig.clock.advance(2.2 * LinkRhythmWatch.window + LinkRhythmWatch.gap + 0.1)
        XCTAssertEqual(link, [true, false, true])
    }

    /// BT-RHYTHM, every way the controller comes and goes: Bluetooth after the App, a cable plugged in (USB, no
    /// rhythm), the cable pulled (Bluetooth again), and the App started with the controller already on (the same
    /// connection path). Each Bluetooth connection switches the rhythm on once it settled, and only then.
    func testEveryConnectionOrderGetsTheRhythmOnlyOverBluetooth() {
        var link: [Bool] = []
        let fixture = BluetoothFixture(audio: BluetoothAudioRegion(link: { link.append($0) })), rig = fixture.rig, pad = fixture.pad
        defer { rig.close() }
        pad.clockStep = 22_500
        fixture.connect(); rig.clock.advance(LinkRhythmWatch.settle); XCTAssertEqual(link, [true], "Bluetooth")
        rig.unplug(); pad.bluetooth = false; rig.connect(1, transport: "USB"); rig.clock.advance(5)
        XCTAssertEqual(link, [true, false], "cable in: USB holds no rhythm and is not watched")
        rig.unplug(); fixture.connect(); XCTAssertEqual(link, [true, false], "cable out: settling")
        rig.clock.advance(LinkRhythmWatch.settle + 5); XCTAssertEqual(link, [true, false, true], "Bluetooth again")
    }
}
