import XCTest
@testable import DSConfig

/// PICK-KEYS entry and replies: `dsctl pick keys`, `pick type`, `pick clipboard` (read) and `pick clipboard set`, and the
/// same steps as lines of `pick run`.
final class PickKeysEntryTests: XCTestCase {
    func testKeysAreReadAsCombinationsOfKeyCodesModifiersFirst() {
        let host = PickLabHost()
        host.nextOutcome = .sent(tier: .confirm, input: .keys([[55, 0], [55, 8]]), sent: 2)
        let reply = host.run(#"pick keys cmd+a c+cmd --why "copy the terminal""#)
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.lastInput, CLIPickInputRequest(input: .keys([[55, 0], [55, 8]]), why: "copy the terminal", agent: "Claude Code"))
        XCTAssertTrue(reply.text.contains("cmd+a cmd+c"), reply.text)
        XCTAssertTrue(reply.text.contains("dsctl pick clipboard"), "a copy says how to read it: \(reply.text)")
        // Other spellings of a key, a key alone, `+` as a key.
        _ = host.run("pick keys Enter esc alt+left cmd++")
        XCTAssertEqual(host.lastInput?.input, .keys([[36], [53], [58, 123], [55, 24]]))
        _ = host.run("pick keys cmd+v --app Chrome --no-refresh")
        XCTAssertEqual(host.lastInput?.app, "Chrome")
        XCTAssertEqual(host.lastInput?.noRefresh, true)
    }

    func testKeysThatAreNotOneCombinationAreRefusedWithTheNextStep() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick keys").code, "USAGE")
        let unknown = host.run("pick keys cmd+bogus")
        XCTAssertEqual(unknown.code, "BAD_VALUE")
        XCTAssertTrue(unknown.text.contains("dsctl keyboard"), unknown.text)
        XCTAssertEqual(host.run("pick keys cmd+shift").code, "BAD_VALUE", "modifiers alone")
        XCTAssertEqual(host.run("pick keys a+b").code, "BAD_VALUE", "two keys")
        XCTAssertEqual(host.run("pick keys " + Array(repeating: "tab", count: PickRegistry.maxKeyCombos + 1).joined(separator: " ")).code, "TOO_LONG")
        XCTAssertNil(host.lastInput, "nothing reached the App")
    }

    func testShortcutsTheSystemAnswersAreRefused() {
        let host = PickLabHost()
        for combo in ["cmd+space", "cmd+tab", "shift+cmd+tab", "ctrl+up", "ctrl+cmd+q", "cmd+option+escape", "fn+f", "rightcmd+space"] {
            let reply = host.run("pick keys \(combo)")
            XCTAssertEqual(reply.code, "SYSTEM_SHORTCUT", "\(combo): \(reply.text)")
            XCTAssertTrue(reply.text.contains("dsctl pick target"), reply.text)
        }
        XCTAssertNil(host.lastInput)
        // The same key with other modifiers is the app's own.
        host.nextOutcome = .sent(tier: .direct, input: .keys([[49]]), sent: 1)
        XCTAssertEqual(host.run("pick keys space shift+tab cmd+q").code, "OK")
    }

    func testTypeTakesOneLineAndTheReplyNeverRepeatsTheText() {
        let host = PickLabHost()
        host.nextOutcome = .sent(tier: .direct, input: .type("ls -la ~/secret"), sent: 1)
        let reply = host.run(#"pick type "ls -la ~/secret""#)
        XCTAssertEqual(host.lastInput?.input, .type("ls -la ~/secret"))
        XCTAssertFalse(reply.text.contains("secret"), reply.text)
        XCTAssertTrue(reply.text.contains("15"), "says how many characters: \(reply.text)")
        XCTAssertEqual(host.run("pick type").code, "USAGE")
        let lines = host.run("pick type $'a\\nb'".replacingOccurrences(of: "$'a\\nb'", with: "\"a\nb\""))
        XCTAssertEqual(lines.code, "BAD_VALUE")
        XCTAssertTrue(lines.text.contains("dsctl pick keys return"), lines.text)
    }

    func testClipboardReadsAsLinesAndFiltersAndPages() {
        let host = PickLabHost()
        let text = (1...90).map { "line \($0)" + ($0 == 77 ? " ERROR here" : "") }.joined(separator: "\n")
        host.clipboard = .success(CLIPickClipboard(text: text))
        let first = host.run("pick clipboard")
        XCTAssertEqual(first.code, "OK")
        XCTAssertTrue(first.text.contains("90 line(s)"), first.text)
        XCTAssertTrue(first.text.contains("line 40") && !first.text.contains("line 41\n"), first.text)
        XCTAssertTrue(first.text.contains("dsctl pick clipboard --page 3"), "the end is one command away: \(first.text)")
        XCTAssertEqual(first.data["text"] as? String, text, "--json has the whole text")
        let found = host.run("pick clipboard error")
        XCTAssertTrue(found.text.contains("line 77 ERROR here") && !found.text.contains("line 76"), found.text)
        XCTAssertTrue(host.run("pick clipboard --page 3").text.contains("line 90"))
        XCTAssertNil(host.lastInput, "a read asks nothing")
        XCTAssertEqual(host.run("pick clipboard --why x").code, "USAGE")
    }

    func testClipboardSecretsFilesAndNothing() {
        let host = PickLabHost()
        host.clipboard = .success(CLIPickClipboard(text: nil, concealed: true))
        let secret = host.run("pick clipboard")
        XCTAssertEqual(secret.data["concealed"] as? Bool, true)
        XCTAssertNil(secret.data["text"])
        host.clipboard = .success(CLIPickClipboard(text: nil, files: ["/tmp/a.png"]))
        XCTAssertTrue(host.run("pick clipboard").text.contains("/tmp/a.png"))
        host.clipboard = .success(CLIPickClipboard(text: nil, kinds: ["image"]))
        XCTAssertTrue(host.run("pick clipboard").text.contains("image"))
        host.clipboard = .success(CLIPickClipboard(text: nil))
        XCTAssertTrue(host.run("pick clipboard").text.contains("dsctl pick keys cmd+c"))
        host.clipboard = .success(CLIPickClipboard(text: "abc", chars: 50_000))
        XCTAssertEqual(host.run("pick clipboard").data["truncated"] as? Bool, true)
    }

    func testClipboardSetIsAStepLikeAnyOther() {
        let host = PickLabHost()
        host.nextOutcome = .sent(tier: .confirm, input: .clipboard("a\nb"), sent: 1)
        let reply = host.run("pick clipboard set \"a\nb\" --why \"for the next paste\"")
        XCTAssertEqual(host.lastInput, CLIPickInputRequest(input: .clipboard("a\nb"), why: "for the next paste", agent: "Claude Code"))
        XCTAssertEqual(host.clipboardReads, 0)
        XCTAssertTrue(reply.text.contains("dsctl pick keys cmd+v"), reply.text)
        XCTAssertEqual(host.run("pick clipboard set").code, "USAGE")
        XCTAssertEqual(host.run("pick clipboard set " + String(repeating: "x", count: PickRegistry.maxClipboardChars + 1)).code, "TOO_LONG")
    }

    func testKeysStoppedPartWaySayHowManyWent() {
        let host = PickLabHost()
        host.nextOutcome = .sent(tier: .direct, input: .keys([[55, 0], [55, 8], [53]]), sent: 1, delta: .notReadBack("now in Finder"))
        let reply = host.run("pick keys cmd+a cmd+c escape")
        XCTAssertTrue(reply.text.contains("1 of 3"), reply.text)
        XCTAssertTrue(reply.text.contains("now in Finder"), reply.text)
        XCTAssertEqual(reply.data["sent"] as? Int, 1)
    }

    func testTheSameStepsAsScriptLines() throws {
        let steps = try CLIPick.parseScriptLines(["keys cmd+a cmd+c", "type \"hello there\"", "clipboard set \"x y\" --why paste", "find button Save"])
        XCTAssertEqual(steps.map(\.kind), [
            .input(.keys([[55, 0], [55, 8]])), .input(.type("hello there")), .input(.clipboard("x y")),
            .find(kind: "button", label: "Save", action: "press", text: nil),
        ])
        XCTAssertEqual(steps[2].why, "paste")
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["clipboard"]), "a script cannot read: it has no reply per line")
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["keys cmd+space"]))
    }

    func testTheCallsThatMayWaitOnTheControllerGetTheLongTimeout() {
        for words in [["pick", "keys", "cmd+a"], ["pick", "type", "x"], ["pick", "clipboard", "set", "x"]] {
            XCTAssertEqual(ToolWire.clientTimeout(for: words), ToolWire.pickClientTimeout)
        }
        XCTAssertTrue(PickRegistry.isSubcommand("keys") && PickRegistry.isSubcommand("type") && PickRegistry.isSubcommand("clipboard"))
    }
}
