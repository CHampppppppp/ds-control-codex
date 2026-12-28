// Notes, reminders, the workshop and the microphone lock on fakes: both systems run this same code.
import DSAudio
import DSBase
import DSConfig
import PALTesting
import XCTest
@testable import DSTesting
@testable import DSApp
@testable import DSRuntime

final class AppWorkTests: XCTestCase {
    private final class Feed: MicrophoneFeed {
        var running: Bool { true }
        func start() throws {}
        func stop() {}
    }
    private struct Words: Transcriber {
        func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) {}
    }
    private final class Player: MemoPlaying {
        var name: String?
        var status: Any { [String: Any]() }
        func play(_ audio: URL, name: String) throws {}
        func setRate(_ rate: Float) {}
        func pause() {}
        func seek(_ seconds: Double) {}
        func stop() {}
    }

    /// The session, the workshop and the pictures get the system's parts, and what a recording does is the same everywhere.
    func testTheSystemsPartsReachWhatUsesThem() throws {
        let rig = PadRig(); defer { rig.close() }
        let notes = MemoSession.shared, lock = MicrophoneLock(audio: .init(devices: { [] }, defaultInput: { nil }, setDefaultInput: { _ in 0 }, listen: { _, _ in }))
        let kept = (notes.source, notes.player, notes.transcriber, notes.encoder, IssueTracker.runner, HapticStudio.shared.port, Workshop.shared.port, PageBridge.setupPanels, WheelImages.pick, WheelImages.app, notes.store, notes.versions, notes.tidy, notes.tidyRunner, AgentPermissions.shared.environment)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-work-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            (notes.source, notes.player, notes.transcriber, notes.encoder, IssueTracker.runner, HapticStudio.shared.port, Workshop.shared.port, PageBridge.setupPanels, WheelImages.pick, WheelImages.app, notes.store, notes.versions, notes.tidy, notes.tidyRunner, AgentPermissions.shared.environment) = kept
            notes.onRecording = { _ in }; notes.onReady = {}; notes.onFailed = {}
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("a.wav")
        var rates: [Int] = []
        let parts = WorkParts(
            notes: .init(microphone: { _, _ in Feed() }, player: { Player() }, transcriber: { Words() }, encoder: .absent(because: "a test"), tracker: { _, _, _, _, _ in },
                         agents: { MemoTidyAgents(home: folder, codexHome: nil, skillState: { _ in nil }, dsctl: nil, log: { _ in }) },
                         launch: { _, _, _, _ in nil }, start: { _, _, _, _ in .init {} }),
            clips: .init(pick: { [file] }, dropped: { [] }, outputs: { [.init(uid: "usb", name: "USB")] }, play: { clip, device in device == "usb" ? Double(clip.count) : 0 }, stop: {}, microphone: { rate, _ in rates.append(rate); return Feed() }),
            coilSounds: .init(decode: { _ in ([1], [2]) }, pick: { file }, saveTo: { _ in nil }), wheelPictures: .init(pick: { file }, app: { _ in nil }),
            setup: .init(), microphoneLock: lock, reminderVoices: { nil })
        parts.wire()
        XCTAssertTrue(notes.source is NoteRecorder); XCTAssertNil(notes.encoder)
        XCTAssertEqual(Workshop.shared.port.pick(), [file]); XCTAssertEqual(Workshop.shared.port.computer([0, 0], "usb"), 2); XCTAssertEqual(Workshop.shared.port.outputs().map(\.name), ["USB"]); XCTAssertEqual(WheelImages.pick(), file)
        try Workshop.shared.port.recorder().start(); XCTAssertEqual(rates, [48_000])

        // Nothing of this computer's is read or written: its settings, what was confirmed, the notes and their versions.
        let stores = WorkStores(local: LocalStore(), confirmed: ConfirmedValues(file: folder.appendingPathComponent("confirmed.json")), tidying: folder,
                                versions: MemoVersions(root: folder.appendingPathComponent("memo-versions", isDirectory: true)))
        stores.local.set(folder.path, forKey: "memoFolder")
        let interrupted = ["20261224-090000": MemoTidyRunner.Entry(name: "a.md", state: "running", at: 0)]
        try JSONEncoder().encode(interrupted).write(to: folder.appendingPathComponent("memo-tidy.json"))
        var cues: [String] = [], shown = 0, said: [String] = []
        var frames = 0
        rig.pad.connection.onFrame = { _, _ in frames += 1 }
        let work = AppWork(parts, session: rig.pad, store: nil, stores: stores, showWindow: { shown += 1 }, say: { said.append($0) })
        withExtendedLifetime(work) {
            XCTAssertEqual(notes.store.folder.path, folder.path)
            XCTAssertEqual(notes.tidyRunner?.entries, interrupted, "tidying goes on once the launch is over: its Agent needs the dsctl service")
            XCTAssertEqual(said.count, 1, "the voices are missing, and it says so: \(said)")
            rig.clock.runDue()
            XCTAssertEqual(notes.tidyRunner?.entries, [:], "tidying is off here: the note is let go")
            let preset = HapticEvents.shared.playPreset; defer { HapticEvents.shared.playPreset = preset }
            HapticEvents.shared.playPreset = { name, _ in cues.append(name); return true }
            notes.onRecording(true); notes.onRecording(false)
            XCTAssertEqual(cues, ["toggle-on", "toggle-off"])
            notes.onReady(); XCTAssertEqual(shown, 1)
            rig.plugIn()
            XCTAssertGreaterThan(frames, 0, "who listened before still hears the reports"); XCTAssertNotNil(Reminders.shared.battery)
        }
    }

    func testAPictureTheNotesDoNotShowBecomesPNG() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-files-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        func read(_ name: String) throws -> (data: Data, name: String)? {
            let file = folder.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            return try MemoAccess.file(at: file) { _, type in type == "heic" ? Data("png".utf8) : nil }
        }
        XCTAssertEqual(try read("a.HEIC")?.name, "a.png"); XCTAssertEqual(try read("a.HEIC")?.data, Data("png".utf8))
        XCTAssertEqual(try read("b.jpg")?.name, "b.jpg"); XCTAssertEqual(try read("c.pdf")?.data, Data("c.pdf".utf8))
        XCTAssertNil(try MemoAccess.file(at: folder) { _, _ in nil })
    }
}
