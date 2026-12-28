import AppKit
import WebKit
import XCTest
@testable import ds_pad

/// 0.5.6 (12-08): 随手记 opened a dark, empty panel, its page 0 high. This opens the real window around a stand-in page that
/// says it is ready, records, and measures. The window takes the keyboard from whoever works at the computer, so only with
/// `REAL_WINDOWS=1`: `REAL_WINDOWS=1 node scripts/swift-test-fast.mjs -O --only ds_padTests`.
final class MemoPanelLayoutTests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["REAL_WINDOWS"] != nil else { throw XCTSkip("set REAL_WINDOWS=1: takes the keyboard") }
    }
    private func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    }
    private func flow(_ panel: NotePage, _ session: MemoSession) -> MemoPanelFlow {
        let flow = MemoPanelFlow(session: session, port: .init(startDictation: { false }, endDictation: {}, dropped: { [] }, chosen: { [] }, open: { _ in }, pad: { _, _ in nil }),
                                 surface: panel)
        panel.attach(flow)
        return flow
    }
    private final class Source: RecordingSource {
        func start(to file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: WAV.header(dataBytes: 4800) + Data(repeating: 1, count: 4800))
        }
        func stop() {}
        func peaks(from: Int) -> [Int] { [40, 80] }
        func watch(_ lost: @escaping (RecordingStop) -> Void) {}
    }

    func testThePageKeepsTheRoomWhileTheRecordingCardShows() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memo-panel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = folder.appendingPathComponent("ui", isDirectory: true)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        // The page's scripts come from the app's scheme (its CSP allows no inline script).
        try #"<!doctype html><html><body><div id="root"></div><script src="./page.js"></script></body></html>"#.write(to: site.appendingPathComponent("memo-editor.html"), atomically: true, encoding: .utf8)
        try """
        window.levels = 0
        window.__dsMemoEditor = { set() {}, focus() {}, close() {}, level() { window.levels += 1 } }
        window.webkit.messageHandlers.memoEditor.postMessage({ type: 'ready' })
        """.write(to: site.appendingPathComponent("page.js"), atomically: true, encoding: .utf8)

        let session = MemoSession().useThisMac(); session.store = MemoStore(folder: folder.appendingPathComponent("notes")); session.source = Source()
        let windows = SeenWindows(MacPageWindows(resources: AppResources(root: site))), panel = NotePage(in: windows, local: LocalStore()), memo = flow(panel, session)
        let editor = try XCTUnwrap(windows.panel), web = try XCTUnwrap(editor.web)
        func levels() -> Int {
            var count = -1, done = false
            web.evaluateJavaScript("window.levels") { value, _ in count = (value as? Int) ?? 0; done = true }
            wait(2) { done }; return count
        }
        func recordAndMeasure(_ when: String) {
            let before = levels()
            // The card has been handed new cells (the page counts them).
            wait(5) { levels() > before + 1 }
            web.window?.contentView?.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(web.frame.height, 300, "\(when): the page must fill the panel, not be squeezed to nothing")
        }
        memo.toggle()
        recordAndMeasure("first recording")
        // 0.5.6 rebuild (12-08 17:02): from the tidy-up form, 随手记 saves that note and starts the next one. A
        // native buttons row was then all hidden too, and the room went to it instead.
        memo.toggle(); wait(1.5)
        memo.toggle()
        recordAndMeasure("a recording started from the form")
        memo.toggle(); wait(1.5)
    }

    /// SHAPE-11 (S9): the shell is rounded `AwayShape.panel`; the page stands inside its margin, whatever the window's size.
    func testThePageStandsInsideTheCard() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memo-card-\(UUID().uuidString)", isDirectory: true)
        let windows = SeenWindows(MacPageWindows(resources: AppResources(root: folder))), note = NotePage(in: windows, local: LocalStore())
        note.show(); defer { note.hide() }
        let made = try XCTUnwrap(windows.panel), web = try XCTUnwrap(made.web), shell = try XCTUnwrap(made.panel.contentView)
        XCTAssertEqual(shell.layer?.cornerRadius, AwayShape.panel); XCTAssertEqual(shell.layer?.masksToBounds, true)
        XCTAssertEqual(web.frame, CGRect(x: 18, y: 18, width: 404, height: 524))
        made.panel.setFrame(NSRect(x: 100, y: 100, width: 500, height: 600), display: false)
        XCTAssertEqual(web.frame, CGRect(x: 18, y: 18, width: 464, height: 564))
        made.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))   // as AppKit says after an edge was dragged
        // Moved by the user: the next time it opens on its own side again, as large as it was left.
        note.hide(); note.show()
        XCTAssertEqual(made.panel.frame.size, NSSize(width: 500, height: 600)); XCTAssertNotEqual(made.panel.frame.minX, 100)
    }

    /// FIX-PANEL-FORM (12-08): the installed panel kept its native form after 录音 and the page's controller-driven form
    /// (PADUI 8.1, M2) never showed: nothing called the page's `review`. Now the page gets the recording, and the page's messages save the note with its title and tags.
    func testThePageDrawsTheTidyUpFormAndSavesThroughThePanel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memo-form-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = folder.appendingPathComponent("ui", isDirectory: true)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try #"<!doctype html><html><body><div id="root"></div><script src="./page.js"></script></body></html>"#.write(to: site.appendingPathComponent("memo-editor.html"), atomically: true, encoding: .utf8)
        try """
        window.reviews = []; window.closes = 0; window.hint = ''
        window.__dsMemoEditor = { set() {}, focus() {}, level() {}, hint(text) { window.hint = text }, review(state) { window.reviews.push(state) }, close() { window.closes += 1 }, sound(peaks) { window.shape = peaks } }
        window.webkit.messageHandlers.memoEditor.postMessage({ type: 'ready' })
        """.write(to: site.appendingPathComponent("page.js"), atomically: true, encoding: .utf8)

        let notes = folder.appendingPathComponent("notes", isDirectory: true)
        let session = MemoSession().useThisMac(); session.store = MemoStore(folder: notes); session.source = Source()
        let windows = SeenWindows(MacPageWindows(resources: AppResources(root: site))), panel = NotePage(in: windows, local: LocalStore()), memo = flow(panel, session)
        let editor = try XCTUnwrap(windows.panel), web = try XCTUnwrap(editor.web)
        func page(_ script: String) -> Any? {
            var result: Any?, done = false
            web.evaluateJavaScript(script) { value, _ in result = value; done = true }
            wait(2) { done }; return result
        }
        memo.toggle(); wait(1)
        memo.toggle(); wait(3) { (page("window.reviews.length") as? Int) == 1 }
        XCTAssertEqual(memo.stage, .review)
        XCTAssertEqual(page("window.reviews.length") as? Int, 1, "the page is asked to draw the form")
        XCTAssertEqual((page("window.reviews[0].stamp") as? String)?.isEmpty, false)
        XCTAssertEqual(page("window.reviews[0].target") as? String, "")
        XCTAssertEqual(page("window.hint") as? String, "", "nothing to say under the form")
        wait(3) { (page("(window.shape || []).length") as? Int ?? 0) > 0 }
        XCTAssertGreaterThan(page("(window.shape || []).length") as? Int ?? 0, 0, "the page gets the recording's whole shape")

        func send(_ body: [String: Any]) -> String? {
            var error: String? = "no reply"
            editor.events.message(body) { _, reason in error = reason }
            return error
        }
        // MP-01: the sound card plays the recording just made through the session's player, under the panel's own name.
        func ask(_ body: [String: Any]) -> [String: Any]? {
            var answer: Any?
            editor.events.message(body) { value, _ in answer = value }
            return answer as? [String: Any]
        }
        XCTAssertEqual(ask(["type": "play"])?["playing"] as? Bool, true)
        XCTAssertEqual(session.player.name?.hasPrefix("memo-panel:"), true)
        XCTAssertEqual(ask(["type": "pause"])?["playing"] as? Bool, false)
        XCTAssertNotNil(ask(["type": "seek", "at": 0.05])?["position"])
        XCTAssertNil(send(["type": "change", "text": "说的话"]))
        XCTAssertNil(send(["type": "form", "title": "手柄存的", "tags": ["灵感"], "target": ""]))
        XCTAssertNil(send(["type": "save"]))
        XCTAssertEqual(memo.stage, .closed, "only the note: saved and closed")
        XCTAssertNil(session.player.name, "closing the panel stops its recording")
        wait(1) { (page("window.closes") as? Int ?? 0) > 0 }
        XCTAssertGreaterThan(page("window.closes") as? Int ?? 0, 0, "the page goes back to the bare editor")
        let saved = try FileManager.default.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }
        XCTAssertEqual(saved.count, 1)
        let note = MemoStore.parse(try String(contentsOf: try XCTUnwrap(saved.first), encoding: .utf8))
        XCTAssertEqual(note.tags, ["灵感"]); XCTAssertEqual(note.title, "手柄存的")
        XCTAssertTrue(note.text.contains("说的话"))

        // The next recording says what is going on again, until its own review.
        memo.toggle(); wait(0.5)
        XCTAssertEqual((page("window.hint") as? String)?.isEmpty, false)
        memo.toggle(); wait(3) { (page("window.reviews.length") as? Int) == 2 }
        XCTAssertNil(send(["type": "discard"]))
        XCTAssertEqual(memo.stage, .closed, "取消 (already asked on the page) deletes it")
    }
}
