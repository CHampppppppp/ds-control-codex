import DSConfig
import Foundation
import XCTest
@testable import DSAudio

final class MemoTests: XCTestCase {
    // Design MEMO-MD R2/R3/R5, MEMO-RICH R7: images land in 图片/ under names of their own, the text shows them, and
    // they leave with the last note that shows them.
    func testImagesAreStoredFoundInTheTextAndFollowTheirNotes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MemoStore(folder: folder), time = Date(timeIntervalSince1970: 3600), png = Data([0x89, 0x50, 0x4e, 0x47])
        let path = { (line: String) in String(line.dropFirst(4).dropLast()) }   // `![](图片/x)` → `图片/x`
        let first = try store.addFiles([(png, "截图 1.PNG"), (png, "a.jpeg")], at: time).map(path), again = try store.addFiles([(png, "b.gif")], at: time).map(path)
        XCTAssertEqual(first.count, 2); XCTAssertEqual(Set(first + again).count, 3)
        XCTAssertEqual(first.map { ($0 as NSString).pathExtension }, ["png", "jpg"])
        for path in first + again {
            XCTAssertTrue(path.hasPrefix("图片/")); XCTAssertFalse(path.contains(" "))
            XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(store.image(String(path.dropFirst(3))))), png)
        }
        for name in ["../x.png", "a/b.png", ".x.png", "a b.png", "x.md", ""] { XCTAssertNil(store.image(name), name) }

        for (text, names) in [("![](图片/a.png)", ["a.png"]), ("前 ![截图](图片/a.png) 后\n![](图片/b.jpg)\n![](图片/a.png)", ["a.png", "b.jpg"]),
                              ("[链接](图片/a.png) ![](录音/a.png) ![](图片/../a.png) ![](图片/x.txt)", []), ("![多\n行](图片/a.png)", [])] {
            XCTAssertEqual(MemoStore.images(in: text), names, text)
        }

        let names = first.map { String($0.dropFirst(3)) }
        try FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let audio = store.audioFolder.appendingPathComponent("a.wav")
        FileManager.default.createFile(atPath: audio.path, contents: WAV.header(dataBytes: 0))
        let one = try store.save(title: "一", time: time, seconds: 1, tags: [], audio: audio, text: "![](\(first[0]))\n![](\(first[1]))")
        let two = try store.save(title: "二", time: time, seconds: 1, tags: [], audio: audio, text: "![](\(first[1]))")
        // Taking both images out of the first note: the one the second note still shows stays.
        _ = try store.update(one.lastPathComponent, title: "一", tags: [], text: "没图了", modified: MemoStore.modified(one))
        XCTAssertNil(store.image(names[0])); XCTAssertNotNil(store.image(names[1]))
        try store.trash(two.lastPathComponent)
        XCTAssertNil(store.image(names[1]))
        // Images named by DS Control that no note shows are orphans; files the user put there are not.
        FileManager.default.createFile(atPath: store.imageFolder.appendingPathComponent("自己的.png").path, contents: png)
        XCTAssertEqual(store.orphans, [again[0]])
    }
    // Design MEMO-RICH R7: any other file lands in 附件/ under (nearly) its own name, linked as `[name](附件/name)`, and
    // follows its notes like an image.
    func testOtherFilesAreAttachmentsUnderTheirOwnNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MemoStore(folder: folder), time = Date(timeIntervalSince1970: 3600), pdf = Data("%PDF".utf8)
        let cases: [(String, String)] = [
            ("季度 报告(终).pdf", "[季度 报告(终).pdf](附件/季度-报告-终-.pdf)"),
            ("季度 报告(终).pdf", "[季度 报告(终).pdf](附件/季度-报告-终--2.pdf)"),
            ("a.tar.gz", "[a.tar.gz](附件/a.tar.gz)"),
            ("[草稿]#1?.txt", "[草稿#1?.txt](附件/-草稿--1-.txt)"),
            (".env", "[.env](附件/env)"),
            ("图.svg", "[图.svg](附件/图.svg)"),
            ("Makefile", "[Makefile](附件/Makefile)"),
        ]
        for (name, line) in cases { XCTAssertEqual(try store.addFiles([(pdf, name)], at: time), [line], name) }
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(store.attachment("季度-报告-终-.pdf"))), pdf)
        XCTAssertThrowsError(try store.addFiles([(pdf, "小.pdf"), (Data(count: MemoStore.maxFileBytes + 1), "大.mov")], at: time)) {
            XCTAssertEqual($0.localizedDescription, L10n.t("app.memo.fileTooLarge.error"))
        }
        XCTAssertNil(store.attachment("小.pdf"), "nothing is stored when one file is refused")
        for name in ["../x.pdf", "a/b.pdf", ".x", "a b.pdf", "a(1).pdf", ""] { XCTAssertNil(store.attachment(name), name) }

        for (text, names) in [("[报告](附件/a.pdf) ![](附件/b.pdf) [x](附件/a.pdf)", ["a.pdf"]), ("[x](附件/../a.pdf) [y](附件/a b.pdf)", [])] {
            XCTAssertEqual(MemoStore.attachments(in: text), names, text)
        }
        XCTAssertEqual(MemoStore.files(in: "[r](附件/a.pdf) ![](图片/b.png)"), ["图片/b.png", "附件/a.pdf"])

        try FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let audio = store.audioFolder.appendingPathComponent("a.wav")
        FileManager.default.createFile(atPath: audio.path, contents: WAV.header(dataBytes: 0))
        let note = try store.save(title: "附", time: time, seconds: 1, tags: [], audio: audio, text: "[r](附件/a.tar.gz)\n[m](附件/Makefile)")
        XCTAssertEqual(store.orphans, ["附件/-草稿--1-.txt", "附件/env", "附件/图.svg", "附件/季度-报告-终--2.pdf", "附件/季度-报告-终-.pdf"])
        _ = try store.update(note.lastPathComponent, title: "附", tags: [], text: "[m](附件/Makefile)", modified: MemoStore.modified(note))
        XCTAssertNil(store.attachment("a.tar.gz")); XCTAssertNotNil(store.attachment("Makefile"))
        try store.trash(note.lastPathComponent)
        XCTAssertNil(store.attachment("Makefile"))
    }
    // Design VOICE R7: the header keeps tags and the recording; tags come back for the review window.
    func testNoteHeaderRoundTripsAndUnreviewedRecordingsAreFound() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MemoStore(folder: folder)
        try FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let kept = store.audioFolder.appendingPathComponent("a.wav"), waiting = store.audioFolder.appendingPathComponent("b.wav")
        for file in [kept, waiting] { FileManager.default.createFile(atPath: file.path, contents: WAV.header(dataBytes: 0)) }
        let time = Date(timeIntervalSince1970: 0)
        let note = try store.save(title: "周会: \"决定\"/下一步", time: time, seconds: 61.6, tags: ["技术", "健康"], audio: kept, text: "正文")
        XCTAssertFalse(note.lastPathComponent.contains("/")); XCTAssertFalse(note.lastPathComponent.contains(":"))
        let text = try String(contentsOf: note, encoding: .utf8)
        XCTAssertTrue(text.contains("duration: 62\n")); XCTAssertTrue(text.hasSuffix("正文\n"))
        XCTAssertEqual(MemoStore.header(text).audio, "录音/a.wav")
        XCTAssertEqual(store.tags, ["健康", "技术"])
        XCTAssertEqual(store.unfinished.map(\.lastPathComponent), ["b.wav"])
        // Design VOICE R6 rework: the default title already starts with the stamp; the file name does not repeat it.
        XCTAssertEqual(MemoStore.fileName(title: MemoStore.stamp(time) + " 周会", time: time), MemoStore.stamp(time) + " 周会")
        XCTAssertNotEqual(try store.save(title: "周会: \"决定\"/下一步", time: time, seconds: 1, tags: [], audio: waiting, text: ""), note)   // same name gets a number
    }
    /// ONE-DEV: a title is anything, and its note is saved on both systems: Windows refuses `"*?<>|` in a name.
    func testANameIsOneBothSystemsTake() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MemoStore(folder: folder), time = Date(timeIntervalSince1970: 0), audio = store.audioFolder.appendingPathComponent("a.wav")
        for title in ["Ready?", "a<b>c", "x|y", "5 * 3", "say \"hi\"", "one\u{1}two", "CON", "the end...", "tab\there"] {
            let note = try store.save(title: title, time: time, seconds: 1, tags: [], audio: audio, text: "")
            XCTAssertTrue(FileManager.default.fileExists(atPath: note.path), title)
            XCTAssertNil(note.lastPathComponent.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\*?\"<>|").union(.controlCharacters)), title)
        }
        XCTAssertEqual(MemoStore.fileName(title: "Ready?", time: time), MemoStore.stamp(time) + " Ready")
        XCTAssertEqual(MemoStore.fileName(title: "??", time: time), MemoStore.stamp(time))
        XCTAssertEqual(MemoStore.fileName(title: "👨‍👩‍👧", time: time), MemoStore.stamp(time) + " 👨‍👩‍👧")
        XCTAssertEqual(["CON.txt", "com1", "Nul", "console.txt", "COM0.log", "notes..."].map(MemoStore.attachmentFileName),
                       ["-CON.txt", "-com1", "-Nul", "console.txt", "COM0.log", "notes"])
    }
    // Design VOICE R2: a recording cut short by a crash has zero sizes in its header; repair makes it playable.
    func testRepairWritesTheSizesOfACutShortRecording() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        FileManager.default.createFile(atPath: file.path, contents: WAV.header(dataBytes: 0) + Data(count: 48000))
        XCTAssertEqual(WAV.repair(file), 1)
        XCTAssertEqual(try Data(contentsOf: file).prefix(44), WAV.header(dataBytes: 48000))
    }
    // Design VOICE §9.3: the notes tab reads the header back, renames with the title keeping the stamp,
    // refuses a save over a change made elsewhere, and trashes the note with its recording.
    func testNotesAreListedRenamedGuardedAndTrashed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MemoStore(folder: folder), time = Date(timeIntervalSince1970: 3600)
        try FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let audio = store.audioFolder.appendingPathComponent("a.wav")
        FileManager.default.createFile(atPath: audio.path, contents: WAV.header(dataBytes: 0))
        let name = try store.save(title: "旧", time: time, seconds: 5, tags: ["技术"], audio: audio, text: "第一行\n第二行").lastPathComponent
        let listed = try XCTUnwrap(store.list().first)
        XCTAssertEqual(listed.name, name); XCTAssertEqual(listed.parsed.title, "旧"); XCTAssertEqual(listed.parsed.seconds, 5)
        XCTAssertEqual(listed.parsed.tags, ["技术"]); XCTAssertEqual(listed.parsed.text, "第一行\n第二行"); XCTAssertNotNil(listed.parsed.time)
        XCTAssertThrowsError(try store.update(name, title: "新", tags: [], text: "", modified: listed.modified - 5000)) { XCTAssertTrue($0 is MemoStore.Conflict) }
        let saved = try store.update(name, title: "新", tags: ["健康"], text: "改过", modified: listed.modified)
        XCTAssertEqual(saved.name, MemoStore.stamp(time) + " 新.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        // MP-02: the Markdown to copy is the file on disk; with edits, the file as saving them would write it.
        XCTAssertEqual(try store.markdown(saved.name), try String(contentsOf: folder.appendingPathComponent(saved.name), encoding: .utf8))
        let draft = try store.markdown(saved.name, title: "再改", tags: ["技术"], text: "没存的")
        XCTAssertEqual(MemoNote.parse(draft).title, "再改"); XCTAssertEqual(MemoNote.parse(draft).text, "没存的")
        XCTAssertEqual(MemoNote.parse(draft).audio, MemoNote.parse(try store.markdown(saved.name)).audio)
        XCTAssertTrue(draft.hasPrefix("---\n"))
        let read = try store.read(saved.name)
        XCTAssertEqual(read.parsed.text, "改过"); XCTAssertEqual(read.audio?.lastPathComponent, "a.wav"); XCTAssertEqual(read.modified, saved.modified)
        XCTAssertThrowsError(try store.read("../" + saved.name))
        try store.trash(saved.name)
        XCTAssertTrue(store.list().isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
    }
}
