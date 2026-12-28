import XCTest
import COpus
import PadAudioShared
import PadCodec

/// The region the helper allocates: the plug-in side (ds5_port) and the App side (ds5_app) over one mapping,
/// and the Opus formats either end of the Bluetooth link uses. Nothing is played.
final class SharedRegionTests: XCTestCase {
    private var memory: UnsafeMutableRawPointer!, size = 0

    override func setUp() {
        size = ds5_shm_size()
        memory = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_SHARED, -1, 0)
        XCTAssertTrue(ds5_shm_format(memory, size))
    }
    override func tearDown() { munmap(memory, size) }

    func testAMismatchedRegionIsRefused() {
        XCTAssertNil(ds5_app_attach(memory, size - 1))
        memset(memory, 0, 16)
        XCTAssertNil(ds5_port_attach(memory, size)); XCTAssertNil(ds5_app_attach(memory, size))
    }

    func testMicrophoneSessionReachesThePluginAndStampsPulled() throws {
        let app = try XCTUnwrap(ds5_app_attach(memory, size)), port = try XCTUnwrap(ds5_port_attach(memory, size))
        defer { ds5_app_detach(app); ds5_port_detach(port) }
        let stale = [Float](repeating: 0.9, count: 960)
        ds5_app_mic_write(app, stale, UInt32(stale.count))
        let started = ds5_app_mic_begin(app)
        XCTAssertEqual(ds5_app_mic_pulled(app), 0)
        var out = [Float](repeating: 1, count: 480)
        // Prebuffering: silence and no stamp until 40 ms of this session is there.
        XCTAssertEqual(ds5_port_mic_read(port, &out, 480), 0); XCTAssertTrue(out.allSatisfy { $0 == 0 })
        let fresh = (0..<1920).map { Float($0) / 4096 }
        ds5_app_mic_write(app, fresh, UInt32(fresh.count))
        XCTAssertEqual(ds5_port_mic_read(port, &out, 480), 480)
        XCTAssertEqual(Array(out.prefix(4)), Array(fresh.prefix(4)), "the previous session's audio is dropped")
        XCTAssertGreaterThan(ds5_app_mic_pulled(app), started)
    }

    func testSpeakerAudioReachesTheAppAsMono() throws {
        let app = try XCTUnwrap(ds5_app_attach(memory, size)), port = try XCTUnwrap(ds5_port_attach(memory, size))
        defer { ds5_app_detach(app); ds5_port_detach(port) }
        let stereo = (0..<1024).flatMap { _ in [Float(0.2), Float(0.2)] }
        ds5_port_speaker_write(port, stereo, 1024, 1, false)
        XCTAssertEqual(ds5_app_speaker_available(app), 1024)
        var mono = [Float](repeating: 0, count: 1024)
        XCTAssertEqual(ds5_app_speaker_read(app, &mono, 1024), 1024)
        XCTAssertTrue(mono.allSatisfy { $0 > 0.2 && $0 < 1 })
        ds5_port_speaker_write(port, stereo, 1024, 1, true)
        ds5_app_speaker_skip(app); XCTAssertEqual(ds5_app_speaker_available(app), 0)
    }

    func testSpeakerReportsEncodeToTwoFixedFrames() throws {
        let encoder = try XCTUnwrap(ds5_speaker_encoder_create()); defer { opus_encoder_destroy(encoder) }
        let tone = (0..<1024).map { Float(sin(Double($0) * 0.05) * 0.5) }
        var a = [UInt8](repeating: 0, count: 31), b = a
        XCTAssertTrue(ds5_speaker_encode_report(encoder, tone, &a, &b))
        XCTAssertNotEqual(a, [UInt8](repeating: 0, count: 31)); XCTAssertNotEqual(b, [UInt8](repeating: 0, count: 31))
    }

    func testMicrophoneReportsDecodeAndGapsAreConcealed() throws {
        var decoder = ds5_mic_decoder(); XCTAssertTrue(ds5_mic_decoder_init(&decoder)); defer { ds5_mic_decoder_free(&decoder) }
        var frames: [UInt32] = []
        let sink: ds5_pcm_sink = { context, _, count in
            context!.assumingMemoryBound(to: [UInt32].self).pointee.append(count)
        }
        for counter in [UInt8(1), 2, 4] {
            let report = MicReport.make(counter: counter)
            XCTAssertTrue(ds5_is_mic_report(report, report.count))
            let result = withUnsafeMutablePointer(to: &frames) { ds5_mic_decoder_push(&decoder, report, report.count, sink, $0) }
            XCTAssertEqual(result.received, 1)
            XCTAssertEqual(result.concealed, counter == 4 ? 1 : 0)
        }
        XCTAssertEqual(frames, [480, 480, 480, 480])
    }
}

/// A controller microphone input report: id 0x31, mic flag, counter, one Opus packet of a tone padded to 71 bytes.
enum MicReport {
    static func make(counter: UInt8) -> [UInt8] {
        let encoder = ds5_speaker_encoder_create()!
        defer { opus_encoder_destroy(encoder) }
        let tone = (0..<1024).map { Float(sin(Double($0) * 0.1) * 0.3) }
        var packet = [UInt8](repeating: 0, count: 71), second = [UInt8](repeating: 0, count: 31)
        precondition(ds5_speaker_encode_report(encoder, tone, &packet, &second))
        precondition(opus_packet_pad(&packet, 31, 71) == OPUS_OK)
        var report = [UInt8](repeating: 0, count: 78)
        report[0] = 0x31; report[1] = 0x02; report[2] = counter
        report.replaceSubrange(3..<74, with: packet)
        return report
    }
}
