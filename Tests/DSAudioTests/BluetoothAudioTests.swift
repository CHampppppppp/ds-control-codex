// XP-110: the Bluetooth microphone and speaker sessions (DSAudio) over fake devices and codec, on every system.
// The same behaviour is tested on macOS with the real codec in Tests/ds-padTests/BluetoothCaptureTests and
// BluetoothSpeakerTests.
import DSRuntime
import Foundation
import PAL
import XCTest
@testable import DSAudio

final class BluetoothCaptureSessionTests: XCTestCase {
    var calls: [String] = [], receipt = HIDCode.success, pulled: UInt64 = 0, frames = 0
    let clock = TestClock(), decoder = FakeMicDecoder()
    var capture: BluetoothCapture!, ready = 0, ended: [Bool] = []

    override func setUp() {
        let port = BluetoothCapture.Port(open: { self.calls.append("open"); return self.receipt },
                                         reopen: { self.calls.append("reopen"); return HIDCode.success },
                                         close: { self.calls.append("close") },
                                         begin: { self.calls.append("begin"); return 100 },
                                         pulled: { self.pulled },
                                         write: { _, n in self.frames += Int(n) })
        capture = BluetoothCapture(port: port, decoder: decoder, scheduler: clock.scheduler)
        capture.onReady = { self.ready += 1 }; capture.onEnded = { self.ended.append($0) }
        capture.need(true)   // MIC-GATE: DS Control is recording, as in every test that does not say otherwise
    }

    /// MIC-GATE: a lease alone opens nothing; the microphone follows DS Control's own recording and closes a moment after it.
    func testALeaseAloneOpensNothingUntilDSControlItselfRecords() {
        capture.need(false); clock.advance(BluetoothCapture.needTail)
        capture.available = true; capture.lease(true)
        XCTAssertEqual(calls, []); XCTAssertEqual(capture.state, .idle)
        capture.need(true)
        XCTAssertEqual(calls, ["open", "begin"]); XCTAssertEqual(capture.state, .preparing)
        capture.need(false); XCTAssertEqual(capture.state, .preparing, "the last frames are still on their way")
        clock.advance(BluetoothCapture.needTail)
        XCTAssertEqual(calls.last, "close"); XCTAssertEqual(capture.state, .idle)
    }

    func testReadyNeedsADecodedFrameAndTheClientsPullingThisSession() {
        capture.packet([1]); XCTAssertEqual(frames, 0, "idle ignores the microphone")
        capture.lease(true); XCTAssertEqual(calls, [], "no controller yet")
        capture.available = true
        XCTAssertEqual(calls, ["open", "begin"]); XCTAssertEqual(capture.state, .preparing); XCTAssertEqual(decoder.resets, 1)
        pulled = 50; capture.packet([1])
        XCTAssertEqual(frames, 480); XCTAssertEqual(ready, 0, "pulled before this session began")
        pulled = 150; capture.packet([2])
        XCTAssertEqual(ready, 1); XCTAssertEqual(capture.state, .capturing)
        capture.packet([]); XCTAssertEqual(capture.received, 2); XCTAssertEqual(capture.concealed, 1)
        clock.advance(10); XCTAssertFalse(calls.contains("reopen"))
        capture.lease(false)
        XCTAssertEqual(calls.last, "close"); XCTAssertEqual(ended, [true]); XCTAssertEqual(capture.state, .idle)
    }

    func testASilentMicrophoneIsReopenedFourTimesThenGivenUpUntilANewRequest() {
        capture.available = true; capture.lease(true)
        clock.advance(4.5)
        XCTAssertEqual(calls.filter { $0 == "reopen" }.count, 4); XCTAssertEqual(capture.state, .preparing)
        clock.advance(1)
        XCTAssertEqual(capture.state, .idle); XCTAssertEqual(ended, [false])
        capture.available = false; capture.available = true
        XCTAssertEqual(calls.filter { $0 == "open" }.count, 1, "given up for this lease")
        capture.remoteLease(true)
        XCTAssertEqual(calls.filter { $0 == "open" }.count, 2, "a new request tries again")
    }

    func testAFailedOpenReleasesTheDevice() {
        receipt = HIDCode.unsupported
        capture.available = true; capture.lease(true)
        XCTAssertEqual(calls, ["open", "close"]); XCTAssertEqual(capture.state, .idle); XCTAssertEqual(clock.active, 0)
    }

    func testPCMFromTheOtherMachineNeedsNoDecoding() {
        capture.available = true; capture.remoteLease(true); pulled = 200
        XCTAssertTrue(capture.forwarding)
        capture.pcm([Float](repeating: 0.1, count: 960))
        XCTAssertEqual(frames, 960); XCTAssertEqual(capture.received, 1); XCTAssertEqual(ready, 1)
    }
}

final class BluetoothSpeakerSessionTests: XCTestCase {
    var ring: UInt32 = 0, reads: [UInt32] = [], streams: [Bool] = [], prepared = 0
    var pull: (() -> [UInt8]?)?
    let encoder = FakeSpeakerEncoder()
    lazy var speaker = BluetoothSpeaker(port: .init(available: { self.ring },
                                                    read: { buffer, count in
                                                        let got = min(count, self.ring); self.ring -= got; self.reads.append(count)
                                                        for index in 0..<Int(got) { buffer[index] = 0.1 }
                                                        return got },
                                                    skip: {},
                                                    stream: { self.pull = $0; self.streams.append($0 != nil) },
                                                    prepare: { self.prepared += 1 }),
                                        encoder: encoder)

    func testAClipIsPulledOneReportAtATimeAndEndsTheStream() {
        XCTAssertFalse(speaker.play([0.2]), "no Bluetooth speaker yet")
        speaker.available = true; XCTAssertEqual(streams, [])
        XCTAssertTrue(speaker.play([Float](repeating: 0.2, count: 2048 + 100)))
        XCTAssertEqual(prepared, 1); XCTAssertEqual(streams, [true])
        for _ in 0..<2 { XCTAssertEqual(pull?()?.count, 62) }
        XCTAssertTrue(speaker.speaking)
        XCTAssertEqual(pull?()?.count, 62, "the clip's tail, padded")
        XCTAssertEqual(streams, [true, false]); XCTAssertFalse(speaker.playing); XCTAssertFalse(speaker.speaking)
        XCTAssertTrue(reads.isEmpty, "no lease from the clients: the ring is not read")
        XCTAssertEqual(encoder.encoded.map { ($0 * 10).rounded() }, [2, 2, 2])
    }

    func testTheClientsStreamPrimesThenPlaysAndStopsWithTheLease() {
        speaker.available = true; speaker.lease(true); XCTAssertEqual(streams, [true])
        XCTAssertNil(pull?(), "primes 2048 frames first"); XCTAssertTrue(reads.isEmpty)
        ring = 4096
        XCTAssertEqual(pull?()?.count, 62); XCTAssertEqual(reads, [1024])
        speaker.lease(false); XCTAssertEqual(streams, [true, false])
    }

    func testNoEncoderPlaysNothing() {
        let mute = BluetoothSpeaker(port: .init(available: { 0 }, read: { _, _ in 0 }, skip: {}, stream: { _ in XCTFail("no stream") }),
                                    encoder: nil)
        mute.available = true
        XCTAssertFalse(mute.play([0.5])); mute.lease(true); XCTAssertFalse(mute.playing)
    }
}
