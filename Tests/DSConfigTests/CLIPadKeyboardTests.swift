import XCTest
@testable import DSConfig

/// X2 (GH#4): `dsctl keyboard open|close|type <text>` — the Agent's way to the floating keyboard. Text replies only.
final class CLIPadKeyboardTests: XCTestCase {
    /// The App's side: a keyboard that records what it was asked.
    final class Host: CLIHost, CLIPadKeyboardService {
        let lab: CLILab
        var state = CLIPadKeyboardState(open: false, wasOpen: false, app: "TextEdit", input: "ABC", inputMethod: false, byField: true)
        var refuse: String?
        var typed: [String] = []
        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { lab.canWrite }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }

        func keyboardOpen(_ done: @escaping (CLIPadKeyboardState) -> Void) {
            var s = state; s.wasOpen = s.open
            if let refuse { s.refused = refuse } else { s.open = true }
            state.open = s.open; done(s)
        }
        func keyboardClose(_ done: @escaping (CLIPadKeyboardState) -> Void) {
            var s = state; s.wasOpen = s.open; s.open = false; state.open = false; done(s)
        }
        var canSwitch = true
        func keyboardLang(_ done: @escaping (CLIPadKeyboardSwitched) -> Void) {
            var s = state; s.wasOpen = s.open; s.open = true; state.open = true
            if canSwitch { state.inputMethod.toggle(); state.input = state.inputMethod ? "Pinyin - Simplified" : "ABC" }
            s.input = state.input; s.inputMethod = state.inputMethod
            done(CLIPadKeyboardSwitched(state: s, switched: canSwitch))
        }
        func keyboardType(_ text: String, _ done: @escaping (CLIPadKeyboardTyped) -> Void) {
            typed.append(text)
            var s = state; s.wasOpen = s.open
            if let refuse { s.refused = refuse; done(CLIPadKeyboardTyped(state: s, keys: 0, asText: 0)); return }
            s.open = true; state.open = true
            let emoji = text.filter { $0 == "😀" }.count, asText = text.filter { !$0.isASCII }.count - emoji
            done(CLIPadKeyboardTyped(state: s, keys: text.count - asText - emoji, asText: asText, emoji: emoji))
        }

        var pages: [Bool] = []
        func keyboardPage(emoji: Bool, _ done: @escaping (CLIPadKeyboardTurned) -> Void) {
            pages.append(emoji)
            var s = state; s.wasOpen = s.open
            if let refuse { s.refused = refuse; done(CLIPadKeyboardTurned(state: s, turned: false)); return }
            let turned = state.emojiPage != emoji
            s.open = true; state.open = true; state.emojiPage = emoji; s.emojiPage = emoji
            s.recent = emoji ? state.recent : []
            done(CLIPadKeyboardTurned(state: s, turned: turned))
        }

        var moves: [(String?, Double)] = []
        func keyboardMove(_ way: String?, points: Double, _ done: @escaping (CLIPadKeyboardMoved) -> Void) {
            moves.append((way, points))
            var s = state; s.wasOpen = s.open; s.open = true; state.open = true
            s.remembered = way != nil
            done(CLIPadKeyboardMoved(state: s, moved: points < 1000 || way == nil, edge: points >= 500, reset: way == nil))
        }

        var sizes: [Int?] = []
        func keyboardSize(_ percent: Int?, _ done: @escaping (CLIPadKeyboardSized) -> Void) {
            sizes.append(percent)
            var s = state; s.wasOpen = s.open; s.open = true; state.open = true
            let wanted = percent ?? 100, got = min(wanted, 180)
            let changed = got != state.scale
            state.scale = got; s.scale = got
            done(CLIPadKeyboardSized(state: s, changed: changed, limit: got != wanted, reset: percent == nil))
        }

        @discardableResult
        func dsctl(_ line: String) -> CLIReply {
            let engine = CLIEngine(host: self)
            engine.humanOnly = lab.humanOnly
            engine.now = { [unowned self] in lab.clock }
            var reply: CLIReply?
            engine.run(CLIRequest(words: try! CLIWords.split(line))) { reply = $0 }
            lab.clock += 2
            return reply!
        }
    }

    private func host() throws -> Host { Host(CLILab(try Configuration.validated(Data("{\"schemaVersion\":1}".utf8)))) }

    func testOnlyTheAppHasAKeyboard() throws {
        let lab = CLILab(try Configuration.validated(Data("{\"schemaVersion\":1}".utf8)))
        for line in ["keyboard open", "keyboard close", "keyboard lang", "keyboard type hi", "keyboard page emoji", "keyboard move left", "keyboard size 120"] {
            XCTAssertEqual(lab.dsctl(line).code, "NEEDS_APP", line)
        }
        XCTAssertEqual(lab.dsctl("keyboard").code, "OK", "the key-name list is still there")
        XCTAssertEqual(lab.dsctl("keyboard shift").code, "OK")
    }

    func testOpenSaysWhereAndWhatTheKeysAre() throws {
        let h = try host()
        let reply = h.dsctl("keyboard open")
        XCTAssertEqual(reply.code, "OK")
        XCTAssertTrue(reply.text.contains("Keyboard open by the text field; keys go to TextEdit"), reply.text)
        XCTAssertTrue(reply.text.contains("Input source: ABC"), reply.text)
        XCTAssertTrue(reply.text.contains("✕ type"), reply.text)
        XCTAssertTrue(reply.text.contains("dsctl keyboard type <text>"), reply.text)
        XCTAssertEqual(reply.data["open"] as? Bool, true)
        let again = h.dsctl("keyboard open")
        XCTAssertEqual(again.code, "UNCHANGED"); XCTAssertTrue(again.text.contains("already open"), again.text)
        XCTAssertEqual(h.lab.writes, 0, "it changes no setting")
    }

    func testCloseSaysWhetherItWasOpen() throws {
        let h = try host()
        XCTAssertEqual(h.dsctl("keyboard close").code, "UNCHANGED")
        h.dsctl("keyboard open")
        let reply = h.dsctl("keyboard close")
        XCTAssertEqual(reply.code, "OK"); XCTAssertEqual(reply.text, "Keyboard closed")
    }

    func testTypeCountsKeysAndText() throws {
        let h = try host()
        let reply = h.dsctl("keyboard type hello world")
        XCTAssertEqual(h.typed, ["hello world"])
        XCTAssertEqual(reply.code, "OK")
        XCTAssertTrue(reply.text.hasPrefix("Typed 11 characters into TextEdit"), reply.text)
        XCTAssertTrue(reply.text.contains("stays open"), reply.text)
        XCTAssertEqual(reply.data["keys"] as? Int, 11)
        let mixed = h.dsctl("keyboard type 你a")
        XCTAssertTrue(mixed.text.hasPrefix("Typed 1 character into TextEdit"), mixed.text)
        XCTAssertTrue(mixed.text.contains("1 of them have no key and went in as text"), mixed.text)
    }

    func testTypeWithPinyinSaysItIsComposing() throws {
        let h = try host()
        h.state.input = "Pinyin - Simplified"; h.state.inputMethod = true
        let reply = h.dsctl("keyboard type nihao")
        XCTAssertTrue(reply.text.contains("Input source: Pinyin - Simplified"), reply.text)
        XCTAssertTrue(reply.text.contains("Still composing"), reply.text)
        XCTAssertEqual(reply.data["inputMethod"] as? Bool, true)
    }

    func testLangPressesTheCap() throws {
        let h = try host()
        let reply = h.dsctl("keyboard lang")
        XCTAssertEqual(reply.code, "OK"); XCTAssertEqual(reply.text, "Input source now: Pinyin - Simplified")
        XCTAssertEqual(h.dsctl("keyboard lang").text, "Input source now: ABC")
        h.canSwitch = false
        let none = h.dsctl("keyboard lang")
        XCTAssertEqual(none.code, "NOT_NOW"); XCTAssertTrue(none.text.contains("Settings ›"), none.text)
    }

    func testRefusedOverDSControlsOwnWindow() throws {
        let h = try host()
        h.refuse = "ownWindow"
        for line in ["keyboard open", "keyboard type hi"] {
            let reply = h.dsctl(line)
            XCTAssertEqual(reply.code, "NOT_NOW", line)
            XCTAssertTrue(reply.text.contains("DS Control's own window is in front"), reply.text)
            XCTAssertTrue(reply.text.contains("Bring the app"), reply.text)
        }
    }

    func testTypeNeedsText() throws {
        let h = try host()
        XCTAssertEqual(h.dsctl("keyboard type").code, "USAGE")
        XCTAssertEqual(h.dsctl("keyboard type " + String(repeating: "a", count: 201)).code, "USAGE")
        XCTAssertTrue(h.typed.isEmpty)
        XCTAssertEqual(h.dsctl("keyboard open now").code, "USAGE")
    }

    func testPageTurnsToTheEmojiAndBack() throws {
        let h = try host()
        h.state.recent = ["🐶", "😀"]
        let emoji = h.dsctl("keyboard page emoji")
        XCTAssertEqual(emoji.code, "OK"); XCTAssertEqual(h.pages, [true])
        XCTAssertTrue(emoji.text.hasPrefix("The keyboard turned to its emoji page"), emoji.text)
        XCTAssertTrue(emoji.text.contains("Recently used: 🐶 😀"), emoji.text)
        XCTAssertTrue(emoji.text.contains("L1/R1 category"), emoji.text)
        XCTAssertTrue(emoji.text.contains("dsctl keyboard type 😀"), emoji.text)
        XCTAssertEqual(emoji.data["page"] as? String, "emoji")
        XCTAssertEqual(h.dsctl("keyboard page emoji").code, "UNCHANGED")
        let letters = h.dsctl("keyboard page letters")
        XCTAssertEqual(letters.code, "OK"); XCTAssertTrue(letters.text.hasPrefix("The keyboard turned back to its letters"), letters.text)
        XCTAssertEqual(letters.data["page"] as? String, "letters")
        XCTAssertEqual(h.dsctl("keyboard page").code, "USAGE"); XCTAssertEqual(h.dsctl("keyboard page symbols").code, "USAGE")
        XCTAssertEqual(h.pages, [true, true, false])
    }

    func testTypedEmojiAreCounted() throws {
        let h = try host()
        let reply = h.dsctl("keyboard type a😀b")
        XCTAssertTrue(reply.text.hasPrefix("Typed 3 characters into TextEdit"), reply.text)
        XCTAssertTrue(reply.text.contains("1 of them were emoji"), reply.text)
        XCTAssertEqual(reply.data["emoji"] as? Int, 1)
    }

    func testMoveGlidesItOrPutsItBack() throws {
        let h = try host()
        let right = h.dsctl("keyboard move right")
        XCTAssertEqual(right.code, "OK"); XCTAssertEqual(h.moves.last?.0, "right"); XCTAssertEqual(h.moves.last?.1, 120)
        XCTAssertTrue(right.text.hasPrefix("Moved the keyboard right 120 pt"), right.text)
        XCTAssertTrue(right.text.contains("dsctl keyboard move default"), right.text)
        XCTAssertEqual(right.data["remembered"] as? Bool, true)
        let far = h.dsctl("keyboard move up 600")
        XCTAssertTrue(far.text.contains("stopped at the screen's edge"), far.text)
        let stuck = h.dsctl("keyboard move left 2000")
        XCTAssertEqual(stuck.code, "UNCHANGED"); XCTAssertTrue(stuck.text.contains("at the screen's edge left"), stuck.text)
        let back = h.dsctl("keyboard move default")
        XCTAssertEqual(back.code, "OK"); XCTAssertTrue(back.text.hasPrefix("The keyboard is back where it opens, by the text field"), back.text)
        XCTAssertNil(h.moves.last?.0)
        for bad in ["keyboard move", "keyboard move sideways", "keyboard move left 0", "keyboard move left far", "keyboard move default 10"] {
            XCTAssertEqual(h.dsctl(bad).code, "USAGE", bad)
        }
        XCTAssertEqual(h.lab.writes, 0, "not a setting")
    }

    func testSizeDrawsItBiggerOrPutsItBack() throws {
        let h = try host()
        let big = h.dsctl("keyboard size 150")
        XCTAssertEqual(big.code, "OK"); XCTAssertEqual(h.sizes.last, 150)
        XCTAssertTrue(big.text.hasPrefix("The keyboard is now 150%"), big.text)
        XCTAssertTrue(big.text.contains("dsctl keyboard size default"), big.text)
        XCTAssertEqual(big.data["size"] as? Int, 150)
        XCTAssertEqual(h.dsctl("keyboard size 150%").code, "UNCHANGED")
        let huge = h.dsctl("keyboard size 200")
        XCTAssertTrue(huge.text.contains("as big as it goes on this screen"), huge.text)
        let back = h.dsctl("keyboard size default")
        XCTAssertEqual(back.code, "OK"); XCTAssertTrue(back.text.hasPrefix("The keyboard is back to this screen's size, 100%"), back.text)
        XCTAssertEqual(h.sizes.last, .some(nil))
        for bad in ["keyboard size", "keyboard size 79", "keyboard size 201", "keyboard size big", "keyboard size 120 130"] {
            XCTAssertEqual(h.dsctl(bad).code, "USAGE", bad)
        }
        XCTAssertEqual(h.lab.writes, 0, "not a setting")
    }

    func testListedInHelp() throws {
        let h = try host()
        let help = h.dsctl("help keyboard")
        for usage in ["dsctl keyboard open", "dsctl keyboard close", "dsctl keyboard type <text>", "dsctl keyboard page <emoji|letters>",
                      "dsctl keyboard move <up|down|left|right|default> [<points>]", "dsctl keyboard size <80-200|default>"] {
            XCTAssertTrue(help.text.contains(usage), help.text)
        }
    }
}
