import XCTest
@testable import ds_pad

/// A WAV file through this system's decoder. Tests of the rest are in DSRuntimeTests.
final class HapticCueLibraryTests: XCTestCase {
    func testImportCopiesAWavIntoAssetsAsStereo48k() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("haptic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("My Buzz!.wav")
        let tone = (0..<4800).map { Float(sin(Double($0) * 0.05) * 0.5) }
        try HapticStudio.wav((tone, tone)).write(to: source)
        let studio = HapticStudio(port: .init(decode: HapticStudio.decodeStereo, pick: { source }, saveTo: { _ in nil }, play: { _, _ in true }, stop: {}, forwarding: { false }))
        studio.assets = { Assets(root: root) }
        let first = try XCTUnwrap(try studio.importFile())
        XCTAssertEqual(first.path, "assets/haptics/my-buzz.wav")
        XCTAssertEqual(first.seconds, 0.1, accuracy: 0.001)
        XCTAssertEqual(try studio.importFile()?.path, "assets/haptics/my-buzz-2.wav")
    }
}
