import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// X2 (GH#4): the floating keyboard — the controller's keys to commands, characters to keys, the input owner, the
/// placement and 中/英, and what the service does with the commands (steps on the page, keys through the macros' key
/// path, cues, the Agent's typing). The caps and the focus walking are the page's (`ui/src/keyboard`, tested there).
final class PadKeyboardTests: XCTestCase {
    private typealias K = PadKeyboard
    private func opened(_ raw: DesktopInput.Snapshot = .init()) -> PadKeyboard {
        var k = PadKeyboard(); _ = k.open(raw); return k
    }

    // MARK: Characters to keys

    func testCharactersOnTheUSLayout() {
        XCTAssertEqual(K.stroke(for: "a"), .init(code: 0))
        XCTAssertEqual(K.stroke(for: "A"), .init(code: 0, shift: true))
        XCTAssertEqual(K.stroke(for: "1"), .init(code: 18)); XCTAssertEqual(K.stroke(for: "!"), .init(code: 18, shift: true))
        XCTAssertEqual(K.stroke(for: ";"), .init(code: 41)); XCTAssertEqual(K.stroke(for: ":"), .init(code: 41, shift: true))
        XCTAssertEqual(K.stroke(for: "+"), .init(code: 24, shift: true), "+ is shift and =, not the name `+`")
        XCTAssertEqual(K.stroke(for: "\\"), .init(code: 42)); XCTAssertEqual(K.stroke(for: "|"), .init(code: 42, shift: true))
        XCTAssertEqual(K.stroke(for: "\""), .init(code: 39, shift: true)); XCTAssertEqual(K.stroke(for: "~"), .init(code: 50, shift: true))
        XCTAssertEqual(K.stroke(for: " "), .space); XCTAssertEqual(K.stroke(for: "\n"), .enter)
        XCTAssertNil(K.stroke(for: "你")); XCTAssertNil(K.stroke(for: "é"))
        XCTAssertEqual(K.Stroke(code: 0, shift: true).keys, [56, 0], "shift goes down first, as in a macro's key plan")
    }

    // MARK: Walking

    func testOpensAndEveryDirectionIsAStepOnThePage() {
        var k = PadKeyboard()
        XCTAssertEqual(k.open(.init()), [.open]); XCTAssertEqual(k.open(.init()), [], "once")
        XCTAssertEqual(k.receive(.init(buttons: [.left]), at: 1).commands, [.move(.left)])
        XCTAssertEqual(k.receive(.init(buttons: [.down]), at: 1.1).commands, [.move(.down)])
    }

    func testDPadStepsAndRepeats() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.right]), at: 1).commands, [.move(.right)])
        XCTAssertEqual(k.receive(.init(buttons: [.right]), at: 1.2).commands, [], "no repeat before the delay")
        XCTAssertEqual(k.receive(.init(buttons: [.right]), at: 1.36).commands, [.move(.right)])
        XCTAssertEqual(k.receive(.init(buttons: [.right]), at: 1.40).commands, [], "then one every interval")
        XCTAssertEqual(k.receive(.init(buttons: [.right]), at: 1.45).commands, [.move(.right)])
        XCTAssertEqual(k.receive(.init(), at: 1.5).commands, [])
        XCTAssertEqual(k.receive(.init(buttons: [.up]), at: 1.6).commands, [.move(.up)])
    }

    func testLeftStickStepsAndMustComeBack() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(leftX: 0.9), at: 1).commands, [.move(.right)])
        XCTAssertEqual(k.receive(.init(leftX: 0.9), at: 1.1).commands, [])
        XCTAssertEqual(k.receive(.init(leftX: 0.1), at: 1.2).commands, [])
        XCTAssertEqual(k.receive(.init(leftY: 0.9), at: 1.3).commands, [.move(.up)], "stick up is a row up")
        XCTAssertEqual(k.receive(.init(leftX: 0.7, leftY: 0.65), at: 1.4).commands, [], "near a diagonal neither wins")
    }

    func testAStickHeldWhenItOpensWaitsForTheCentre() {
        var k = opened(.init(leftX: 0.9))
        XCTAssertEqual(k.receive(.init(leftX: 0.9), at: 1).commands, [])
        _ = k.receive(.init(), at: 1.1)
        XCTAssertEqual(k.receive(.init(leftX: -0.9), at: 1.2).commands, [.move(.left)])
    }

    // MARK: Keys

    func testFaceButtonsTriggersAndShoulders() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.cross]), at: 1).commands, [.press], "✕ presses the focused cap")
        XCTAssertEqual(k.receive(.init(), at: 1.05).commands, [])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1.1).commands, [.stroke(.backspace)], "KBD-MORE: △ deletes")
        XCTAssertEqual(k.receive(.init(buttons: [.square]), at: 1.2).commands, [.stroke(.space)], "□ is space")
        XCTAssertEqual(k.receive(.init(buttons: [.l1]), at: 1.3).commands, [.stroke(.left)])
        XCTAssertEqual(k.receive(.init(buttons: [.r1]), at: 1.4).commands, [.stroke(.right)])
        XCTAssertEqual(k.receive(.init(r2: 0.9), at: 1.5).commands, [.stroke(.enter)], "R2 returns")
        XCTAssertEqual(k.receive(.init(r2: 1), at: 1.6).commands, [], "once per pull")
        XCTAssertEqual(k.receive(.init(r2: 0.4), at: 1.7).commands, [])
        XCTAssertEqual(k.receive(.init(r2: 0.9), at: 1.8).commands, [], "not again until it comes back to rest")
        XCTAssertEqual(k.receive(.init(r2: 0.1), at: 1.9).commands, [])
        XCTAssertEqual(k.receive(.init(r2: 0.9), at: 2).commands, [.stroke(.enter)])
        XCTAssertEqual(k.receive(.init(buttons: [.circle]), at: 2.1).commands, [.close])
        XCTAssertFalse(k.isOpen)
    }

    func testL2HeldIsShift() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(l2: 0.8), at: 1).commands, [.shift(true)])
        XCTAssertEqual(k.receive(.init(buttons: [.cross], l2: 0.8), at: 1.1).commands, [.press])
        XCTAssertEqual(k.receive(.init(l2: 0.1), at: 1.2).commands, [.shift(false)])
        XCTAssertEqual(k.receive(.init(buttons: [.cross]), at: 1.3).commands, [.press])
    }

    func testBackspaceAndCaretRepeatWhileHeld() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1).commands, [.stroke(.backspace)])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1.36).commands, [.stroke(.backspace)])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1.45).commands, [.stroke(.backspace)])
        XCTAssertEqual(k.receive(.init(), at: 1.5).commands, [])
        XCTAssertEqual(k.receive(.init(buttons: [.l1]), at: 2).commands, [.stroke(.left)])
        XCTAssertEqual(k.receive(.init(buttons: [.l1]), at: 2.4).commands, [.stroke(.left)])
    }

    func testSwapConfirmSwapsCrossAndCircle() {
        var k = opened(); k.swapConfirm = true
        XCTAssertEqual(k.receive(.init(buttons: [.circle]), at: 1).commands, [.press])
        XCTAssertEqual(k.receive(.init(buttons: [.cross]), at: 1.1).commands, [.close])
    }

    func testThePressThatOpenedItIsNotAPress() {
        var k = PadKeyboard()
        _ = k.open(.init(buttons: [.cross], r2: 1))
        XCTAssertEqual(k.receive(.init(buttons: [.cross], r2: 1), at: 1).commands, [])
        XCTAssertEqual(k.receive(.init(buttons: [.cross]), at: 1.1).commands, [])
    }

    func testNothingBehindSeesTheControllerAndHeldKeysStayHidden() {
        var k = opened()
        let open = k.receive(.init(buttons: [.cross, .up], l2: 1, r2: 1, leftX: 1), at: 1).input
        XCTAssertEqual(open.buttons, []); XCTAssertEqual(open.l2, 0); XCTAssertEqual(open.r2, 0); XCTAssertEqual(open.leftX, 0)
        _ = k.receive(.init(buttons: [.circle, .up], l2: 1), at: 1.1)
        XCTAssertFalse(k.isOpen)
        let after = k.receive(.init(buttons: [.circle, .up], l2: 1, rightX: 0.2), at: 1.2).input
        XCTAssertEqual(after.buttons, [], "○ and ↑ stay hidden until let go"); XCTAssertEqual(after.l2, 0)
        XCTAssertEqual(after.rightX, 0.2, "what was not held passes")
        _ = k.receive(.init(), at: 1.3)
        XCTAssertEqual(k.receive(.init(buttons: [.up]), at: 1.4).input.buttons, [.up])
        XCTAssertTrue(k.atRest)
    }

    func testPSAndR3LeaveAndKeepTheirPress() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.home]), at: 1).commands, [.close])
        XCTAssertEqual(k.receive(.init(buttons: [.home]), at: 1.1).input.buttons, [.home])
        k = opened()
        var r3 = DesktopInput.Snapshot(); r3.actualR3 = true
        XCTAssertEqual(k.receive(r3, at: 1).commands, [.close])
    }

    // MARK: The input owner

    private func coordinator(_ body: String = #""base":{"triangle":"keyboard_toggle"}"#) -> (OptionsCoordinatorFixture, Box) {
        let f = OptionsCoordinatorFixture(), config = ConfigFixture.value(body), box = Box()
        f.coordinator.useConfiguration { config }
        f.coordinator.replaceSession(configuration: config, at: 0)
        f.coordinator.onKeyboard = { commands, keyboard in box.commands.append(commands); box.open = keyboard.isOpen }
        return (f, box)
    }
    final class Box { var commands: [[PadKeyboard.Command]] = []; var open = false }

    func testABoundButtonOpensItAndItOwnsTheController() {
        let (f, box) = coordinator()
        f.receive(.init(buttons: [.triangle]), at: 1); f.receive(.init(), at: 1.05)
        XCTAssertTrue(box.open); XCTAssertEqual(f.coordinator.owner, .keyboard)
        XCTAssertEqual(box.commands.first, [.open])
        f.events.removeAll()
        f.receive(.init(buttons: [.cross]), at: 1.2)
        XCTAssertEqual(box.commands.last, [.press])
        XCTAssertTrue(f.events.isEmpty, "the coordinator posts nothing itself: ✕ is not the base layer's click")
        f.receive(.init(), at: 1.3); f.receive(.init(buttons: [.circle]), at: 1.4)
        XCTAssertEqual(box.commands.last, [.close]); XCTAssertEqual(f.coordinator.owner, .desktop)
    }

    func testAWheelDropletOpensIt() {
        let (f, box) = coordinator(#""wheel":{"up":{"emoji":"⌨️","name":"键盘","action":"keyboard_toggle"}}"#)
        f.receive(.init(l2: 1, r2: 1), at: 1)
        f.receive(.init(l2: 1, r2: 1, leftY: 1), at: 1.1)
        f.receive(.init(l2: 0, r2: 0), at: 1.2)
        XCTAssertTrue(box.open, "the 键盘 droplet opens the keyboard")
        XCTAssertEqual(f.coordinator.owner, .keyboard)
    }

    /// FACTORY: both sticks held (the combo hold time) open it, with no middle click from L3; both again close it and
    /// the same press does not open it again; R3 alone still closes it.
    func testBothSticksAreItsFactoryShortcut() {
        let (f, box) = coordinator(#""triggers":{}"#)
        // L3's middle click goes to the desktop's poster: kept here, not posted (`LiveEvents` refuses under test).
        let oldPost = Desk.post; Desk.post = { _ in }
        defer { Desk.control.releaseMouseButtons(); Desk.post = oldPost }
        var outputs: [DesktopInput.Output] = []
        f.coordinator.observe = { _, out, _ in outputs += out }
        func sticks(_ l3: Bool, _ r3: Bool, at t: Double) {
            var s = DesktopInput.Snapshot(buttons: l3 ? [.l3] : []); s.actualR3 = r3; f.receive(s, at: t)
        }
        sticks(true, true, at: 1); sticks(true, true, at: 1.2)
        XCTAssertFalse(box.open, "not before the hold time")
        sticks(true, true, at: 1.45)
        XCTAssertTrue(box.open); XCTAssertEqual(f.coordinator.owner, .keyboard)
        sticks(true, true, at: 1.6); sticks(false, false, at: 1.7); sticks(false, false, at: 1.8)
        XCTAssertTrue(box.open, "letting go keeps it open")
        XCTAssertFalse(outputs.contains { if case .mouse = $0 { return true }; return false }, "no middle click: \(outputs)")
        sticks(true, true, at: 2); sticks(true, true, at: 2.2)
        XCTAssertTrue(box.open, "R3 with L3 held is the shortcut, not R3's close")
        sticks(true, true, at: 2.45)
        XCTAssertFalse(box.open, "both again close it")
        sticks(true, true, at: 3); sticks(false, false, at: 3.1)
        XCTAssertFalse(box.open, "the press that closed it does not open it again")
        XCTAssertTrue(f.coordinator.openKeyboard(at: 4))
        sticks(false, true, at: 4.1)
        XCTAssertFalse(box.open, "R3 alone still closes it")
        sticks(false, false, at: 5); outputs = []
        sticks(true, false, at: 5.1); sticks(false, false, at: 5.2); sticks(false, false, at: 5.6)
        XCTAssertTrue(outputs.contains { if case .mouse = $0 { return true }; return false }, "L3 alone is still a middle click")
    }

    func testOtherOwnersEndIt() {
        let (f, box) = coordinator()
        XCTAssertTrue(f.coordinator.openKeyboard(at: 1))
        XCTAssertTrue(f.coordinator.prepareVoice(at: 2))
        XCTAssertFalse(box.open); XCTAssertEqual(box.commands.last, [.close]); XCTAssertEqual(f.coordinator.owners, [.voice])
        XCTAssertFalse(f.coordinator.openKeyboard(at: 3), "not while voice holds the controller")
        f.coordinator.voiceReleased()
        XCTAssertTrue(f.coordinator.openKeyboard(at: 4))
        f.coordinator.toggleKeyboard(at: 5)
        XCTAssertFalse(box.open, "the toggle closes it again")
    }

    func testTheActionHasItsName() {
        XCTAssertEqual(Configuration.Action(rawValue: "keyboard_toggle"), .keyboard_toggle)
        XCTAssertEqual(CLISpell.action("keyboard-toggle"), .keyboard_toggle)
        XCTAssertTrue(Configuration.ownCue(.keyboard_toggle), "its own open / close cues, no default tap on top")
        let catalog = Configuration.catalog["actions"] as? [[String: Any]]
        XCTAssertNotNil(catalog?.first { $0["id"] as? String == "keyboard_toggle" })
        XCTAssertEqual(Configuration.shippedGlobal.bindings.filter { $0.effect == "keyboard_toggle" }.map(\.path), ["triggers.hold:l3+r3"],
                       "only its factory shortcut, both sticks held")
    }

    // MARK: Placement and 中/英

    func testPlacedUnderTheFieldOverItOrAtTheBottom() {
        let screen = (frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let size = CGSize(width: 500, height: 300)
        let under = PadKeyboardFrame.place(size, anchor: CGRect(x: 600, y: 200, width: 2, height: 18), screens: [screen], primaryHeight: 900)
        XCTAssertTrue(under.byField); XCTAssertEqual(under.origin.y, 900 - 218 - PadKeyboardFrame.candidateRoom - 300, "room for the candidate bar"); XCTAssertEqual(under.origin.x, 351)
        let over = PadKeyboardFrame.place(size, anchor: CGRect(x: 1400, y: 800, width: 2, height: 18), screens: [screen], primaryHeight: 900)
        XCTAssertTrue(over.byField); XCTAssertEqual(over.origin.y, 900 - 800 + PadKeyboardFrame.candidateRoom); XCTAssertEqual(over.origin.x, 1440 - 500 - 8, "kept on screen")
        let none = PadKeyboardFrame.place(size, anchor: nil, screens: [screen], primaryHeight: 900)
        XCTAssertFalse(none.byField); XCTAssertEqual(none.origin, CGPoint(x: 470, y: 24))
        let tall = PadKeyboardFrame.place(CGSize(width: 500, height: 600), anchor: CGRect(x: 600, y: 400, width: 2, height: 18),
                                          screens: [screen], primaryHeight: 900)
        XCTAssertFalse(tall.byField, "no room either way: the bottom centre")
    }



    // MARK: The service

    /// The page: a few caps in rows, walked by rows (the real page walks by geometry, `nearest`).
    final class Page: PadKeyboardPage {
        let rows: [[UInt16]] = [[18, 19, 20], [12, 13, 14], [0, 5, 4], [56, 63, 55, 0x100]]
        /// KBD-SHIFT: the emoji page's categories (the real ones are `ui/src/keyboard/emoji.json`); a cap is 0x300 + its place.
        let sections = [["😀", "😃", "😄"], ["🐶", "🐱"]]
        var section = 0, emojiAt = 0
        var emoji: Bool { looks.last?.emoji == true }
        private func emojiStep() -> PadKeyboardStep {
            PadKeyboardStep(code: UInt16(0x300 + emojiAt), pan: Double(emojiAt) / 2 - 0.5, text: sections[section][emojiAt])
        }
        func section(_ step: Int, _ done: @escaping (PadKeyboardStep?) -> Void) {
            section = (section + step + sections.count) % sections.count; emojiAt = min(emojiAt, sections[section].count - 1)
            done(emojiStep())
        }
        func find(_ text: String, _ done: @escaping (PadKeyboardStep?) -> Void) {
            guard emoji, let s = sections.firstIndex(where: { $0.contains(text) }) else { done(nil); return }
            section = s; emojiAt = sections[s].firstIndex(of: text)!; done(emojiStep())
        }
        var at = (row: 2, column: 1), looks: [PadKeyboardLook] = [], pressed: [UInt16] = [], shownAt: CGPoint?, hidden = 0
        var loaded = true
        var scale = 1.0
        var size: CGSize { CGSize(width: 780 * scale, height: 316 * scale) }
        var resizes: [(Double, CGPoint)] = []
        func resize(to scale: Double, origin: CGPoint) { self.scale = scale; self.origin = origin; resizes.append((scale, origin)) }
        /// KBD-GLIDE: whole keys at a time are enough here (the page's own holding on is tested with it).
        var slides: [PadKeyboardGlide.Slide] = []
        func slide(_ slide: PadKeyboardGlide.Slide, _ done: @escaping (PadKeyboardStep?) -> Void) {
            slides.append(slide)
            let row = min(max(at.row + Int(slide.y.rounded()), 0), rows.count - 1)
            at = (row, min(max(at.column + Int(slide.x.rounded()), 0), rows[row].count - 1)); done(step())
        }
        var origin = CGPoint.zero, moves: [(CGPoint, Bool)] = []
        func move(to origin: CGPoint, animated: Bool) { self.origin = origin; moves.append((origin, animated)) }
        func show(at origin: CGPoint) { shownAt = origin; self.origin = origin }
        func hide() { hidden += 1 }
        func update(_ state: PadKeyboardLook) { looks.append(state) }
        private func step(wall: Bool = false) -> PadKeyboardStep {
            PadKeyboardStep(code: rows[at.row][at.column], pan: Double(at.column) / 2 - 0.5, wall: wall)
        }
        func home(_ done: @escaping (PadKeyboardStep?) -> Void) {
            guard loaded else { done(nil); return }
            if emoji { emojiAt = 0; done(emojiStep()); return }
            at = (2, 1); done(step())
        }
        func move(_ direction: PadKeyboard.Direction, _ done: @escaping (PadKeyboardStep?) -> Void) {
            if emoji {
                let next = emojiAt + (direction == .right ? 1 : direction == .left ? -1 : 0)
                guard sections[section].indices.contains(next), direction == .left || direction == .right else { done(PadKeyboardStep(code: UInt16(0x300 + emojiAt), pan: 0, wall: true)); return }
                emojiAt = next; done(emojiStep()); return
            }
            var next = at
            switch direction {
            case .up: next.row -= 1
            case .down: next.row += 1
            case .left: next.column -= 1
            case .right: next.column += 1
            }
            guard rows.indices.contains(next.row), rows[next.row].indices.contains(next.column) else { done(step(wall: true)); return }
            at = next; done(step())
        }
        func focus(_ code: UInt16, _ done: @escaping (PadKeyboardStep?) -> Void) {
            for (r, row) in rows.enumerated() { if let c = row.firstIndex(of: code) { at = (r, c) } }
            done(step())
        }
        func press(_ code: UInt16) { pressed.append(code) }
    }

    private func service(_ f: OptionsCoordinatorFixture, page: Page? = Page()) -> (PadKeyboardService, Recorder) {
        let s = PadKeyboardService(), r = Recorder()
        s.coordinator = { f.coordinator }
        s.send = { r.keys.append($0); return true }
        s.postText = { r.texts.append($0); return true }
        s.emit = { r.events.append($0) ; r.pans.append($1) }
        s.switchInput = { r.switched += 1; return r.canSwitch }
        s.inputSource = { ("ABC", false) }
        s.page = page
        s.place = { _ in (CGPoint(x: 10, y: 20), true) }
        let suite = "PadKeyboardTests.\(UUID().uuidString)"
        s.recents = PadEmojiRecents(defaults: UserDefaults(suiteName: suite)!)
        s.places = PadKeyboardPlaces(defaults: UserDefaults(suiteName: suite + ".places")!)
        s.screenOf = { _ in ("main@1440x900", CGRect(x: 0, y: 0, width: 1440, height: 900)) }
        f.coordinator.onKeyboard = { s.handle($0, $1) }
        return (s, r)
    }
    final class Recorder {
        var keys: [[UInt16]] = [], texts: [String] = [], events: [String] = [], pans: [Double] = []
        var switched = 0, canSwitch = true
    }
    /// Waits past the input source's settle time (the 中/英 cue comes after it).
    private func settle() {
        let later = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + PadKeyboardService.settle + 0.05) { later.fulfill() }
        wait(for: [later], timeout: 2)
    }
    private func tap(_ f: OptionsCoordinatorFixture, _ button: DesktopInput.Button, at t: Double) {
        f.receive(.init(buttons: [button]), at: t); f.receive(.init(), at: t + 0.05)
    }

    func testEveryStepMovesEveryKeyClicks() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        XCTAssertEqual(page.shownAt, CGPoint(x: 10, y: 20)); XCTAssertEqual(page.looks.last?.open, true)
        XCTAssertEqual(s.focused, 5, "the page's home cap"); XCTAssertEqual(r.events, ["keyboard-open"])
        tap(f, .right, at: 1.1)
        tap(f, .cross, at: 1.2)
        tap(f, .triangle, at: 1.3)
        tap(f, .up, at: 1.4); tap(f, .up, at: 1.5); tap(f, .up, at: 1.6)
        XCTAssertEqual(r.keys, [[4], [51]], "h, then backspace, through the key path")
        XCTAssertEqual(page.pressed, [4, 51], "the caps dip")
        XCTAssertEqual(r.events, ["keyboard-open", "keyboard-move", "keyboard-click", "keyboard-click",
                                  "keyboard-move", "keyboard-move", "keyboard-wall"])
        XCTAssertEqual(r.pans[1], 0.5, "h is right of the middle: the move leans right")
        f.receive(.init(buttons: [.circle]), at: 2)
        XCTAssertEqual(r.events.last, "keyboard-close"); XCTAssertEqual(page.hidden, 1); XCTAssertEqual(page.looks.last?.open, false)
    }

    func testModifierCapsLatchForTheNextKeyAndL2IsShift() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        tap(f, .down, at: 1.1); tap(f, .right, at: 1.2)   // ⌘
        tap(f, .cross, at: 1.4)
        XCTAssertEqual(s.latched, [55]); XCTAssertEqual(page.looks.last?.latched, [55], "the cap shows it is down")
        XCTAssertTrue(r.keys.isEmpty, "a modifier alone sends nothing")
        tap(f, .up, at: 1.5)   // h
        f.receive(.init(l2: 0.8), at: 1.6)
        XCTAssertEqual(page.looks.last?.shift, true)
        f.receive(.init(buttons: [.cross], l2: 0.8), at: 1.7); f.receive(.init(l2: 0.8), at: 1.75)
        XCTAssertEqual(r.keys, [[55, 56, 4]], "⌘⇧H as one chord, as a macro sends it")
        XCTAssertEqual(s.latched, [], "the latch comes off after one key")
        f.receive(.init(), at: 1.8)
        tap(f, .cross, at: 1.9)
        XCTAssertEqual(r.keys.last, [4])
    }

    // MARK: KBD-SHIFT

    func testL2ShiftIsFeltAndShown() {
        let (f, _) = coordinator()
        let page = Page()
        let (_, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        f.receive(.init(l2: 0.8), at: 1.1)
        XCTAssertEqual(page.looks.last?.shift, true); XCTAssertEqual(r.events.last, "keyboard-shift", "shift on is felt")
        f.receive(.init(), at: 1.2)
        XCTAssertEqual(page.looks.last?.shift, false); XCTAssertEqual(r.events.last, "keyboard-shift", "and shift off")
        XCTAssertEqual(r.events.filter { $0 == "keyboard-shift" }.count, 2)
    }

    func testTheShiftCapLatchesForOneKeyThenLetsGo() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        tap(f, .down, at: 1.1); tap(f, .left, at: 1.2)   // ⇧
        tap(f, .cross, at: 1.3)
        XCTAssertEqual(s.latched, [56]); XCTAssertEqual(page.looks.last?.latched, [56], "the cap lights: the page shows the shifted caps")
        XCTAssertEqual(r.events.last, "keyboard-shift"); XCTAssertTrue(r.keys.isEmpty)
        tap(f, .up, at: 1.4)   // a
        tap(f, .cross, at: 1.5)
        XCTAssertEqual(r.keys, [[56, 0]], "A: shift goes down with the next key")
        XCTAssertEqual(s.latched, []); XCTAssertEqual(page.looks.last?.latched, [], "and comes off after it")
        tap(f, .cross, at: 1.6)
        XCTAssertEqual(r.keys.last, [0], "the key after is plain again")
    }

    func testTheShiftCueIsOneShortKnock() {
        let grains = PadKeyboardCue.shift.grains(strength: 1, pan: 0)
        XCTAssertEqual(grains.count, 1)
        XCTAssertLessThanOrEqual(grains.map { ($0.delay ?? 0) + $0.duration }.max() ?? 1, 0.03, "inside one Bluetooth report, like `move`")
        XCTAssertTrue(Names.padKeyboard.events.contains { $0.name == "keyboard-shift" })
    }

    func testTheAgentsShiftedCharacterShowsShift() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        let done = expectation(description: "typed")
        s.type("a@") { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(r.keys, [[0], [56, 19]])
        XCTAssertTrue(page.looks.contains { $0.shift }, "the caps showed @ while it was pressed")
        XCTAssertEqual(page.looks.last?.shift, false, "and went back after")
        XCTAssertEqual(r.events.filter { $0 == "keyboard-shift" }.count, 2)
    }

    // MARK: KBD-SHIFT · the emoji page

    /// KBD-SHIFT 补: the button that turns the page is the one the hint draws. The report's Create bit is desktop input's
    /// `.create`, the machine listens to it, its binding slot is `create` (the icon id in keys.json), and the page draws
    /// that id (`pageKey`). Before, desktop input called Create `.options` and the hint drew Options.
    func testThePageButtonIsTheIconTheHintDraws() throws {
        XCTAssertEqual(PadFrame.buttonMap.first { $0.0 == .create }?.1, .create, "Create's bit is .create")
        XCTAssertEqual(PadFrame.buttonMap.first { $0.0 == .options }?.1, .options, "Options' bit is .options")
        XCTAssertEqual(Set(PadFrame.buttonMap.map(\.1)).count, PadFrame.buttonMap.count, "one name a button")
        XCTAssertEqual(K.pageButton, .create)
        XCTAssertEqual(PadButton.slot(K.pageButton), "create")
        let root = Repository.root
        let page = try String(contentsOf: root.appendingPathComponent("ui/src/keyboard/overlay.tsx"), encoding: .utf8)
        XCTAssertTrue(page.contains("export const pageKey: PadKeyId = '\(PadButton.slot(K.pageButton))'"), "the hint draws the button that works")
        let keys = try String(contentsOf: root.appendingPathComponent("ui/src/components/input-icons/keys.json"), encoding: .utf8)
        XCTAssertTrue(keys.contains("\"create\": { \"symbol\": \"Create\", \"icon\": \"playstation5_button_create_outline\""), "and that id is Create's picture")
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.options]), at: 1).commands, [.lang], "Options does not turn it: KBD-MORE, it is 中/英")
        // KBD-MORE: the same chain for 中/英 — Options, drawn as Options.
        XCTAssertEqual(PadKeyboard.langButton, .options)
        XCTAssertEqual(PadButton.slot(PadKeyboard.langButton), "options")
        XCTAssertTrue(page.contains("export const langKey: PadKeyId = 'options'"), "the hint draws Options for 中/英")
        XCTAssertTrue(keys.contains("\"options\": { \"symbol\": \"Options\", \"icon\": \"playstation5_button_options_outline\""))
        XCTAssertEqual(k.receive(.init(buttons: [.create]), at: 1.1).commands, [.page(emoji: true)])
    }

    // MARK: KBD-SHIFT 补 · the right stick moves the panel

    func testTheRightStickDragsAndR3StillCloses() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(rightX: 0.1), at: 1).commands, [], "inside the dead zone")
        XCTAssertEqual(k.receive(.init(rightX: 0.8), at: 1.1).commands, [.drag(x: 0.8, y: 0, dt: 0)], "the first frame of a push")
        XCTAssertEqual(k.receive(.init(rightX: 0.8, rightY: 0.5), at: 1.11).commands, [.drag(x: 0.8, y: 0.5, dt: 1.11 - 1.1)], "the time since the last frame")
        XCTAssertEqual(k.receive(.init(rightX: 0.8), at: 2).commands, [.drag(x: 0.8, y: 0, dt: K.dragStep)], "a long gap counts as one step")
        XCTAssertEqual(k.receive(.init(), at: 2.01).commands, [.dragEnd])
        XCTAssertEqual(k.receive(.init(), at: 2.02).commands, [])
        XCTAssertEqual(k.receive(.init(actualR3: true), at: 2.1).commands, [.close], "R3 pressed still closes")
        var held = opened(.init(rightX: 0.9))
        XCTAssertEqual(held.receive(.init(rightX: 0.9), at: 1).commands, [], "held when it opened: waits for the centre")
        _ = held.receive(.init(), at: 1.1)
        XCTAssertEqual(held.receive(.init(rightY: -0.9), at: 1.2).commands, [.drag(x: 0, y: -0.9, dt: 0)])
    }

    func testThePanelIsKeptOnItsScreen() {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 850), size = CGSize(width: 780, height: 372)
        XCTAssertEqual(PadKeyboardFrame.clamp(CGPoint(x: 100, y: 100), size: size, in: visible).edge, false)
        let left = PadKeyboardFrame.clamp(CGPoint(x: -50, y: 100), size: size, in: visible)
        XCTAssertEqual(left.origin, CGPoint(x: 8, y: 100)); XCTAssertTrue(left.edge)
        XCTAssertEqual(PadKeyboardFrame.clamp(CGPoint(x: 900, y: 900), size: size, in: visible).origin, CGPoint(x: 1440 - 780 - 8, y: 875 - 372 - 8))
        XCTAssertTrue(PadKeyboardFrame.fits(CGPoint(x: 10, y: 30), size: size, in: visible))
        XCTAssertFalse(PadKeyboardFrame.fits(CGPoint(x: 1000, y: 30), size: size, in: visible), "a place from a bigger screen")
    }

    func testDraggingIsSmoothProportionalFeltAndRemembered() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        XCTAssertEqual(page.origin, CGPoint(x: 10, y: 20))
        f.receive(.init(rightX: 0.6), at: 1.1)
        XCTAssertEqual(r.events.last, "keyboard-move", "a light tick as the move starts"); XCTAssertEqual(page.origin.x, 10, "no jump")
        f.receive(.init(rightX: 0.6), at: 1.12)
        let slow = page.origin.x - 10
        f.receive(.init(rightX: 1), at: 1.14)
        let fast = page.origin.x - 10 - slow
        XCTAssertGreaterThan(slow, 0); XCTAssertGreaterThan(fast, slow * 2, "pushed further, faster")
        XCTAssertLessThan(fast, 40, "a frame is a small step: it glides, it does not jump")
        XCTAssertTrue(page.moves.allSatisfy { !$0.1 }, "the stick moves it at once, frame by frame")
        XCTAssertEqual(r.events.filter { $0 == "keyboard-move" }.count, 1)
        // Against the left edge: one edge cue, however long it is held there.
        for i in 0..<30 { f.receive(.init(rightX: -1), at: 1.2 + Double(i) * 0.02) }
        XCTAssertEqual(page.origin.x, 8); XCTAssertEqual(r.events.filter { $0 == "keyboard-edge" }.count, 1)
        f.receive(.init(), at: 2)
        XCTAssertEqual(s.places.origin(for: "main@1440x900"), page.origin, "kept for this screen")
        f.receive(.init(buttons: [.circle]), at: 2.1)
        _ = f.coordinator.openKeyboard(at: 3)
        XCTAssertEqual(page.shownAt, CGPoint(x: 8, y: 20), "it opens where it was put"); XCTAssertTrue(s.remembered)
        XCTAssertEqual(s.state(wasOpen: true).remembered, true)
        f.receive(.init(buttons: [.circle]), at: 3.1)
        s.screenOf = { _ in ("main@1440x900", CGRect(x: 0, y: 0, width: 600, height: 400)) }   // a smaller resolution, same key
        _ = f.coordinator.openKeyboard(at: 4)
        XCTAssertEqual(page.shownAt, CGPoint(x: 10, y: 20), "it no longer fits: the default place"); XCTAssertFalse(s.remembered)
    }

    func testThePlaceIsKeptWhenItClosesMidDrag() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, _) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        f.receive(.init(rightY: 1), at: 1.1); f.receive(.init(rightY: 1), at: 1.15)
        f.receive(.init(buttons: [.circle], rightY: 1), at: 1.2)
        XCTAssertEqual(s.places.origin(for: "main@1440x900"), page.origin)
        XCTAssertGreaterThan(page.origin.y, 20)
    }

    func testTheAgentMovesItAndPutsItBack() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        var result: CLIPadKeyboardMoved?
        var done = expectation(description: "move")
        s.move(.right, points: 100) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result?.moved, true); XCTAssertEqual(result?.edge, false)
        XCTAssertEqual(page.origin, CGPoint(x: 110, y: 20)); XCTAssertEqual(page.moves.last?.1, true, "it glides")
        XCTAssertTrue(r.events.contains("keyboard-move")); XCTAssertEqual(result?.state.remembered, true)
        XCTAssertEqual(s.places.origin(for: "main@1440x900"), CGPoint(x: 110, y: 20))
        done = expectation(description: "edge")
        s.move(.left, points: 3000) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(page.origin.x, 8); XCTAssertEqual(result?.edge, true); XCTAssertEqual(r.events.last, "keyboard-edge")
        done = expectation(description: "reset")
        s.move(nil, points: 0) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result?.reset, true); XCTAssertEqual(page.origin, CGPoint(x: 10, y: 20))
        XCTAssertNil(s.places.origin(for: "main@1440x900"), "the place forgotten"); XCTAssertEqual(result?.state.remembered, false)
    }

    func testCreateTurnsToTheEmojiPageWhereTheShouldersTurnCategoriesAndCircleGoesBack() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.create]), at: 1).commands, [.page(emoji: true)])
        XCTAssertTrue(k.emoji)
        XCTAssertEqual(k.receive(.init(buttons: [.l1]), at: 1.1).commands, [.section(-1)], "L1 turns the category, not the caret")
        XCTAssertEqual(k.receive(.init(buttons: [.l1]), at: 1.6).commands, [], "once a press, no repeat")
        XCTAssertEqual(k.receive(.init(buttons: [.r1]), at: 1.7).commands, [.section(1)])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1.8).commands, [.stroke(.backspace)], "△ is still backspace")
        XCTAssertEqual(k.receive(.init(buttons: [.cross]), at: 1.9).commands, [.press], "✕ types and stays")
        XCTAssertEqual(k.receive(.init(buttons: [.circle]), at: 2).commands, [.page(emoji: false)], "○ goes back to the letters")
        XCTAssertTrue(k.isOpen)
        XCTAssertEqual(k.receive(.init(buttons: [.l1]), at: 2.1).commands, [.stroke(.left)], "the caret again")
        XCTAssertEqual(k.receive(.init(buttons: [.create]), at: 2.2).commands, [.page(emoji: true)])
        XCTAssertEqual(k.receive(.init(buttons: [.create]), at: 2.3).commands, [], "held: nothing")
        XCTAssertEqual(k.receive(.init(), at: 2.35).commands, [])
        XCTAssertEqual(k.receive(.init(buttons: [.create]), at: 2.4).commands, [.page(emoji: false)], "Options again: the letters")
        XCTAssertEqual(k.receive(.init(buttons: [.circle]), at: 2.5).commands, [.close], "on the letters ○ closes")
        var closed = PadKeyboard()
        XCTAssertEqual(closed.turn(emoji: true), [], "not while closed")
    }

    func testTheEmojiPageTypesAsTextFeelsAndRemembers() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        tap(f, .create, at: 1.1)
        XCTAssertEqual(page.looks.last?.emoji, true); XCTAssertEqual(r.events.last, "keyboard-page")
        XCTAssertEqual(s.focusedText, "😀", "the focus on the category's first emoji")
        tap(f, .right, at: 1.2); tap(f, .cross, at: 1.3); tap(f, .cross, at: 1.4)
        XCTAssertEqual(r.texts, ["😃", "😃"], "as text, and it stays on the page"); XCTAssertTrue(r.keys.isEmpty)
        XCTAssertEqual(page.pressed.suffix(2), [0x301, 0x301], "the cap dips")
        XCTAssertEqual(r.events.suffix(2), ["keyboard-click", "keyboard-click"])
        tap(f, .r1, at: 1.5)
        XCTAssertEqual(r.events.last, "keyboard-section"); XCTAssertEqual(s.focusedText, "🐱", "the next category, the same place")
        tap(f, .cross, at: 1.6)
        XCTAssertEqual(r.texts.last, "🐱")
        XCTAssertEqual(s.recents.top(), ["😃", "🐱"], "most used first")
        XCTAssertEqual(page.looks.last?.recent, [], "the recent row stays as it was while the page is up")
        tap(f, .circle, at: 1.7)
        XCTAssertTrue(f.coordinator.padKeyboard.isOpen); XCTAssertEqual(page.looks.last?.emoji, false); XCTAssertEqual(r.events.last, "keyboard-page")
        tap(f, .create, at: 1.8)
        XCTAssertEqual(page.looks.last?.recent, ["😃", "🐱"], "ranked again when the page comes up")
        tap(f, .triangle, at: 1.9)
        XCTAssertEqual(r.keys.last, [51], "△ is backspace here too")
    }

    func testTheEmojiCapBesideLangTurnsThePage() {
        let (f, _) = coordinator()
        let page = Page()
        let (_, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        tap(f, .down, at: 1.1); tap(f, .right, at: 1.2); tap(f, .right, at: 1.3)   // 😊
        tap(f, .cross, at: 1.4)
        XCTAssertEqual(page.looks.last?.emoji, true); XCTAssertTrue(f.coordinator.padKeyboard.emoji)
        XCTAssertEqual(r.events.last, "keyboard-page"); XCTAssertTrue(r.keys.isEmpty, "the cap sends no key")
        tap(f, .l1, at: 1.5)
        XCTAssertEqual(r.events.last, "keyboard-section", "the machine knows the page turned")
    }

    func testTheAgentTypesAnEmojiOnTheEmojiPage() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        let done = expectation(description: "typed")
        var result: CLIPadKeyboardTyped?
        s.type("a🐱b✈") { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(r.keys, [[0], [11]]); XCTAssertEqual(r.texts, ["🐱", "✈"], "✈ without the emoji selector is no emoji here: plain text")
        XCTAssertEqual(result?.keys, 2); XCTAssertEqual(result?.emoji, 1); XCTAssertEqual(result?.asText, 1)
        XCTAssertEqual(r.events.filter { $0 == "keyboard-page" }.count, 2, "to the emoji page and back to the letters")
        XCTAssertTrue(page.pressed.contains(0x301), "🐱's cap dipped")
        XCTAssertEqual(s.recents.top(), ["🐱"])
        let turned = expectation(description: "page")
        var paged: CLIPadKeyboardTurned?
        s.page(emoji: true) { paged = $0; turned.fulfill() }
        wait(for: [turned], timeout: 5)
        XCTAssertEqual(paged?.turned, true); XCTAssertEqual(paged?.state.emojiPage, true); XCTAssertEqual(paged?.state.recent, ["🐱"])
    }

    func testRecentEmojiAreKeptOnThisMacMostUsedFirst() {
        let defaults = UserDefaults(suiteName: "PadEmojiRecents.\(UUID().uuidString)")!
        let recents = PadEmojiRecents(defaults: defaults)
        recents.record("😀", at: 1); recents.record("🐶", at: 2); recents.record("🐶", at: 3); recents.record("🍕", at: 4)
        XCTAssertEqual(recents.top(), ["🐶", "🍕", "😀"], "by count, then the later")
        XCTAssertEqual(PadEmojiRecents(defaults: defaults).top(2), ["🐶", "🍕"], "kept across runs")
        for i in 0..<50 { recents.record("x\(i)", at: Double(10 + i)) }
        XCTAssertEqual(recents.entries.count, PadEmojiRecents.kept, "only the ones used last are kept")
        XCTAssertNil(defaults.string(forKey: "config.json"))
    }

    func testThePageAndSectionCuesBorrowTheWebLayers() {
        let events = Dictionary(uniqueKeysWithValues: Names.padKeyboard.events.map { ($0.name, $0.cue) })
        XCTAssertEqual(events["keyboard-page"], "web-page"); XCTAssertEqual(events["keyboard-section"], "web-section")
    }

    func testTheLangCapSwitchesTheInputSource() {
        let (f, _) = coordinator()
        let (_, r) = service(f)
        _ = f.coordinator.openKeyboard(at: 1)
        tap(f, .down, at: 1.1)   // fn: 中/英
        tap(f, .cross, at: 1.2)
        XCTAssertEqual(r.switched, 1); XCTAssertTrue(r.keys.isEmpty, "fn itself is not sent")
        settle()
        XCTAssertEqual(r.events.last, "keyboard-lang-en", "KBD-MORE: once switched, the coils say which way")
        r.canSwitch = false
        tap(f, .cross, at: 1.3)
        XCTAssertEqual(r.switched, 2); XCTAssertEqual(r.events.last, "keyboard-deny")
    }

    func testTheShouldersSquareAndR2AreKeys() {
        let (f, _) = coordinator()
        let (_, r) = service(f)
        _ = f.coordinator.openKeyboard(at: 1)
        tap(f, .square, at: 1.1); tap(f, .l1, at: 1.2); tap(f, .r1, at: 1.3)
        f.receive(.init(r2: 0.9), at: 1.4); f.receive(.init(), at: 1.5)
        XCTAssertEqual(r.keys, [[49], [123], [124], [36]])
        XCTAssertEqual(r.pans.suffix(4).map { $0 }, [0, -0.8, 0.8, 0], "the caret leans the way it goes")
    }

    func testThePageNotLoadedYetIsAskedAgain() {
        let (f, _) = coordinator()
        let page = Page(); page.loaded = false
        let (s, _) = service(f, page: page)
        page.at = (0, 0)
        _ = f.coordinator.openKeyboard(at: 1)
        page.loaded = true
        let later = expectation(description: "home"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { later.fulfill() }
        wait(for: [later], timeout: 2)
        XCTAssertEqual(s.focused, 5)
        XCTAssertEqual(page.looks.last?.open, true, "the look goes again once the page answers (the first was lost)")
    }

    func testTheAgentTypesCapByCap() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        let done = expectation(description: "typed")
        var result: CLIPadKeyboardTyped?
        s.type("Hi 你!") { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(r.keys, [[56, 4], [34], [49], [56, 18]])
        XCTAssertEqual(r.texts, ["你"], "a character with no key goes in as text")
        XCTAssertEqual(result?.keys, 4); XCTAssertEqual(result?.asText, 1)
        XCTAssertEqual(result?.state.open, true); XCTAssertEqual(result?.state.wasOpen, false)
        XCTAssertEqual(r.events.filter { $0 == "keyboard-click" }.count, 5)
        XCTAssertEqual(r.events.first, "keyboard-open", "the person sees it open first")
        XCTAssertEqual(page.pressed, [4, 34, 49, 18], "each key's cap dips")
        XCTAssertEqual(s.focused, 18, "the focus ends on the last cap typed (!)")
    }

    func testTheAgentsLangPressesTheCap() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        let done = expectation(description: "lang")
        var result: CLIPadKeyboardSwitched?
        s.lang { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result?.switched, true); XCTAssertEqual(r.switched, 1)
        XCTAssertEqual(page.pressed, [63]); XCTAssertEqual(s.focused, 63)
    }

    func testTheAgentsTypingStopsWhenThePersonCloses() {
        let (f, _) = coordinator()
        let (s, r) = service(f)
        let done = expectation(description: "typed")
        var result: CLIPadKeyboardTyped?
        s.type("abcdefgh") { result = $0; done.fulfill() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { f.coordinator.closeKeyboard() }
        wait(for: [done], timeout: 5)
        XCTAssertLessThan(result?.keys ?? 99, 8); XCTAssertEqual(r.keys.count, result?.keys)
        XCTAssertEqual(result?.state.open, false)
    }

    func testTheAgentIsRefusedOverDSControlsOwnPage() {
        let (f, _) = coordinator()
        let (s, _) = service(f)
        f.coordinator.pad = .window
        XCTAssertEqual(s.open(), "ownWindow")
        f.coordinator.pad = nil
        XCTAssertNil(s.open()); XCTAssertTrue(s.close()); XCTAssertFalse(s.close())
    }

    // MARK: KBD-MORE

    func testTriangleHeldDeletesCharactersThenWords() {
        var k = opened()
        XCTAssertEqual(PadKeyboard.Stroke.wordBack.keys, [58, 51], "⌥⌫")
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1).commands, [.stroke(.backspace)])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 1.36).commands, [.stroke(.backspace)], "characters first")
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 2.1).commands, [.stroke(.backspace)])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 2.25).commands, [], "past 1.2 s the pace is a word's")
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 2.35).commands, [.stroke(.wordBack)], "held past 1.2 s: words")
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 2.48).commands, [], "a word every 0.22 s")
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 2.58).commands, [.stroke(.wordBack)])
        XCTAssertEqual(k.receive(.init(), at: 2.6).commands, [])
        XCTAssertEqual(k.receive(.init(buttons: [.triangle]), at: 2.7).commands, [.stroke(.backspace)], "a new press starts over")
    }

    func testOptionsSwitchesTheLanguageAndTheCoilsSayWhichWay() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(buttons: [.options]), at: 1).commands, [.lang])
        XCTAssertEqual(k.receive(.init(buttons: [.options]), at: 1.1).commands, [], "once a press")
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        var chinese = false
        s.switchInput = { r.switched += 1; chinese.toggle(); return true }
        s.inputSource = { (chinese ? "Pinyin" : "ABC", chinese) }
        tap(f, .options, at: 1.1)
        XCTAssertEqual(r.switched, 1); XCTAssertEqual(page.pressed.last, 63, "the 中/英 cap dips")
        settle()
        XCTAssertEqual(r.events.last, "keyboard-lang-zh"); XCTAssertEqual(page.looks.last?.chinese, true)
        tap(f, .options, at: 1.2); settle()
        XCTAssertEqual(r.events.last, "keyboard-lang-en")
        s.switchInput = { false }
        tap(f, .options, at: 1.3)
        XCTAssertEqual(r.events.last, "keyboard-deny", "nothing to switch to")
        XCTAssertTrue(f.coordinator.padKeyboard.isOpen)
    }

    func testL2AndTheRightStickSizeItInsteadOfMovingIt() {
        var k = opened()
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: 0.9), at: 1).commands, [.shift(true), .scale(1)])
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: 0.9), at: 1.2).commands, [], "repeats after a moment")
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: 0.9), at: 1.36).commands, [.scale(1)])
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: 0.9), at: 1.45).commands, [])
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: 0.9), at: 1.55).commands, [.scale(1)])
        XCTAssertEqual(k.receive(.init(l2: 0.8), at: 1.6).commands, [])
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: -0.9), at: 1.7).commands, [.scale(-1)])
        XCTAssertEqual(k.receive(.init(rightY: -0.9), at: 1.8).commands, [.shift(false)], "L2 let go, stick still down: no drag")
        XCTAssertEqual(k.receive(.init(), at: 1.9).commands, [])
        XCTAssertEqual(k.receive(.init(rightY: -0.9), at: 2).commands, [.drag(x: 0, y: -0.9, dt: 0)], "after the centre it moves it again")
        XCTAssertEqual(k.receive(.init(l2: 0.8, rightY: 0.9), at: 2.05).commands, [.shift(true), .dragEnd, .scale(1)], "L2 mid-drag: the drag ends")
    }

    func testTheSizeStepsKeepItsMiddleStopAtTheScreenAndAreKept() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        _ = f.coordinator.openKeyboard(at: 1)
        XCTAssertEqual(page.scale, 1, "a 1440-point screen opens it at 100 %")
        page.origin = CGPoint(x: 300, y: 300)
        f.receive(.init(l2: 0.8, rightY: 0.9), at: 1.1); f.receive(.init(l2: 0.8), at: 1.15)
        XCTAssertEqual(page.scale, 1.1, accuracy: 0.001); XCTAssertEqual(r.events.last, "keyboard-size")
        XCTAssertEqual(page.origin.x, 300 - 39, accuracy: 0.5, "it grows about its middle")
        XCTAssertEqual(s.places.scale(for: "main@1440x900") ?? 0, 1.1, accuracy: 0.001, "kept for this screen")
        for i in 0..<12 { f.receive(.init(l2: 0.8, rightY: 0.9), at: 1.2 + Double(i) * 0.1); f.receive(.init(l2: 0.8), at: 1.25 + Double(i) * 0.1) }
        XCTAssertEqual(page.scale, PadKeyboardFrame.largest(in: CGRect(x: 0, y: 0, width: 1440, height: 900)), accuracy: 0.001)
        XCTAssertEqual(r.events.last, "keyboard-wall", "as big as the screen holds")
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1440, height: 900).contains(CGRect(origin: page.origin, size: page.size)), "kept on the screen")
        f.receive(.init(l2: 0.1), at: 3); f.receive(.init(buttons: [.circle]), at: 3.1); f.receive(.init(), at: 3.2)
        page.scale = 1
        _ = f.coordinator.openKeyboard(at: 4)
        XCTAssertEqual(page.scale, 1.8, accuracy: 0.001, "opens that big next time")
        XCTAssertEqual(PadKeyboardFrame.defaultScale(for: CGRect(x: 0, y: 0, width: 2560, height: 1415)), 1.4, accuracy: 0.001, "a big screen opens it bigger")
        XCTAssertEqual(PadKeyboardFrame.defaultScale(for: CGRect(x: 0, y: 0, width: 1728, height: 1080)), 1, accuracy: 0.001)
    }

    func testAFingerSlidesTheFocusAndPressingThePadPressesIt() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, r) = service(f, page: page)
        var closed = PadKeyboard()
        XCTAssertEqual(closed.touch([.init(id: 1, x: 0, y: 0)], at: 0), [], "not while closed"); XCTAssertEqual(closed.touchPress(), [])
        _ = f.coordinator.openKeyboard(at: 1)
        let before = r.events.count
        f.coordinator.keyboardTouch([.init(id: 1, x: 1900, y: 20)], at: 1.1)
        XCTAssertEqual(s.focused, 5, "landing in a corner of the pad moves nothing"); XCTAssertEqual(r.events.count, before)
        f.coordinator.keyboardTouch([.init(id: 1, x: 1714, y: 20)], at: 1.11)
        XCTAssertEqual(s.focused, 0, "a key to the left"); XCTAssertEqual(r.events.last, "keyboard-move")
        let moves = r.events.count
        f.coordinator.keyboardTouch([.init(id: 1, x: 1700, y: 20)], at: 1.12)
        XCTAssertEqual(r.events.count, moves, "the same cap: no tick")
        XCTAssertTrue(f.coordinator.keyboardTouchPress())
        XCTAssertEqual(r.keys.last, [0], "pressing the pad presses it"); XCTAssertEqual(r.events.last, "keyboard-click")
        let slides = page.slides.count
        f.coordinator.keyboardTouch([.init(id: 1, x: 1690, y: 40)], at: 1.13); f.coordinator.keyboardTouch([.init(id: 1, x: 1670, y: 50)], at: 1.14)
        XCTAssertEqual(page.slides.count, slides, "the finger rolling off the press moves nothing")
        f.coordinator.closeKeyboard()
        XCTAssertFalse(f.coordinator.keyboardTouchPress(), "closed: the pad is the desktop's again")
    }

    func testTheAgentSizesItOrPutsItBack() {
        let (f, _) = coordinator()
        let page = Page()
        let (s, _) = service(f, page: page)
        let done = expectation(description: "sized")
        var results: [CLIPadKeyboardSized] = []
        s.size(150) { results.append($0)
            s.size(150) { results.append($0)
                s.size(nil) { results.append($0); done.fulfill() } } }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(results[0].changed, true); XCTAssertEqual(results[0].state.scale, 150)
        XCTAssertEqual(results[1].changed, false, "already that big")
        XCTAssertEqual(results[2].reset, true); XCTAssertEqual(results[2].state.scale, 100, "this screen's own size")
        XCTAssertNil(s.places.scale(for: "main@1440x900"), "forgotten")
    }

    func testTheNewMomentsBorrowMeasuredCues() {
        let events = Dictionary(uniqueKeysWithValues: Names.padKeyboard.events.map { ($0.name, $0.cue) })
        XCTAssertEqual(events["keyboard-lang-zh"], "web-drawer-in"); XCTAssertEqual(events["keyboard-lang-en"], "web-drawer-out")
        XCTAssertEqual(events["keyboard-size"], "web-ratchet"); XCTAssertEqual(events["keyboard-word"], "web-snap")
    }
}
