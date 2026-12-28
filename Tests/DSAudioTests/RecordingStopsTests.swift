import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// REC-LEVEL (issues B2 + F1): every recording or recognition that stops on its own plays one cue and says one line;
/// what was recorded is kept. Also the peak cells the shared sound strip draws.
final class RecordingStopsTests: XCTestCase {
    private var cues: [String] = []
    private var reports: [(RecordingKind, RecordingStop)] = []
    private var allowed = true

    private func stops() -> RecordingStops {
        let stops = RecordingStops()
        stops.emit = { [unowned self] in cues.append($0) }; stops.log = { _ in }
        stops.listen { [unowned self] in reports.append(($0, $1)) }
        return stops
    }
    override func setUp() { RecordingStops.microphoneAllowed = { [unowned self] in allowed } }
    override func tearDown() { RecordingStops.microphoneAllowed = { true } }

    // MARK: Workshop

    private final class Recorder: WorkshopRecording {
        var lost: ((RecordingStop) -> Void)?, fail: Error?, stopped = false
        func start() throws { if let fail { throw fail } }
        func stop() -> [Float] { stopped = true; return [Float](repeating: 0.5, count: 48_000) }
        func peaks(from: Int) -> [Int] { Array([64, 127, 0].dropFirst(min(3, from))) }
        func watch(_ lost: @escaping (RecordingStop) -> Void) { self.lost = lost }
    }
    private final class Deadline { var action: (() -> Void)? }
    private func workshop(_ recorder: Recorder, deadline: Deadline = Deadline()) -> Workshop {
        let w = Workshop(), root = FileManager.default.temporaryDirectory.appendingPathComponent("stops-\(UUID().uuidString)")
        w.root = { root }; w.log = { _ in }; w.stops = stops()
        w.port = .init(pick: { [] }, dropped: { [] }, controller: { _ in 0 }, controllerStop: {}, computer: { _, _ in 0 }, computerStop: {}, recorder: { recorder })
        w.port.schedule = { _, action in deadline.action = action; return {} }
        return w
    }

    func testWorkshopLengthLimitIsATimeoutThatKeepsTheRecording() throws {
        let recorder = Recorder()
        let deadline = Deadline(), w = workshop(recorder, deadline: deadline)
        try w.startRecording()
        XCTAssertEqual(w.level(from: 1)["peaks"] as? [Int], [127, 0])
        try XCTUnwrap(deadline.action)()
        XCTAssertTrue(recorder.stopped)
        XCTAssertEqual(reports.map(\.1), [.timeout]); XCTAssertEqual(reports.map(\.0), [.workshop])
        XCTAssertEqual(cues, [RecordingStops.event])
        XCTAssertEqual(w.level(from: 0)["stopped"] as? String, "timeout", "the page learns it on its next poll")
        XCTAssertEqual(try XCTUnwrap(try w.stopRecording())["seconds"] as? Double, 1)
        XCTAssertNil(w.level(from: 0)["stopped"], "said once")
    }

    func testWorkshopDeviceLostEndsTheRecordingOnce() throws {
        let recorder = Recorder(), w = workshop(recorder)
        try w.startRecording()
        let done = expectation(description: "lost")
        try XCTUnwrap(recorder.lost)(.deviceLost)
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
        w.endOnItsOwn(.deviceLost)   // a second notice changes nothing
        XCTAssertEqual(reports.map(\.1), [.deviceLost]); XCTAssertEqual(cues.count, 1)
        XCTAssertNotNil(try w.stopRecording())
    }

    func testWorkshopStartWithoutPermissionSaysSo() {
        let recorder = Recorder(); recorder.fail = WorkshopError("no"); allowed = false
        let w = workshop(recorder)
        XCTAssertThrowsError(try w.startRecording())
        XCTAssertEqual(reports.map(\.1), [.permission])
        allowed = true
        XCTAssertThrowsError(try w.startRecording())
        XCTAssertEqual(reports.map(\.1), [.permission, .error])
    }

    // MARK: 随手记

    private final class Source: RecordingSource {
        var lost: ((RecordingStop) -> Void)?, fail: Error?
        func start(to file: URL) throws {
            if let fail { throw fail }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: WAV.header(dataBytes: 4800) + Data(repeating: 1, count: 4800))
        }
        func stop() {}
        func peaks(from: Int) -> [Int] { from == 0 ? [10, 20] : [] }
        func watch(_ lost: @escaping (RecordingStop) -> Void) { self.lost = lost }
    }
    private struct Fail: Transcriber {
        func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) { done(.failure(MemoError("x"))) }
    }
    private func session(_ source: Source) -> (MemoSession, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = MemoSession(); session.store = MemoStore(folder: folder); session.source = source; session.transcriber = Fail(); session.stops = stops()
        return (session, folder)
    }

    func testMemoMicrophoneLostEndsTheRecordingKeepsItAndSkipsTheOrdinaryEndCue() throws {
        let source = Source(), (session, folder) = session(source)
        defer { try? FileManager.default.removeItem(at: folder) }
        var ended: [RecordingStop?] = []
        session.onRecording = { on in if !on { ended.append(session.lostReason) } }
        session.toggle()
        XCTAssertEqual(session.livePeaks(from: 0), [10, 20])
        let done = expectation(description: "lost")
        try XCTUnwrap(source.lost)(.deviceLost)
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
        XCTAssertNil(session.recording)
        XCTAssertEqual(ended, [.deviceLost], "main.swift skips 「录音结束」 while lostReason is set")
        XCTAssertNil(session.lostReason)
        XCTAssertEqual(reports.map(\.0), [.memo, .transcribe], "the kept recording is still transcribed (here it fails)")
        XCTAssertEqual(reports.map(\.1), [.deviceLost, .error])
        XCTAssertEqual(session.livePeaks(from: 0), [], "nothing live once it ended")
    }

    func testMemoEndsThroughTheSidePanelWhenItStartedIt() throws {
        let source = Source(), (session, folder) = session(source)
        defer { try? FileManager.default.removeItem(at: folder) }
        var panel = 0
        session.endLost = { panel += 1; session.toggle(typed: true) }
        session.toggle(typed: true)
        session.lost(.deviceLost)
        XCTAssertEqual(panel, 1); XCTAssertNil(session.recording)
        XCTAssertEqual(reports.map(\.1), [.deviceLost])
        session.lost(.deviceLost)
        XCTAssertEqual(reports.count, 1, "nothing to end, nothing to say")
    }

    func testMemoStartFailureSaysPermissionOrError() throws {
        let source = Source(); source.fail = MemoError("no"); allowed = false
        let (session, folder) = session(source)
        defer { try? FileManager.default.removeItem(at: folder) }
        var failed = 0; session.onFailed = { failed += 1 }
        session.toggle()
        allowed = true
        session.toggle()
        XCTAssertEqual(reports.map(\.1), [.permission, .error]); XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(failed, 0, "one cue per stop: memo-failed stays for an empty recording")
    }

    // MARK: The line, the cue, the cells

    func testTheLineIsOneShortSentence() {
        XCTAssertEqual(RecordingStops.line(.memo, .deviceLost),
                       L10n.t("app.recordingStop.line.error", ["what": L10n.t("app.recordingStop.recording.name"), "why": L10n.t("app.recordingStop.deviceLost.hint")]))
        for kind in RecordingKind.allCases { for reason in RecordingStop.allCases {
            let line = RecordingStops.line(kind, reason)
            XCTAssertFalse(line.contains("app."), line); XCTAssertFalse(line.isEmpty)
        } }
    }

    func testTheCueIsAPresetSoItPlaysOverBluetoothToo() {
        XCTAssertEqual(HapticEvents.shared.cue(for: RecordingStops.event), "tutorial-fail")
    }

    func testStatusCarriesAGrowingID() {
        let stops = stops()
        XCTAssertTrue(stops.status is NSNull)
        stops.report(.dictation, .controllerLost); stops.report(.workshop, .timeout)
        let status = stops.status as? [String: Any]
        XCTAssertEqual(status?["id"] as? Int, 2); XCTAssertEqual(status?["kind"] as? String, "workshop"); XCTAssertEqual(status?["reason"] as? String, "timeout")
    }

    func testPeakCellsAre10msAndCarryAcrossBuffers() {
        var carry: (count: Int, top: Int16) = (0, 0)
        let first: [Int16] = Array(repeating: 100, count: 150) + [Int16.max] + Array(repeating: 0, count: 150)
        let a = first.withUnsafeBytes { SoundPeaks.cells($0, rate: 24_000, carry: &carry) }
        XCTAssertEqual(a, [127], "240 samples (10 ms at 24 kHz) are a cell, its highest sample")
        XCTAssertEqual(carry.count, 61); XCTAssertEqual(carry.top, 0)
        let b = [Int16](repeating: -500, count: 179).withUnsafeBytes { SoundPeaks.cells($0, rate: 24_000, carry: &carry) }
        XCTAssertEqual(b, [1], "the cell split across two buffers")
        XCTAssertEqual(SoundPeaks.buckets([0, 0.5, -1, 0.25], every: 2), [0.5, 1])
        XCTAssertEqual(SoundPeaks.buckets([], every: 4), [])
        // Speech: one loud 10 ms in ten does not fill the bucket.
        let spoken = (0..<400).map { $0 < 40 ? Float(1) : 0.1 }
        XCTAssertEqual(SoundPeaks.buckets(spoken, every: 400), [0.33])
    }
}
