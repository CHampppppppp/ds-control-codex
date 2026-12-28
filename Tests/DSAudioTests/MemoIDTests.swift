import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
#if os(Windows)
import WinSDK
#endif
@testable import DSAudio
@testable import DSTesting

/// AC-COVER B9: each note's id (the recording's), given to notes from before ids without touching anything else, and
/// the versions kept before each change `dsctl` makes. Temporary folders only: never the user's notes, never the Trash.
final class MemoIDTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("memo-id-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("录音"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func write(_ name: String, _ text: String, created: TimeInterval, modified: TimeInterval) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: created), .modificationDate: Date(timeIntervalSince1970: modified)],
                                              ofItemAtPath: file.path)
        #if os(Windows)
        // Foundation takes the time of creation there and does not set it.
        let ticks = UInt64((created + 11_644_473_600) * 10_000_000)
        var time = FILETIME(dwLowDateTime: DWORD(truncatingIfNeeded: ticks), dwHighDateTime: DWORD(ticks >> 32))
        let handle = file.path.withCString(encodedAs: UTF16.self) { CreateFileW($0, DWORD(FILE_WRITE_ATTRIBUTES), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
        defer { CloseHandle(handle) }
        XCTAssertTrue(SetFileTime(handle, &time, nil, nil))
        #endif
        return file
    }
    func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
    func audio(_ name: String) -> URL {
        let file = folder.appendingPathComponent("录音/" + name)
        FileManager.default.createFile(atPath: file.path, contents: Data())
        return file
    }

    func testANewNoteHasItsRecordingsID() throws {
        let store = MemoStore(folder: folder), time = Date(timeIntervalSince1970: 3600)
        let first = try store.save(title: "周会", time: time, seconds: 3, tags: [], audio: audio("20261127-210512.m4a"), text: "正文")
        XCTAssertEqual(MemoStore.parse(try text(first)).id, "20261127-210512")
        XCTAssertTrue(try text(first).hasPrefix("---\nid: 20261127-210512\ntitle: \"周会\"\n"))
        // Another note for the same recording (it was saved twice): the id stays one note's own.
        let again = try store.save(title: "周会", time: time, seconds: 3, tags: [], audio: audio("20261127-210512.m4a"), text: "")
        XCTAssertEqual(MemoStore.parse(try text(again)).id, "20261127-210512-2")
        // A recording named some other way is still the note's name; one no id can be is not.
        let other = try store.save(title: "", time: time, seconds: 1, tags: [], audio: audio("a.wav"), text: "")
        XCTAssertEqual(MemoStore.parse(try text(other)).id, "a")
        let odd = try store.save(title: "", time: time, seconds: 1, tags: [], audio: audio("会 议.wav"), text: "")
        XCTAssertEqual(MemoStore.parse(try text(odd)).id, MemoNote.id(time))
    }

    func testOldNotesGetAnIDAndNothingElseChanges() throws {
        let legacy = "---\ntitle: \"旧\"\ntime: 2026-11-27 21:05\nduration: 3\ntags: [\"工作\"]\naudio: \"录音/20261127-210512.m4a\"\nsource: \"other app\"\n---\n\n正文\n\n第二段\n"
        let old = try write("2026-11-27 2105 旧.md", legacy, created: 1000, modified: 1_790_000_000)
        let copy = try write("2026-11-27 2105 旧 2.md", legacy, created: 2000, modified: 1_790_000_100)
        let typed = try write("2026-11-28 0900 买菜.md", "---\ntitle: \"买菜\"\ntime: 2026-11-28 09:00\nduration: 0\ntags: []\naudio: \"\"\n---\n\n牛奶\n",
                              created: 3000, modified: 1_790_000_200)
        let bad = try write("坏.md", "---\nid: ../x\ntitle: \"坏\"\ntime: 2026-11-29 10:00\nduration: 0\ntags: []\naudio: \"\"\n---\n\n\n", created: 4000, modified: 1_790_000_300)
        let plain = try write("plain.md", "随便写写\n", created: 5000, modified: 1_790_000_400)
        let store = MemoStore(folder: folder)

        XCTAssertEqual(store.assignIDs(), 4)
        XCTAssertEqual(try text(old), legacy.replacingOccurrences(of: "---\ntitle:", with: "---\nid: 20261127-210512\ntitle:"),
                       "only the id line is new; the user's own header line and the text stay")
        XCTAssertEqual(MemoStore.parse(try text(copy)).id, "20261127-210512-2", "the copy made later gets the suffix")
        let time = try XCTUnwrap(MemoStore.parse(try text(typed)).time)
        XCTAssertEqual(MemoStore.parse(try text(typed)).id, MemoNote.id(time))
        XCTAssertEqual(MemoStore.parse(try text(bad)).id, MemoNote.id(try XCTUnwrap(MemoStore.parse(try text(bad)).time)))
        XCTAssertEqual(try text(plain), "随便写写\n", "a file without the header is named by its file name")
        for (file, seconds) in [(old, 1_790_000_000.0), (copy, 1_790_000_100), (typed, 1_790_000_200), (bad, 1_790_000_300)] {
            XCTAssertEqual(MemoStore.modified(file), seconds * 1000, "\(file.lastPathComponent) keeps its time of change")
        }
        XCTAssertEqual(store.assignIDs(), 0, "once is enough")
        XCTAssertEqual(store.ids.count, 4)
    }

    func testAWriteBackKeepsTheIDAndTheOtherHeaderLines() throws {
        let legacy = "---\nid: keep-me\ntitle: \"旧\"\ntime: 2026-11-27 21:05\nduration: 3\ntags: []\naudio: \"\"\nsource: \"other app\"\n---\n\n正文\n"
        let file = try write("2026-11-27 2105 旧.md", legacy, created: 1000, modified: 1_790_000_000)
        let plain = try write("plain.md", "随便写写\n", created: 2000, modified: 1_790_000_000)
        let store = MemoStore(folder: folder)
        _ = try store.update(file.lastPathComponent, title: "旧", tags: ["工作"], text: "改过", modified: MemoStore.modified(file))
        let after = MemoStore.parse(try text(file))
        XCTAssertEqual(after.id, "keep-me")
        XCTAssertEqual(after.extra, ["source: \"other app\""])
        XCTAssertEqual(after.tags, ["工作"]); XCTAssertEqual(after.text, "改过")
        // A file without the header gets one, with an id, on its first write.
        _ = try store.update("plain.md", title: "随便", tags: [], text: "随便写写", modified: MemoStore.modified(plain))
        let headed = MemoStore.parse(try text(folder.appendingPathComponent(MemoStore.fileName(title: "随便", time: Date(timeIntervalSince1970: 1_790_000_000)) + ".md")))
        XCTAssertTrue(headed.headed)
        XCTAssertEqual(headed.id, MemoNote.id(Date(timeIntervalSince1970: 1_790_000_000)))
    }

    // MARK: Versions

    func testVersionsKeepTheFirstAndTheNewest() throws {
        let versions = MemoVersions(root: folder.appendingPathComponent("versions"))
        XCTAssertEqual(try versions.keep("n1", file: "v1", at: Date(timeIntervalSince1970: 1000)), 1)
        XCTAssertEqual(try versions.keep("n1", file: "v1"), 1, "the same text again is not kept twice")
        XCTAssertEqual(versions.list("n1").first?.saved, Date(timeIntervalSince1970: 1000))
        for n in 2...25 { XCTAssertEqual(try versions.keep("n1", file: "v\(n)"), n) }
        let kept = versions.list("n1")
        XCTAssertEqual(kept.count, MemoVersions.most)
        XCTAssertEqual(kept.first?.number, 1); XCTAssertEqual(kept.first?.file, "v1")
        XCTAssertEqual(kept[1].number, 7); XCTAssertEqual(kept.last?.number, 25)
        XCTAssertEqual(try versions.keep("n1", file: "v1"), 26, "numbers are never used again")
        XCTAssertThrowsError(try versions.keep("../x", file: "v"))
        XCTAssertTrue(versions.list("../x").isEmpty)
        XCTAssertTrue(versions.list("n2").isEmpty)
    }

    func testAWriteFromDsctlKeepsWhatTheNoteSaidFirst() throws {
        let session = MemoSession()
        session.store = MemoStore(folder: folder)
        session.versions = MemoVersions(root: folder.appendingPathComponent("versions"))
        let file = try session.store.save(title: "周会", time: Date(timeIntervalSince1970: 3600), seconds: 3, tags: [], audio: audio("20261127-210512.m4a"), text: "正文")
        let original = try text(file), name = file.lastPathComponent

        XCTAssertThrowsError(try session.write(name, title: "周会", tags: [], text: "改过", modified: MemoStore.modified(file) - 5000)) {
            XCTAssertTrue($0 is MemoStore.Conflict)
        }
        XCTAssertTrue(session.versions.list("20261127-210512").isEmpty, "nothing is kept for a write that did not happen")

        let first = try session.write(name, title: "周会纪要", tags: ["工作"], text: "改过", modified: MemoStore.modified(file))
        XCTAssertEqual(first.version, 1)
        XCTAssertNotEqual(first.name, name, "a new title renames the file")
        XCTAssertEqual(session.versions.list("20261127-210512").first?.file, original)
        let second = try session.write(first.name, title: "周会纪要", tags: ["工作"], text: "又改过", modified: first.modified)
        XCTAssertEqual(second.version, 2)
        XCTAssertEqual(MemoStore.parse(session.versions.list("20261127-210512")[1].file).text, "改过")
        XCTAssertEqual(MemoStore.parse(try text(folder.appendingPathComponent(second.name))).id, "20261127-210512")

        // A file without the header: its id comes with this write, its old text is version 1.
        let plain = try write("plain.md", "随便写写\n", created: 1000, modified: 1_790_000_000)
        let given = try session.write("plain.md", title: "随便", tags: [], text: "随便写写", modified: MemoStore.modified(plain))
        let id = try XCTUnwrap(MemoStore.parse(try text(folder.appendingPathComponent(given.name))).id)
        XCTAssertEqual(given.version, 1)
        XCTAssertEqual(session.versions.list(id).first?.file, "随便写写\n")
    }
}
