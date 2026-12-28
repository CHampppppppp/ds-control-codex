import AVFoundation
import XCTest
@testable import ds_pad

/// CFG-REMIND: Workshop's voice editor, App side — render, the 20 s refusal, the saved wav, projects, playback, cues.
final class WorkshopTests: XCTestCase {
    private var root: URL!
    private var played: [String] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("workshop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func workshop(controller: Double = 0, recorded: [Float] = [], files: [URL] = []) -> Workshop {
        let workshop = Workshop()
        let root = root!
        workshop.root = { root }; workshop.log = { _ in }
        workshop.port = .init(pick: { files }, dropped: { files },
                              controller: { [unowned self] in played.append("controller \($0.count)"); return controller },
                              controllerStop: {}, computer: { [unowned self] clip, _ in played.append("computer \(clip.count)"); return Double(clip.count) / 48_000 },
                              computerStop: {}, recorder: { FakeRecorder(recorded) })
        return workshop
    }
    private final class FakeRecorder: WorkshopRecording {
        let samples: [Float]; init(_ samples: [Float]) { self.samples = samples }
        var stopped = false
        func start() throws {}
        func stop() -> [Float] { stopped = true; return samples }
    }
    private func tone(_ seconds: Double, amp: Float = 0.5) -> [Float] {
        (0..<Int(seconds * 48_000)).map { amp * Float(sin(Double($0) * 2 * .pi * 220 / 48_000)) }
    }

    func testTheSavedVoiceIs48kHzMonoAndAsLongAsTheEditList() throws {
        let w = workshop()
        let id = try w.add(tone(3), name: "a")
        let saved = try w.save(name: "喝水 新", [.init(source: id, start: 0.5, end: 1.5), .init(source: id, start: 2, end: 2.75)])
        XCTAssertEqual(saved.path, "assets/voice/喝水 新.wav"); XCTAssertEqual(saved.seconds, 1.75, accuracy: 1e-9)
        let file = try AVAudioFile(forReading: root.appendingPathComponent(saved.path))
        XCTAssertEqual(file.fileFormat.sampleRate, 48_000); XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(file.length, 84_000)
        XCTAssertEqual(try Assets(root: root).voice(saved.path).count, 84_000)
    }

    func testSavingThroughASymlinkCannotOverwriteAnotherFile() throws {
        let fm = FileManager.default, outside = root.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appendingPathComponent("assets/voice"), withDestinationURL: outside)
        let victim = outside.appendingPathComponent("voice.wav"), bytes = Data("keep me".utf8)
        try bytes.write(to: victim)
        let w = workshop(), id = try w.add(tone(1), name: "a")
        XCTAssertThrowsError(try w.save(name: "voice", [.init(source: id, start: 0, end: 1)]))
        XCTAssertEqual(try Data(contentsOf: victim), bytes)
    }

    func testProjectFailureIsReportedWhileThePlayableVoiceRemainsAvailable() throws {
        let fm = FileManager.default, elsewhere = root.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appendingPathComponent("workshop"), withDestinationURL: elsewhere)
        let w = workshop(), id = try w.add(tone(1), name: "a")
        let saved = try w.save(name: "voice", [.init(source: id, start: 0, end: 1)])
        XCTAssertNotNil(saved.warning)
        XCTAssertEqual(try Assets(root: root).voice(saved.path).count, 48_000)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: elsewhere.path), [])
    }
}
