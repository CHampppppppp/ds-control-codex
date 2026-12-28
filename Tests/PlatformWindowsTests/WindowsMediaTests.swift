import Foundation
import XCTest
@testable import PlatformWindows

final class WindowsMediaTests: XCTestCase {
    /// The playback devices by name, and one that is not there is an error, never the system's own output instead.
    func testOutputsHaveNamesAndAMissingOneIsAnError() {
        XCTAssertTrue(WindowsAudioOutputs.devices().allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty && $0.name != $0.uid })
        XCTAssertThrowsError(try WindowsPlayer(samples: [0], rate: 48_000, device: "{0.0.0.00000000}.{none}").play())
    }

    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-media-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Two seconds of a 440 Hz tone at a note's rate (24 kHz, mono, 16 bits).
    private func tone(rate: Int = 24_000, seconds: Double = 2) throws -> URL {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let count = Int(Double(rate) * seconds)
        data += Data("RIFF".utf8); put(UInt32(36 + count * 2)); data += Data("WAVEfmt ".utf8); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16)); data += Data("data".utf8); put(UInt32(count * 2))
        for index in 0..<count { put(Int16(16_000 * sin(2 * .pi * 440 * Double(index) / Double(rate)))) }
        let file = folder.appendingPathComponent("录音.wav")
        try data.write(to: file)
        return file
    }

    /// A note's recording becomes an m4a, as on the Mac, and reads back as the same tone.
    func testARecordingBecomesAnM4AThatReadsBack() throws {
        let wav = try tone(), m4a = folder.appendingPathComponent("录音.m4a")
        try WindowsMedia.m4a(wav, m4a)
        let size = { (file: URL) in try FileManager.default.attributesOfItem(atPath: file.path)[.size] as! Int }
        XCTAssertLessThan(try size(m4a), try size(wav) / 2)
        let own = try XCTUnwrap(WindowsMedia.read(m4a))
        XCTAssertEqual(own.rate, 48_000); XCTAssertEqual(own.channels, 1)
        XCTAssertEqual(Double(own.samples.count) / own.rate, 2, accuracy: 0.1)
        let mono = try XCTUnwrap(WindowsMedia.read(m4a, mono: 24_000))
        XCTAssertEqual(mono.rate, 24_000)
        let middle = mono.samples[12_000..<36_000]
        XCTAssertEqual(middle.map(abs).max() ?? 0, 16_000 / 32_768, accuracy: 0.05)
        let crossings = zip(middle, middle.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        XCTAssertEqual(Double(crossings), 440, accuracy: 2)
    }

    func testAFileThatIsNoSoundOrPictureIsRefused() throws {
        let text = folder.appendingPathComponent("a.mp3")
        try Data("not a sound".utf8).write(to: text)
        XCTAssertNil(WindowsMedia.read(text)); XCTAssertThrowsError(try WindowsMedia.m4a(text, folder.appendingPathComponent("b.m4a")))
        XCTAssertNil(WindowsMedia.png(Data("not a picture".utf8))); XCTAssertNil(WindowsMedia.png(Data()))
    }

    /// The notes show PNG, JPEG, GIF and WebP; a TIFF dropped on them becomes PNG.
    func testATIFFBecomesAPNG() throws {
        // 1 × 1, 8-bit grey, uncompressed.
        var tiff = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 8, 0])
        for (tag, type, value) in [(256, 3, 1), (257, 3, 1), (258, 3, 8), (259, 3, 1), (262, 3, 1), (273, 4, 110), (278, 3, 1), (279, 4, 1)] as [(UInt16, UInt16, UInt32)] {
            for part in [tag, type] { withUnsafeBytes(of: part.littleEndian) { tiff.append(contentsOf: $0) } }
            for part in [1, value] as [UInt32] { withUnsafeBytes(of: part.littleEndian) { tiff.append(contentsOf: $0) } }
        }
        tiff += Data([0, 0, 0, 0, 0x80])
        XCTAssertEqual(try XCTUnwrap(WindowsMedia.png(tiff)).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }
}
