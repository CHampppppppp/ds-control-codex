import AVFoundation
import XCTest
@testable import DSTesting
@testable import ds_pad

/// CFG-CORE: files a configuration names — only relative `assets/` paths, no links, within each kind's limits.
final class AssetsTests: XCTestCase {
    private var root: URL!, assets: Assets!
    override func setUpWithError() throws {
        root = try ConfigFixture.directory()
        for folder in ["assets/voice", "assets/coil", "assets/image"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        assets = Assets(root: root)
    }
    private func wav(_ path: String, seconds: Double, channels: AVAudioChannelCount, rate: Double = 48_000) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let file = try AVAudioFile(forWriting: root.appendingPathComponent(path), settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for c in 0..<Int(channels) { for i in 0..<Int(frames) { buffer.floatChannelData![c][i] = Float(sin(Double(i) * 0.05)) * 0.3 } }
        try file.write(from: buffer)
    }
    private func m4a(_ path: String, seconds: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: root.appendingPathComponent(path), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = Float(sin(Double(i) * 0.05)) * 0.3 }
        try file.write(from: buffer)
    }
    private func write(_ path: String, _ data: Data) throws { try data.write(to: root.appendingPathComponent(path)) }

    func testVoiceWithinLimits() throws {
        try wav("assets/voice/ok.wav", seconds: 0.5, channels: 1)
        let samples = try assets.voice("assets/voice/ok.wav")
        XCTAssertEqual(Double(samples.count), 24_000, accuracy: 100)
        try m4a("assets/voice/ok.m4a", seconds: 0.5)
        XCTAssertEqual(Double(try assets.voice("assets/voice/ok.m4a").count), 24_000, accuracy: 2_400, "decoded to 48 kHz")
        // CFG-REMIND: a bound voice is at most 20 s (maintainer 2026-11-24).
        try wav("assets/voice/twenty.wav", seconds: 20.0, channels: 1)
        XCTAssertEqual(try assets.voice("assets/voice/twenty.wav").count, 960_000, "exactly 20 s is fine")
        try wav("assets/voice/long.wav", seconds: 20.1, channels: 1, rate: 8_000)
        XCTAssertThrowsError(try assets.voice("assets/voice/long.wav")) { XCTAssertEqual($0 as? Assets.Failure, .tooLong) }
        XCTAssertGreaterThanOrEqual(Assets.voiceBytes, 44 + 20 * 48_000 * 2, "20 s of 48 kHz mono 16-bit fits")
        try write("assets/voice/big.wav", Data(count: Assets.voiceBytes + 1))   // the size is checked before it is decoded
        XCTAssertThrowsError(try assets.voice("assets/voice/big.wav")) { XCTAssertEqual($0 as? Assets.Failure, .tooLarge) }
        XCTAssertThrowsError(try assets.voice("assets/voice/none.wav")) { XCTAssertEqual($0 as? Assets.Failure, .missing) }
        try write("assets/voice/notes.txt", Data("hi".utf8))
        XCTAssertThrowsError(try assets.voice("assets/voice/notes.txt")) { XCTAssertEqual($0 as? Assets.Failure, .kind) }
    }
    func testSymbolicLinksAreRefusedAnywhereInThePath() throws {
        try wav("assets/voice/real.wav", seconds: 0.2, channels: 1)
        let fm = FileManager.default
        try fm.createSymbolicLink(at: root.appendingPathComponent("assets/voice/link.wav"), withDestinationURL: root.appendingPathComponent("assets/voice/real.wav"))
        XCTAssertThrowsError(try assets.voice("assets/voice/link.wav")) { XCTAssertEqual($0 as? Assets.Failure, .link) }
        try fm.createSymbolicLink(at: root.appendingPathComponent("assets/elsewhere"), withDestinationURL: root.appendingPathComponent("assets/voice"))
        XCTAssertThrowsError(try assets.voice("assets/elsewhere/real.wav")) { XCTAssertEqual($0 as? Assets.Failure, .link) }
        try fm.createDirectory(at: root.appendingPathComponent("assets/voice/folder.wav"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try assets.voice("assets/voice/folder.wav")) { XCTAssertEqual($0 as? Assets.Failure, .notFile) }
    }
}
