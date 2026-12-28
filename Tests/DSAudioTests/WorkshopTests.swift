import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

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
                              controllerStop: {}, computer: { [unowned self] clip, device in played.append("\(device ?? "computer") \(clip.count)"); return device == "gone" ? 0 : Double(clip.count) / 48_000 },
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

    func testRenderTakesEachSegmentsSamplesInOrderWithAShortRamp() throws {
        let a: [Float] = Array(repeating: 1, count: 48_000), b: [Float] = Array(repeating: -0.5, count: 48_000)
        let segments = [WorkshopAudio.Segment(source: "b", start: 0.25, end: 0.5), .init(source: "a", start: 0, end: 0.1), .init(source: "a", start: 0.9, end: 5)]
        let out = try WorkshopAudio.render(segments, sources: ["a": a, "b": b])
        XCTAssertEqual(out.count, 12_000 + 4_800 + 4_800, "clamped to the source's end")
        XCTAssertEqual(WorkshopAudio.seconds(segments, sources: ["a": a, "b": b]), Double(out.count) / 48_000)
        XCTAssertEqual(out[0], 0, "ramps in"); XCTAssertEqual(out[6_000], -0.5); XCTAssertEqual(out[12_000 + 2_000], 1)
        XCTAssertLessThan(abs(out[11_999]), 0.01, "ramps out")
        XCTAssertThrowsError(try WorkshopAudio.render([.init(source: "x", start: 0, end: 1)], sources: [:]))
    }

    func testSummaryIsPeakAndRMSPerTenMilliseconds() {
        let summary = WorkshopAudio.summary(tone(0.1) + WorkshopAudio.silence(0.05) + [0.2])
        XCTAssertEqual(summary.peak.count, 16)
        XCTAssertEqual(summary.peak[0], 64, accuracy: 1); XCTAssertEqual(summary.rms[0], -90, accuracy: 2, "0.5 sine ≈ -9 dBFS")
        XCTAssertEqual(summary.peak[12], 0); XCTAssertEqual(summary.rms[12], WorkshopAudio.floor)
    }

    /// 不得违背 5: over 20 s is never saved, whatever the page shows; a longer source can still be opened and cut.
    func testOverTwentySecondsIsRefusedButALongSourceCanBeCut() throws {
        let w = workshop()
        let id = try w.add(tone(40, amp: 0.1), name: "long")
        XCTAssertThrowsError(try w.save(name: "long", [.init(source: id, start: 0, end: 20.01)])) {
            XCTAssertTrue("\($0.localizedDescription)".contains(L10n.t("app.workshop.tooLongToSave.error", ["seconds": "20.0", "limit": "20"])))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/voice/long.wav").path))
        XCTAssertEqual(try w.save(name: "long", [.init(source: id, start: 5, end: 20)]).seconds, 15)
        XCTAssertEqual(try w.save(name: "twenty", [.init(source: id, start: 0, end: 20)]).seconds, 20)
        XCTAssertThrowsError(try w.add(WorkshopAudio.silence(301), name: "too long to import"))
        for bad in ["", "../x", "a/b", ".hidden", "a:b", String(repeating: "长", count: 41)] {
            XCTAssertThrowsError(try w.save(name: bad, [.init(source: id, start: 0, end: 1)]), bad)
        }
    }

    /// A voice saved here opens again as its pieces; one from elsewhere (no project) opens as one piece.
    func testSavedVoicesReopenAsTheirPieces() throws {
        let w = workshop(recorded: tone(2))
        let a = try w.add(tone(4), name: "导入")
        try w.startRecording()
        let recorded = try XCTUnwrap(try w.stopRecording()?["id"] as? String)
        let segments: [WorkshopAudio.Segment] = [.init(source: recorded, start: 0, end: 1), .init(source: a, start: 1, end: 3)]
        _ = try w.save(name: "拼接", segments)
        let again = workshop()
        let opened = try again.open("assets/voice/拼接.wav")
        XCTAssertEqual(opened.segments, segments); XCTAssertEqual(opened.sources.count, 2)
        XCTAssertEqual(Set(opened.sources.compactMap { $0["name"] as? String }).count, 2)
        // Someone else's file: one piece, its whole length.
        try WorkshopAudio.wav(tone(1.5)).write(to: root.appendingPathComponent("assets/voice/别人的.wav"))
        let foreign = try again.open("assets/voice/别人的.wav")
        XCTAssertEqual(foreign.sources.count, 1); XCTAssertEqual(foreign.segments[0].end, 1.5)
        XCTAssertEqual(try again.open(nil).sources.count, 0)
        let list = again.list()
        XCTAssertEqual(list.compactMap { $0["name"] as? String }, ["别人的", "拼接"])
        XCTAssertEqual(list.compactMap { $0["project"] as? Bool }, [false, true])
        // The project is on this Mac only: beside the configuration, not under assets/.
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("workshop/projects/拼接.json").path))
    }

    func testImportedFilesBecomeSourcesAt48kHzMono() throws {
        let file = root.appendingPathComponent("in.wav")
        try FakeSound.wav(seconds: 1, channels: 2, rate: 44_100, sample: { _ in 0.3 }).write(to: file)
        let sources = try workshop(files: [file]).importFiles(dropped: true)
        XCTAssertEqual(try XCTUnwrap(sources.first?["seconds"] as? Double), 1, accuracy: 0.01)
        XCTAssertEqual(sources.first?["name"] as? String, "in")
        XCTAssertEqual(try XCTUnwrap((sources.first?["peak"] as? [Int])?.dropFirst(5).first), 38, "both channels, not just the left")
    }

    func testRecordingDeadlineStopsHardwareAndRetainsTheSourceUntilThePageCollectsIt() throws {
        let w = workshop(), recorder = FakeRecorder(tone(1))
        var deadline: (() -> Void)?, cancelled = false
        w.port.recorder = { recorder }
        w.port.schedule = { seconds, action in
            XCTAssertEqual(seconds, 300); deadline = action
            return { cancelled = true }
        }
        try w.startRecording()
        XCTAssertNotNil(w.recordingSince)
        try XCTUnwrap(deadline)()
        XCTAssertTrue(recorder.stopped); XCTAssertTrue(cancelled); XCTAssertNil(w.recordingSince)
        XCTAssertThrowsError(try w.startRecording(), "the previous recording must not be discarded")
        let source = try XCTUnwrap(try w.stopRecording())
        XCTAssertEqual(source["seconds"] as? Double, 1)
        XCTAssertNil(try w.stopRecording(), "collected exactly once")
    }

    func testFailedOpenKeepsTheCurrentEditSources() throws {
        let w = workshop(), id = try w.add(tone(1), name: "current")
        XCTAssertThrowsError(try w.open("assets/voice/missing.wav"))
        XCTAssertEqual(try w.render([.init(source: id, start: 0, end: 1)]).count, 48_000)
    }

    func testWorkspaceCapacityNeverEvictsAudioReferencedByAnEdit() throws {
        let w = workshop(), samples = WorkshopAudio.silence(300)
        let first = try w.add(samples, name: "first")
        for _ in 0..<3 { try w.add(samples, name: "next") }
        XCTAssertThrowsError(try w.add(samples, name: "overflow"))
        XCTAssertEqual(try w.render([.init(source: first, start: 0, end: 1)]).count, 48_000)
        XCTAssertThrowsError(try w.startRecording(), "a full-length recording must fit without dropping existing audio")
        XCTAssertThrowsError(try w.render([.init(source: first, start: 0, end: .greatestFiniteMagnitude)]))
        XCTAssertThrowsError(try w.play([.init(source: first, start: 0, end: 1)], from: .greatestFiniteMagnitude, to: nil, on: .computer))
    }

    func testPreviewGoesToTheControllerAndFallsBackToTheComputer() throws {
        let w = workshop(controller: 0)
        let id = try w.add(tone(2), name: "a")
        XCTAssertEqual(try w.play([.init(source: id, start: 0, end: 2)], from: 0.5, to: 1, on: .controller).output, "computer")
        XCTAssertEqual(played, ["controller 24000", "computer 24000"], "only the selection; no controller → the computer's own output")
        let connected = workshop(controller: 2)
        let other = try connected.add(tone(2), name: "a")
        XCTAssertEqual(try connected.play([.init(source: other, start: 0, end: 2)], from: nil, to: nil, on: .controller).output, "controller")
        XCTAssertEqual(try connected.play([.init(source: other, start: 0, end: 2)], from: nil, to: nil, on: .computer).output, "computer")
        // One of the computer's outputs; one that was unplugged meanwhile gives way to the computer's own.
        XCTAssertEqual(try connected.play([.init(source: other, start: 0, end: 2)], from: nil, to: nil, on: .device("usb")).output, "device:usb")
        played = []
        XCTAssertEqual(try connected.play([.init(source: other, start: 0, end: 2)], from: nil, to: nil, on: .device("gone")).output, "computer")
        XCTAssertEqual(played, ["gone 96000", "computer 96000"])
        XCTAssertEqual(Workshop.Output("device:{0.0.0}.x"), .device("{0.0.0}.x")); XCTAssertNil(Workshop.Output("device:")); XCTAssertNil(Workshop.Output("mac"))
    }

    /// Every Workshop action has its own cue (maintainer rule), registered as an event of the same name.
    func testEveryActionHasACue() {
        let names = WorkshopCue.allCases.map(\.event)
        XCTAssertEqual(Set(names), ["workshop-select", "workshop-split", "workshop-cut", "workshop-splice", "workshop-remove", "workshop-undo",
                                    "workshop-record-start", "workshop-record-stop", "workshop-saved", "workshop-save-failed",
                                    "workshop-too-long", "workshop-tool", "workshop-open", "workshop-play", "workshop-stop"])
        for name in names { XCTAssertEqual(Names.table.events[name]?.cue, name) }
        XCTAssertTrue(Names.table.duplicates.isEmpty)
        let shapes = WorkshopCue.allCases.map { $0.render(strength: 1.5).L }
        for shape in shapes { XCTAssertFalse(shape.isEmpty); XCTAssertLessThanOrEqual(shape.map(abs).max()!, 1) }
        XCTAssertEqual(Set(shapes.map { $0.prefix(2000).map { ($0 * 1000).rounded() } }).count, shapes.count, "told apart")
    }

    func testBridgeSegmentsAreChecked() throws {
        XCTAssertEqual(PageBridge.segments([["source": "a", "start": 0, "end": 1.5]]), [.init(source: "a", start: 0, end: 1.5)])
        XCTAssertNil(PageBridge.segments([["source": "a", "start": 2, "end": 1]]))
        XCTAssertNil(PageBridge.segments([["source": "a", "start": -1, "end": 1]]))
        XCTAssertNil(PageBridge.segments("x"))
        XCTAssertNil(PageBridge.segments([["source": "a", "start": 0, "end": Double.greatestFiniteMagnitude]]))
        let rig = try PageRig(); defer { rig.close() }
        let commands = rig.host().commands
        XCTAssertNotNil(commands["workshopSave"]); XCTAssertNotNil(commands["testReminder"])
    }
}
