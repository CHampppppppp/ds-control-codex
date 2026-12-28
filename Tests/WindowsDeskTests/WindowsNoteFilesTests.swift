import DSAudio
import DSConfig
import DSRuntime
import PALTesting
import XCTest
@testable import WindowsDesk

final class WindowsNoteFilesTests: XCTestCase {
    /// The recording goes once the m4a is there, so one that does not hold the whole sound is an error and leaves nothing.
    func testARecordingIsReplacedOnlyByOneThatHoldsAllOfIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-note-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let kept = AppEngine.loop, loop = VirtualLoop()
        AppEngine.loop = loop; defer { AppEngine.loop = kept }
        func encoded(_ data: Data, _ name: String) throws -> (error: Error?, there: Bool) {
            let wav = folder.appendingPathComponent(name + ".wav"), m4a = folder.appendingPathComponent(name + ".m4a")
            try data.write(to: wav)
            var answer: Error??
            WindowsNoteEncoder.m4a(wav, m4a) { answer = .some($0) }
            let until = Date().addingTimeInterval(10)
            while answer == nil, Date() < until { Thread.sleep(forTimeInterval: 0.01); loop.advance(by: 0.001) }
            return (try XCTUnwrap(answer), FileManager.default.fileExists(atPath: m4a.path))
        }
        let tone = WorkshopAudio.wav((0..<48_000).map { sin(Float($0) * 0.05) / 2 })
        let good = try encoded(tone, "a")
        XCTAssertNil(good.error); XCTAssertTrue(good.there)
        let bad = try encoded(WorkshopAudio.wav([]), "b")
        XCTAssertNotNil(bad.error); XCTAssertFalse(bad.there)
        // Both sides reach the coils; one channel goes to both.
        let sides = try WindowsSoundFile.stereo(folder.appendingPathComponent("a.m4a"))
        XCTAssertEqual(sides.L.count, 48_000, accuracy: 4_800); XCTAssertEqual(sides.L, sides.R)
    }
}
