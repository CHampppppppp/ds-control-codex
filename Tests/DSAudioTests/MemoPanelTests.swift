import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// Design VOICE R16: a note typed into the side panel is saved by the panel, never transcribed.
final class MemoPanelTests: XCTestCase {
    private final class Recorder: RecordingSource {
        func start(to file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: Data())
        }
        func stop() {}
    }
    private struct Refuse: Transcriber {
        func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) { XCTFail("typed notes are not transcribed") }
    }
    func testTypedRecordingIsReadyWithoutTranscription() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = MemoSession(); session.store = MemoStore(folder: folder); session.source = Recorder(); session.transcriber = Refuse()
        var ready = 0; session.onReady = { ready += 1 }
        XCTAssertNil(session.toggle(typed: true))
        let id = try XCTUnwrap(session.toggle(typed: true))
        XCTAssertEqual(ready, 0)   // the main window's review window is not called up
        let pending = try XCTUnwrap((session.status["pending"] as? [[String: Any]])?.first)
        XCTAssertEqual(pending["typed"] as? Bool, true); XCTAssertEqual(pending["state"] as? String, "ready")
        let file = try session.finish(id, title: MemoPanelFlow.title(Date(timeIntervalSince1970: 0), "  说的 话\n第二行 "), text: "说的话", tags: MemoPanelFlow.tags(["健康", "健康", "", "a,b", "技术"]))
        let note = try session.store.read(file.lastPathComponent).parsed
        XCTAssertEqual(note.tags, ["健康", "技术"]); XCTAssertTrue(note.title.hasSuffix(" 说的 话 第二行"))
    }
    /// 11-30: a recording with no sound left from an earlier run is not transcribed at launch — Apple's recognizer
    /// never answers for one, and 正在转写 stayed up for good — it is deleted. A leftover with sound still is.
    func testAnEmptyLeftoverRecordingIsDroppedAtLaunch() throws {
        final class Count: Transcriber {
            var files: [String] = []
            func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) { files.append(audio.lastPathComponent) }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = MemoSession(), count = Count(); session.store = MemoStore(folder: folder); session.transcriber = count
        let audio = session.store.audioFolder
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        let empty = audio.appendingPathComponent("20261126-163300.wav"), sound = audio.appendingPathComponent("20261126-163400.wav")
        try WAV.header(dataBytes: 0).write(to: empty)
        try (WAV.header(dataBytes: 4800) + Data(repeating: 1, count: 4800)).write(to: sound)
        var logs: [String] = []; session.log = { logs.append($0) }
        session.setFolder(folder)
        XCTAssertEqual(count.files, ["20261126-163400.wav"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path))
        XCTAssertEqual((session.status["pending"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["20261126-163400"])
        XCTAssertTrue(logs.contains { $0.contains("20261126-163300.wav") })
    }
    /// 取消 (VOICE S7 返工三): the recording is gone for good — no pending item, no file, nothing to resume.
    func testDiscardDeletesTheRecording() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = MemoSession(); session.store = MemoStore(folder: folder); session.source = Recorder(); session.transcriber = Refuse()
        session.toggle(typed: true)
        let id = try XCTUnwrap(session.toggle(typed: true))
        XCTAssertEqual(session.store.unfinished.count, 1)
        session.discard(id)
        XCTAssertEqual((session.status["pending"] as? [[String: Any]])?.count, 0)
        XCTAssertTrue(session.store.unfinished.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: session.store.audioFolder.path).isEmpty)
    }
}
