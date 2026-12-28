import DSBase
import DSRuntime
import Foundation
import PAL
import PALTesting
import XCTest
@testable import DSAudio
@testable import DSConfig

/// A note's and a clip's recording on a microphone the test speaks into: both systems run this same code.
final class RecordersTests: XCTestCase {
    private final class Feed<Sample>: MicrophoneFeed {
        let rate: Int, take: (UnsafeBufferPointer<Sample>) -> Void
        var running = false, fail: Error?, stops = 0, firstSoundLimit = NoteRecorder.silentLimit
        init(_ rate: Int, _ take: @escaping (UnsafeBufferPointer<Sample>) -> Void) { self.rate = rate; self.take = take }
        func start() throws { if let fail { throw fail }; running = true }
        func stop() { running = false; stops += 1 }
        func say(_ samples: [Sample]) { samples.withUnsafeBufferPointer(take) }
    }
    private var folder: URL!, clock: VirtualLoop!, kept: (any EngineLoop, any EngineClock)!, lost: [RecordingStop] = []

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-recorders-" + UUID().uuidString)
        clock = VirtualLoop(); kept = (AppEngine.loop, AppEngine.clock); AppEngine.loop = clock; AppEngine.clock = clock; lost = []
    }
    override func tearDown() { (AppEngine.loop, AppEngine.clock) = kept; try? FileManager.default.removeItem(at: folder) }

    private func note(fail: Error? = nil) throws -> (recorder: NoteRecorder, feed: Feed<Int16>, file: URL) {
        var feed: Feed<Int16>!
        let recorder = NoteRecorder { feed = Feed($0, $1); feed.fail = fail; return feed }, file = folder.appendingPathComponent("a.wav")
        try recorder.start(to: file); recorder.watch { [unowned self] in lost.append($0) }
        return (recorder, feed, file)
    }

    func testANoteIsOnDiskAsItIsSpokenAndPlayableOnceItEnds() throws {
        let (recorder, feed, file) = try note()
        XCTAssertEqual(feed.rate, 24_000)
        feed.say([Int16](repeating: 256, count: 100)); feed.say([]); feed.say([Int16](repeating: .max, count: 380))
        XCTAssertEqual(recorder.peaks(from: 0), [127, 127]); XCTAssertEqual(recorder.peaks(from: 1), [127]); XCTAssertEqual(recorder.peaks(from: 2), []); XCTAssertEqual(recorder.peaks(from: -1).count, 2)
        recorder.stop()
        XCTAssertEqual(feed.stops, 1)
        let data = try Data(contentsOf: file)
        XCTAssertEqual(data.count, 44 + 960); XCTAssertEqual(data.prefix(44), WAV.header(dataBytes: 960))
        XCTAssertEqual(Array(data[44..<46]), [0, 1]); XCTAssertEqual(Array(data.suffix(2)), [255, 127])
        clock.advance(by: 10); XCTAssertEqual(lost, [], "it was stopped")
        // Again with the same recorder: from nothing.
        let next = folder.appendingPathComponent("b.wav")
        try recorder.start(to: next); XCTAssertEqual(recorder.peaks(from: 0), []); recorder.stop()
        XCTAssertEqual(try Data(contentsOf: next), WAV.header(dataBytes: 0)); XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testAMicrophoneThatWentIsToldOnceAndSoIsThreeSecondsWithoutSound() throws {
        let (gone, feed, _) = try note()
        clock.advance(by: 1); XCTAssertEqual(lost, [])
        feed.running = false; clock.advance(by: 0.5); XCTAssertEqual(lost, [.deviceLost])
        clock.advance(by: 5); XCTAssertEqual(lost.count, 1); gone.stop()

        lost = []
        let (silent, still, file) = try note()
        clock.advance(by: 2.5); still.say([1, 2]); clock.advance(by: 3)
        XCTAssertEqual(lost, [], "three seconds from the last sound, not from the start")
        clock.advance(by: 0.5); XCTAssertEqual(lost, [.deviceLost]); XCTAssertTrue(still.running)
        silent.stop(); XCTAssertEqual(try Data(contentsOf: file).count, 48, "what was heard is kept")

        lost = []
        let (slow, opening, _) = try note()
        opening.firstSoundLimit = 6
        clock.advance(by: 5.5); XCTAssertEqual(lost, [], "a microphone that takes long to open")
        opening.say([1]); clock.advance(by: 3); XCTAssertEqual(lost, [])
        clock.advance(by: 0.5); XCTAssertEqual(lost, [.deviceLost], "three seconds again once it spoke")
        slow.stop()
    }

    func testASoundThatDoesNotStartSaysWhyAndLeavesNoFile() {
        let texts: [(Error, String, String)] = [
            (MicrophoneProblem.unavailable, L10n.t("app.microphone.unavailable.error"), L10n.t("app.microphone.unavailable.error")),
            (MicrophoneProblem.refused("-50"), L10n.t("app.microphone.openFailed.error", ["error": "-50"]), L10n.t("app.microphone.openFailed.error", ["error": "-50"])),
            (MicrophoneProblem.controllerOverBluetooth, L10n.t("app.memo.bluetoothInput.error"), L10n.t("app.workshop.bluetoothInput.error")),
        ]
        for (error, memo, workshop) in texts {
            XCTAssertThrowsError(try note(fail: error)) { XCTAssertTrue($0 is MemoError); XCTAssertEqual($0.localizedDescription, memo) }
            XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: folder.path), [])
            XCTAssertThrowsError(try ClipRecorder { let feed = Feed($0, $1); feed.fail = error; return feed }.start()) { XCTAssertTrue($0 is WorkshopError); XCTAssertEqual($0.localizedDescription, workshop) }
        }
        clock.advance(by: 5); XCTAssertEqual(lost, [])
    }

    func testAClipIsKeptInMemoryUpToItsLength() throws {
        var feed: Feed<Float>!
        let recorder = ClipRecorder { feed = Feed($0, $1); return feed }
        try recorder.start(); recorder.watch { [unowned self] in lost.append($0) }
        XCTAssertEqual(feed.rate, 48_000)
        feed.say([Float](repeating: 0.5, count: WorkshopAudio.cell)); feed.say([Float](repeating: -1, count: WorkshopAudio.cell))
        XCTAssertEqual(recorder.peaks(from: 0), WorkshopAudio.summary([Float](repeating: 0.5, count: WorkshopAudio.cell) + [Float](repeating: -1, count: WorkshopAudio.cell)).peak)
        XCTAssertEqual(recorder.peaks(from: 1).count, 1); XCTAssertEqual(recorder.peaks(from: 9), [])
        XCTAssertEqual(recorder.seconds, 0.02, "the sound taken, whatever the clock says")
        feed.say([1]); XCTAssertEqual(recorder.peaks(from: 2), [], "a cell is sent when it is whole")
        clock.advance(by: 10); XCTAssertEqual(lost, [], "a clip has no limit on silence")
        feed.say([Float](repeating: 0.1, count: Int(Assets.rawSeconds * WorkshopAudio.rate)))
        feed.running = false; clock.advance(by: 0.5); XCTAssertEqual(lost, [.deviceLost])
        XCTAssertEqual(recorder.stop().count, Int(Assets.rawSeconds * WorkshopAudio.rate)); XCTAssertEqual(feed.stops, 1)
    }
}
