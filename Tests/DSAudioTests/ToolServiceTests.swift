import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// AC-CLI, AC-TEXT: the handler behind `dsctl` (the engine with the App as host: human-only, busy, cues), against a stand-in for
/// the store. The socket and the real `dsctl` are in ds-padTests.
final class ToolServiceTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws { folder = try ConfigFixture.directory() }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func spin(until condition: () -> Bool, seconds: Double = 5) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    /// One call through the handler, as the socket would make it: the words of a command line.
    @discardableResult
    func handle(_ handler: ToolCommandHandler, _ line: String) -> CLIReply {
        var reply: CLIReply?
        handler.handle(CLIRequest(words: line.split(separator: " ").map(String.init))) { reply = $0 }
        spin { reply != nil }
        return reply ?? CLIReply(code: "NO_REPLY", lines: [])
    }

    // MARK: Handler

    func testAnAgentsWriteIsFeltAndEverythingElseIsSilent() throws {
        let host = FakeToolHost(history: nil)
        let handler = ToolCommandHandler(host: host)
        var cues: [ToolCue] = []
        handler.cue = { cues.append(ToolCue(rawValue: $0)!) }
        let done = handle(handler, "set haptic-strength 40%")
        XCTAssertEqual(done.code, "OK", done.text)
        XCTAssertEqual(cues, [.commit])
        XCTAssertEqual(host.commits, 1)
        XCTAssertGreaterThan(host.observed, 0, "the running content is recorded before a call")
        // The same again changes nothing: no write, no cue.
        XCTAssertEqual(handle(handler, "set haptic-strength 40%").code, "UNCHANGED")
        XCTAssertEqual(handle(handler, "set haptic-strength 60% --check").code, "CHECKED")
        XCTAssertEqual(host.commits, 1)
        XCTAssertEqual(cues, [.commit])
        // A write turned away is felt as refused; a read that fails, a read and a wrong word are not.
        XCTAssertFalse(handle(handler, "bind crss keys cmd+t").ok)
        XCTAssertEqual(cues, [.commit, .refused])
        XCTAssertFalse(handle(handler, "key crss").ok)
        handle(handler, "keys")
        handle(handler, "settings haptics")
        XCTAssertEqual(handle(handler, "frob").code, "NO_COMMAND")
        XCTAssertEqual(cues, [.commit, .refused])
        // What only the user may change is felt as refused even when it is not a write command (`skill enable`).
        XCTAssertEqual(handle(handler, "skill enable").code, "HUMAN_ONLY")
        XCTAssertEqual(cues, [.commit, .refused, .refused])
    }

    func testHumanOnlyAndBusy() throws {
        let host = FakeToolHost(history: nil)
        let handler = ToolCommandHandler(host: host)
        handler.humanOnly = ["haptics"]
        handler.cue = { _ in }
        for line in ["set haptic-strength 40%", "set haptics off", "set feel crisp"] {
            XCTAssertEqual(handle(handler, line).code, "HUMAN_ONLY", line)
        }
        XCTAssertEqual(host.commits, 0, "refused before the store")
        XCTAssertEqual(handle(handler, "set cursor-speed +1").code, "OK", "the rest is open")
        host.busy = true
        let busy = handle(handler, "set cursor-speed +1")
        XCTAssertEqual(busy.code, "BUSY")
        XCTAssertTrue(busy.text.hasPrefix("Not changed: "), busy.text)
    }

    func testUndoIsRefusedOnlyWhenItWouldChangeAHumanOnlyBlock() throws {
        let history = ConfigHistory(directory: folder.appendingPathComponent("history"))
        let host = FakeToolHost(history: history)
        let handler = ToolCommandHandler(host: host)
        handler.cue = { _ in }
        let haptics = handle(handler, "set haptic-strength 40%")
        XCTAssertEqual(haptics.code, "OK", haptics.text)
        let cursor = handle(handler, "set cursor-speed +1")
        XCTAssertEqual(cursor.code, "OK", cursor.text)
        history.flush()
        handler.humanOnly = ["haptics"]
        let name = { (reply: CLIReply) in try XCTUnwrap(reply.data["version"] as? String) }
        XCTAssertEqual(handle(handler, "undo " + (try name(haptics))).code, "HUMAN_ONLY", "taking back a haptics change changes haptics")
        let back = handle(handler, "undo " + (try name(cursor)))
        XCTAssertEqual(back.code, "OK", back.text)
    }

    func testStatusSaysWhatRunsAndAnOutsideEditThatWasNotLoaded() {
        let host = FakeToolHost(history: nil)
        let handler = ToolCommandHandler(host: host)
        let status = handle(handler, "")
        XCTAssertTrue(status.text.hasPrefix("DS Control is running · controller: USB"), status.text)
        XCTAssertTrue(status.text.contains("write --name in Chinese"), status.text)
        XCTAssertEqual(status.data["appVersion"] as? String, "9.9")
        XCTAssertEqual(status.version, host.current.version)
        XCTAssertFalse(status.text.contains("outside DS Control"))
        host.outsideEdit = "light.brightness 超出范围"
        let refused = handle(handler, "")
        XCTAssertTrue(refused.text.contains("An edit of config.json made outside DS Control was not loaded: light.brightness 超出范围"), refused.text)
        XCTAssertEqual(refused.data["outsideEdit"] as? String, "light.brightness 超出范围")
        let skill = handle(handler, "skill")
        XCTAssertTrue(skill.text.contains("Claude Code"), skill.text)
        XCTAssertEqual(handle(handler, "skill fly").code, "USAGE")
    }
}
