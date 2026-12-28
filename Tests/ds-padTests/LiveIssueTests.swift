import AppKit
import XCTest
@testable import ds_pad

/// Design MEMO-RICH R5, R7: real issues with a real image (and, on GitLab, a real attachment), through the app's own path:
/// drop → 图片/ and 附件/ → upload → issue, with the system proxy left as it is. Each test is skipped unless its variable
/// names a project you are signed in to (glab / gh); the issue is closed afterwards.
///     DS_LIVE_GITLAB=https://<your GitLab>/<group>/<project> swift test --filter LiveIssueTests
///     DS_LIVE_GITHUB=https://github.com/<owner>/<repo> swift test --filter LiveIssueTests
final class LiveIssueTests: XCTestCase {
    func testAnImageAndAnAttachmentShowUpInTheGitLabIssue() throws {
        guard let link = ProcessInfo.processInfo.environment["DS_LIVE_GITLAB"] else { throw XCTSkip("DS_LIVE_GITLAB 未设置") }
        let (memo, repository) = try note(link: link, files: ["测试 截图.png", "测试 说明.pdf"])
        let (issue, body) = try raise(memo, repository, path: { "projects/\(IssueTracker.project(repository))/issues/\($0)" }, field: "description")
        XCTAssertEqual(body.components(separatedBy: "](/uploads/").count, 3, body)
        XCTAssertTrue(body.contains("[测试 说明.pdf](/uploads/"), body); XCTAssertFalse(body.contains("图片/") || body.contains("附件/"), body)
        close(repository, ["-X", "PUT", "projects/\(IssueTracker.project(repository))/issues/\(issue)", "-f", "state_event=close"])
    }
    func testAnImageShowsUpInTheGitHubIssue() throws {
        guard let link = ProcessInfo.processInfo.environment["DS_LIVE_GITHUB"] else { throw XCTSkip("DS_LIVE_GITHUB 未设置") }
        let (memo, repository) = try note(link: link, files: ["测试 截图.png"])
        let (issue, body) = try raise(memo, repository, path: { "repos/\(repository.path)/issues/\($0)" }, field: "body")
        XCTAssertTrue(body.contains("https://github.com/user-attachments/") || body.contains("githubusercontent.com"), body)
        XCTAssertFalse(body.contains("图片/"), body)
        XCTAssertNil(memo.issueDone?.notice)
        close(repository, ["-X", "PATCH", "repos/\(repository.path)/issues/\(issue)", "-f", "state=closed"])
    }

    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-pad-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A note made the way a drop makes one: the files on a drag pasteboard, stored by the app, linked in the text.
    private func note(link: String, files: [String]) throws -> (MemoSession, MemoRepository) {
        let size = NSSize(width: 64, height: 40), picture = NSImage(size: size)
        picture.lockFocus(); NSColor.systemTeal.setFill(); NSRect(origin: .zero, size: size).fill(); picture.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: picture.tiffRepresentation!)?.representation(using: .png, properties: [:]))
        let urls = try files.map { name in
            let url = folder.appendingPathComponent(name)
            try (name.hasSuffix(".png") ? png : Data("%PDF-1.4\n% DS Control 自动验证\n".utf8)).write(to: url); return url
        }
        let board = NSPasteboard(name: .init("ds-pad-tests-\(UUID().uuidString)")); defer { board.releaseGlobally() }
        board.clearContents(); board.writeObjects(urls as [NSURL])

        let memo = MemoSession().useThisMac(); memo.store = MemoStore(folder: folder.appendingPathComponent("notes", isDirectory: true))
        try FileManager.default.createDirectory(at: memo.store.folder, withIntermediateDirectories: true)
        let lines = try memo.store.addFiles(AppSystemAccess.files(on: board), at: Date())
        let text = "DS Control 自动验证（MEMO-RICH），验完关闭。\n\n" + lines.joined(separator: "\n")
        try MemoStore.note(title: "MEMO-RICH 带图验证", time: Date(), seconds: 1, tags: [], audio: "", text: text)
            .write(to: memo.store.folder.appendingPathComponent("n.md"), atomically: true, encoding: .utf8)
        if MemoRepository.parse(link: link)?.path == MemoSession.feedbackRepository.path { return (memo, MemoSession.feedbackRepository) }
        var added: Result<MemoRepository, Error>?
        memo.addRepository(link: link) { added = $0 }
        wait { added != nil }
        return (memo, try XCTUnwrap(added?.get()))
    }
    /// Raises the note and reads the issue's text back from the tracker.
    private func raise(_ memo: MemoSession, _ repository: MemoRepository, path: (String) -> String, field: String) throws -> (String, String) {
        try memo.raise("n.md", to: repository.id)
        wait(seconds: 90) { memo.issueDone != nil }
        let issue = try XCTUnwrap(memo.issueDone?.link.flatMap(URL.init(string:)), memo.issueDone?.error ?? "没有结果")
        print("LIVE issue:", issue, memo.issueDone?.notice ?? "")
        var fetched: Result<Data, Error>?
        IssueTracker.run(repository, ["api", "--hostname", repository.host, path(issue.lastPathComponent)]) { fetched = $0 }
        wait { fetched != nil }
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: fetched!.get()) as? [String: Any])[field] as? String ?? ""
        print("LIVE body:", body)
        return (issue.lastPathComponent, body)
    }
    private func close(_ repository: MemoRepository, _ arguments: [String]) {
        var closed: Result<Data, Error>?
        IssueTracker.run(repository, ["api", "--hostname", repository.host] + arguments) { closed = $0 }
        wait { closed != nil }
        XCTAssertNoThrow(try closed?.get())
    }
    private func wait(seconds: TimeInterval = 30, until done: () -> Bool) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    }
}
