import XCTest
@testable import DSConfig

/// MT-01: tidying fixes, it never shortens. Against a made-up 74-minute
/// note (`Tests/Fixtures/memo-tidy-long.md`, 56 KB, about 19,000 characters on one line) and a
/// short summary of it (`memo-tidy-summary.md`): the summary is refused with SHORT, a tidy that only fixes
/// punctuation and paragraphs is kept, a long note goes page by page into a draft with each page held, and the note
/// changes only once every page is in.
final class MemoTidyGateTests: XCTestCase {
    typealias Host = CLIMemoTests.Host
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    static let long = MemoNote.parse(try! String(contentsOf: fixtures.appendingPathComponent("memo-tidy-long.md"), encoding: .utf8))
    static let summary = MemoNote.parse(try! String(contentsOf: fixtures.appendingPathComponent("memo-tidy-summary.md"), encoding: .utf8)).text
    static let id = "20261210-140317"

    /// The long note in the host, with a tidy job on it: the long route unless `whole`.
    func host(whole: Bool = false) -> (Host, CLIMemoNote) {
        let host = Host()
        let n = CLIMemoNote(name: "2026-12-10 1403 明年社区花园怎么种.md", note: Self.long, modified: CLIMemoTests.ms("2026-12-10T15:17:00.000"))
        host.notes.append(n)
        host.tidy = CLIMemoTidyState(enabled: true, agent: "codex", effective: true, instructions: "", agents: [], entries: [])
        host.tidyJob = ("codex-tidy", Self.id, n.name)
        host.tidyOriginal = Self.long.text
        host.tidyPages = whole ? nil : MemoTidyGate.pages(Self.long.text)
        return (host, n)
    }
    func write(_ host: Host, _ n: CLIMemoNote, _ text: String, page: Int? = nil, extra: String = "") -> CLIReply {
        let since = CLIMemoTidyTests.stamp(host.note(Self.id)?.modified ?? n.modified)
        return host.dsctl("memo write \(Self.id) --file - --unchanged-since \(since) --tidied" + (page.map { " --page \($0)" } ?? "") + extra,
                          lines: text.components(separatedBy: "\n"), agent: "codex-tidy")
    }
    /// A tidy that only touches the form: commas become full stops, a blank line every few sentences, fillers go.
    static func punctuated(_ text: String) -> String {
        var out = "", sentences = 0
        for ch in text.replacingOccurrences(of: "嗯，", with: "").replacingOccurrences(of: "啊，", with: "") {
            if ch == "，" && sentences % 3 == 0 { out += "。" } else { out.append(ch) }
            if "。？！".contains(ch) { sentences += 1; if sentences % 6 == 0 { out += "\n\n" } }
        }
        return out
    }

    // MARK: Counting

    func testRealCharactersLeaveOutFormAndFillers() {
        XCTAssertEqual(MemoTidyGate.count("嗯，就是**开源**与否。\n\n## 决策\n- 太慢！"), MemoTidyGate.count("开源与否决策太慢"))
        XCTAssertEqual(MemoTidyGate.count("开源与否决策太慢"), 8)
        XCTAssertNil(MemoTidyGate.check(original: "开源与否，决策太慢。", tidied: "开源与否：决策太慢！"))
        XCTAssertEqual(MemoTidyGate.keep, 0.9)
        let long = Self.long.text, count = MemoTidyGate.count(long)
        XCTAssertGreaterThan(count, 12_000, "the fixture is the 74-minute note")
        XCTAssertEqual(MemoTidyGate.count(Self.summary) * 100 / count, MemoTidyGate.check(original: long, tidied: Self.summary)?.percent)
    }

    func testTheLongNoteIsCutIntoPagesThatJoinBack() throws {
        let pages = try XCTUnwrap(MemoTidyGate.pages(Self.long.text))
        XCTAssertGreaterThan(pages.count, 4)
        XCTAssertEqual(pages.joined(), Self.long.text, "nothing lost or added by the cut")
        for page in pages.dropLast() {
            XCTAssertGreaterThanOrEqual(MemoTidyGate.count(page), MemoTidyGate.pageCharacters / 2)
            XCTAssertTrue(MemoTidyGate.ends.contains(page.trimmingCharacters(in: .newlines).last!), "a page ends at a sentence end")
        }
        XCTAssertNil(MemoTidyGate.pages(CLIMemoTests.meetingText), "a short note is written whole")
    }

    // MARK: Writing whole

    func testTheSummaryIsRefused() {
        for whole in [true, false] {
            let (host, n) = host(whole: whole)
            let reply = write(host, n, Self.summary, extra: " --title 社区花园种植安排")
            XCTAssertEqual(reply.code, "SHORT", reply.text)
            XCTAssertEqual(host.writes.count, 0)
            XCTAssertEqual(host.tidied, [])
            XCTAssertTrue(reply.text.contains("Only ") && reply.text.contains("% of the original is left"), reply.text)
            XCTAssertTrue(reply.text.contains("at least 90%"), reply.text)
            XCTAssertTrue(reply.text.contains("It stops following the original about"), reply.text)
            XCTAssertTrue(reply.text.contains("Put back everything that is missing"), reply.text)
        }
        // 12-10 also wrote an empty body once.
        let (host, n) = host(whole: true)
        XCTAssertEqual(write(host, n, "").code, "SHORT")
    }

    func testAPunctuationOnlyTidyIsKept() {
        let (host, n) = host(whole: true)
        let tidied = Self.punctuated(Self.long.text)
        XCTAssertNotEqual(tidied, Self.long.text)
        let reply = write(host, n, tidied, extra: " --title 社区花园怎么种")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.writes.count, 1)
        XCTAssertEqual(host.tidied, [Self.id])
        XCTAssertTrue(reply.text.contains("Marked tidied"), reply.text)
    }

    /// A short note's job is held to what the note said when it started, not to its last write: two writes of 90%
    /// each do not make 81%.
    func testTheJobIsHeldToTheOriginalNotItsLastWrite() {
        let (host, n) = host(whole: true)
        let text = Self.long.text
        host.tidyOriginal = text + text.prefix(text.count / 5)
        XCTAssertEqual(write(host, n, text).code, "SHORT")
    }

    // MARK: Page by page

    func testEachPageIsHeldAndTheNoteChangesOnceAllAreIn() throws {
        let (host, n) = host()
        let pages = try XCTUnwrap(host.tidyPages)
        // The job reads its draft's pages, not the note's lines.
        let read = host.dsctl("memo note \(Self.id) --page 2", agent: "codex-tidy")
        XCTAssertEqual(read.code, "OK", read.text)
        XCTAssertTrue(read.text.contains("page 2 of \(pages.count)"), read.text)
        XCTAssertTrue(read.text.contains("Draft: 0/\(pages.count) pages written"), read.text)
        XCTAssertTrue(read.text.contains("--page 2 --file - --unchanged-since"), read.text)
        XCTAssertEqual(read.data["text"] as? String, pages[1])
        // A person reading the same note still gets its lines.
        XCTAssertFalse(host.dsctl("memo note \(Self.id)").text.contains("Tidy draft"))

        // Half a page is refused, and says which page.
        let half = String(pages[0].prefix(pages[0].count / 2))
        let short = write(host, n, half, page: 1)
        XCTAssertEqual(short.code, "SHORT", short.text)
        XCTAssertTrue(short.text.contains("Page 1: only"), short.text)
        XCTAssertTrue(host.tidyWritten.isEmpty)

        for (i, page) in pages.enumerated() {
            let reply = write(host, n, Self.punctuated(page), page: i + 1, extra: i == 0 ? " --title 社区花园怎么种" : "")
            XCTAssertEqual(reply.code, "OK", "page \(i + 1): \(reply.text)")
            if i < pages.count - 1 {
                XCTAssertEqual(host.writes.count, 0, "the note waits for every page")
                XCTAssertEqual(host.tidied, [])
                XCTAssertTrue(reply.text.contains("Page \(i + 1) of \(pages.count) kept in the tidy draft"), reply.text)
                XCTAssertTrue(reply.text.contains("--page \(i + 2)"), reply.text)
            } else {
                XCTAssertTrue(reply.text.contains("Marked tidied"), reply.text)
            }
        }
        XCTAssertEqual(host.writes.count, 1)
        XCTAssertEqual(host.tidied, [Self.id])
        XCTAssertEqual(host.writes.last?.title, "社区花园怎么种", "the title given with page 1")
        let written = try XCTUnwrap(host.writes.last?.text)
        XCTAssertNil(MemoTidyGate.check(original: Self.long.text, tidied: written))
    }

    func testPageNeedsTheLongRoute() {
        let (host, n) = host(whole: true)
        XCTAssertEqual(write(host, n, Self.long.text, page: 1).code, "USAGE")
        let (long, m) = self.host()
        XCTAssertEqual(write(long, m, "x", page: 999).code, "BAD_VALUE")
        // Without --tidied, --page is not a person's write either.
        let since = CLIMemoTidyTests.stamp(m.modified)
        XCTAssertEqual(long.dsctl("memo write \(Self.id) --file - --unchanged-since \(since) --page 1", lines: ["x"]).code, "USAGE")
    }
}
