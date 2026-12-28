// XP-108: the keyboard sender on intents. These follow the App's KeyboardOutputTests (which stay with the App and
// its CGEvents) case by case where the case does not depend on how an event is made.

import XCTest
@testable import DSTesting
import DSConfig
import PAL
import PALTesting
@testable import DSRuntime

final class KeyOutputTests: XCTestCase {
    private func key(_ name: String) -> Key { Key(name: name)! }
    private func make(_ injector: FakeInjector, configuration: Configuration = .builtIn) -> KeyOutput {
        InputScenarios.keys(injector, configuration: configuration)
    }
    func testWindowSwitchPlanIsEditableWithoutChangingItsDefaultBinding() throws {
        let defaults=Configuration.builtIn
        XCTAssertEqual(defaults.base["l1"],.cmd_grave)
        XCTAssertEqual(defaults.macros["cmd_grave"]?.code,50)
        XCTAssertEqual(defaults.macros["cmd_grave"]?.modifiers,.primary)
        XCTAssertTrue((Configuration.catalog["macroIDs"] as! [String]).contains("cmd_grave"))
        XCTAssertEqual(Set(Configuration.catalog["macroIDs"] as! [String]),Set(defaults.macros.keys).union(["dictation"]))
        let changed=ConfigFixture.value(#""macros":{"cmd_grave":{"keyCodes":[58,0]}}"#)
        XCTAssertEqual(changed.base["l1"],.cmd_grave)
        XCTAssertEqual(DeskOutput.plan(.window,configuration:changed).0,Key(macCode:0))
        XCTAssertEqual(DeskOutput.plan(.window,configuration:changed).1,.alt)
        XCTAssertEqual(try Configuration.validated(changed.encoded(),complete:true),changed)
    }

    /// 2026-12-22: on Windows a Mac's shortcut is pressed as Windows does the same (`SystemChords`); what Windows has
    /// nothing for is refused with nothing sent.
    func testAMacsShortcutIsPressedAsWindowsDoesIt() {
        let injector = FakeInjector(), keys = KeyOutput(injector: injector, resolve: { InputKey(name: $0.name, code: UInt16($0.windowsScanCode ?? 0)) })
        keys.system = .win
        XCTAssertEqual(keys.send(.redo), .success)
        XCTAssertEqual(injector.sent.compactMap { if case .key(let key, true, _, _) = $0 { return key.name }; return nil }, ["PrimaryLeft", "KeyY"])
        var hide = Configuration.builtIn; hide.macros["user:hide"] = .init(chord: [Key(name: "PrimaryLeft")!, Key(name: "KeyH")!])
        keys.useConfiguration { hide }
        let before = injector.sent.count
        XCTAssertEqual(keys.send(plan: hide.macros["user:hide"]!), .failure(partial: false, message: L10n.t("app.keyboardOutput.chordElsewhere.error")))
        XCTAssertEqual(injector.sent.count, before)
    }
    /// (macOS code, down, modifiers, report) of each key intent; a text intent is code -1.
    private func codes(_ intents: [InputIntent]) -> [Int] {
        intents.map { if case .key(let key, _, _, _) = $0 { return Int(key.code) }; return -1 }
    }
    private func modifiers(_ intents: [InputIntent]) -> [InputModifiers] {
        intents.map { if case .key(_, _, let held, _) = $0 { return held }; return [] }
    }
    private func reports(_ intents: [InputIntent]) -> [KeyReport?] {
        intents.map { if case .key(_, _, _, let report) = $0 { return report }; return nil }
    }
    private func downs(_ intents: [InputIntent]) -> [Bool] {
        intents.map {
            switch $0 {
            case .key(_, let down, _, _), .text(_, let down): return down
            default: return false
            }
        }
    }

    func testChordPressesEveryKeyAndReleasesInReverseOrder() {
        let injector = FakeInjector(), keyboard = make(injector)
        XCTAssertEqual(keyboard.send(chord: [.primaryLeft, key("KeyA"), key("KeyS"), key("KeyD"), key("KeyF")]), .success)
        XCTAssertEqual(codes(injector.sent), [55, 0, 1, 2, 3, 3, 2, 1, 0, 55])
        XCTAssertEqual(reports(injector.sent), [.modifierChange, .key, .key, .key, .key, .key, .key, .key, .key, .modifierChange])
        XCTAssertEqual(downs(injector.sent), [true, true, true, true, true, false, false, false, false, false])
        XCTAssertTrue(modifiers(injector.sent).prefix(9).allSatisfy { $0.contains(.primary) })
        XCTAssertEqual(modifiers(injector.sent).last, [])
        XCTAssertTrue(injector.sent.last!.isRelease)
        XCTAssertTrue(keyboard.ready)
        XCTAssertTrue(injector.nothingHeld)
    }

    func testChordFailureOnlyReleasesPossiblyPressedKeys() {
        let injector = FakeInjector(), keyboard = make(injector)
        var failed = false
        injector.fails = { _ in
            if !failed, injector.offered.count == 3 { failed = true; return true }
            return false
        }
        XCTAssertNotEqual(keyboard.send(chord: [.primaryLeft, key("KeyA"), key("KeyS"), key("KeyD")]), .success)
        XCTAssertEqual(codes(Array(injector.offered.prefix(3))), [55, 0, 1])
        XCTAssertEqual(codes(Array(injector.offered.dropFirst(3))), [1, 0, 55])
        XCTAssertTrue(injector.offered.dropFirst(3).allSatisfy(\.isRelease))
        XCTAssertTrue(keyboard.ready)
    }

    func testChordPressesModifiersFirstWhateverTheOrderGiven() {
        let injector = FakeInjector(), keyboard = make(injector)
        XCTAssertEqual(keyboard.send(chord: [key("KeyA"), .primaryLeft]), .success)
        XCTAssertEqual(codes(injector.sent), [55, 0, 0, 55])
        XCTAssertEqual(modifiers(injector.sent), [.primary, .primary, .primary, []])
    }

    func testAnEmptyChordAndAKeyThisSystemLacksSendNothing() {
        let injector = FakeInjector(), keyboard = make(injector)
        XCTAssertNotEqual(keyboard.send(chord: []), .success)
        // The Windows key has no macOS code: nothing goes down, not even the keys before it.
        XCTAssertEqual(keyboard.send(chord: [.primaryLeft, .systemLeft, key("KeyA")]),
                       .failure(partial: false, message: L10n.t("app.keyboardOutput.chordEvent.error")))
        XCTAssertEqual(keyboard.send(key: .systemLeft), .failure(partial: false, message: L10n.t("app.keyboardOutput.keyEvent.error")))
        XCTAssertEqual(keyboard.hold(owner: "x", key: .systemLeft, pressed: true),
                       .failure(partial: false, message: L10n.t("app.keyboardOutput.holdEvent.error")))
        XCTAssertTrue(injector.offered.isEmpty)
        XCTAssertTrue(keyboard.ready)
    }

    func testAHoldKeepsTheKeyDownUntilItsOwnerLetsGoAndFlushCleansUp() {
        let injector = FakeInjector(), keyboard = make(injector)
        XCTAssertEqual(keyboard.hold(owner: "cross", key: .primaryLeft, pressed: true), .success)
        XCTAssertEqual(injector.sent, [.key(InputKey(name: "PrimaryLeft", code: 55), down: true, modifiers: .primary, report: .modifierChange)])
        XCTAssertEqual(keyboard.send(key: key("KeyA")), .success)
        XCTAssertEqual(injector.sent.count, 3)
        XCTAssertEqual(keyboard.holdOwners, ["cross"])
        XCTAssertEqual(keyboard.hold(owner: "cross", pressed: false), .success)
        XCTAssertEqual(injector.sent.last, .key(InputKey(name: "PrimaryLeft", code: 55), down: false, modifiers: [], report: .modifierChange))
        XCTAssertTrue(injector.sent.last!.isRelease)
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertNotEqual(keyboard.hold(owner: "blocked", key: key("KeyA"), pressed: true, checkTarget: { false }), .success)
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertEqual(keyboard.hold(owner: "touchpadHold", key: .fn, pressed: true), .success)
        keyboard.flush()
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertEqual(injector.sent.last, .key(InputKey(name: "Fn", code: 63), down: false, modifiers: [], report: .modifierChange))
        XCTAssertTrue(injector.nothingHeld)
    }

    func testASymbolIsOnePressWithItsTextAndACleanRelease() {
        for (symbol, text): (KeyOutput.Symbol, String) in [(.slash, " /"), (.at, " @")] {
            let injector = FakeInjector(), keyboard = make(injector)
            XCTAssertEqual(keyboard.send(symbol), .success)
            XCTAssertEqual(injector.sent, [.text(text, down: true), .text("", down: false)])
        }
    }

    func testReturnAndShiftReturnAreOnePairWithACleanRelease() {
        for shift in [false, true] {
            let injector = FakeInjector(), keyboard = make(injector)
            XCTAssertEqual(shift ? keyboard.send(key: .enter, modifiers: .shift) : keyboard.confirmReturn(checkTarget: { true }), .success)
            keyboard.flush(); keyboard.flush()
            XCTAssertEqual(codes(injector.sent), [36, 36])
            XCTAssertEqual(downs(injector.sent), [true, false])
            XCTAssertEqual(modifiers(injector.sent), [shift ? .shift : [], []])
            XCTAssertEqual(reports(injector.sent), [.key, .key])
        }
    }

    func testTheSwitcherOwnsItsModifierAcrossStepsAndReleasesItOnce() {
        let injector = FakeInjector(), keyboard = make(injector)
        XCTAssertEqual(keyboard.beginSwitch(), .success)
        XCTAssertNotEqual(keyboard.send(.paste), .success)
        XCTAssertEqual(keyboard.stepSwitch(left: true), .success)
        XCTAssertEqual(keyboard.stepSwitch(left: false), .success)
        XCTAssertEqual(keyboard.finishSwitch(cancel: false), .success)
        keyboard.flush(); keyboard.flush()
        XCTAssertEqual(codes(injector.sent), [55, 48, 48, 48, 48, 48, 48, 55])
        XCTAssertEqual(modifiers(injector.sent), [.primary, .primary, .primary, [.primary, .shift], .primary, .primary, .primary, []])
        XCTAssertEqual(downs(injector.sent), [true, true, false, true, false, true, false, false])
        XCTAssertTrue(injector.nothingHeld)
    }

    func testTheSwitcherIsHeldOpenWithAltWhereThatIsItsKey() {
        let injector = FakeInjector(), keyboard = make(injector)
        keyboard.switcher = .alt
        XCTAssertEqual(keyboard.beginSwitch(), .success)
        XCTAssertEqual(keyboard.stepSwitch(left: true), .success)
        XCTAssertEqual(keyboard.finishSwitch(cancel: false), .success)
        XCTAssertEqual(codes(injector.sent), [58, 48, 48, 48, 48, 58])
        XCTAssertEqual(modifiers(injector.sent), [.alt, .alt, .alt, [.alt, .shift], .alt, []])
    }

    func testCancellingTheSwitcherSendsEscapeUnderTheModifierThenReleases() {
        let injector = FakeInjector(), keyboard = make(injector)
        XCTAssertEqual(keyboard.beginSwitch(), .success)
        XCTAssertEqual(keyboard.finishSwitch(cancel: true), .success)
        XCTAssertEqual(codes(injector.sent), [55, 48, 48, 53, 53, 55])
        XCTAssertEqual(modifiers(injector.sent), [.primary, .primary, .primary, .primary, .primary, []])
        XCTAssertNotEqual(keyboard.stepSwitch(left: true), .success)
    }

    func testAFailedTabReleaseStillLetsGoOfTheModifierAndNeverPressesAgain() {
        let injector = FakeInjector(), keyboard = make(injector)
        var refused = 0
        // The third intent is the Tab release of beginSwitch: refuse it once.
        injector.fails = { _ in
            if injector.offered.count == 3, refused == 0 { refused = 1; return true }
            return false
        }
        XCTAssertNotEqual(keyboard.beginSwitch(), .success)
        // Offered: ⌘ down, Tab down, Tab up (refused), then the clean-up: Tab up again, ⌘ up.
        XCTAssertEqual(codes(injector.offered), [55, 48, 48, 48, 55])
        XCTAssertEqual(downs(injector.offered), [true, true, false, false, false])
        XCTAssertTrue(keyboard.ready)
        XCTAssertTrue(injector.nothingHeld)
    }

    func testAReleaseThatKeepsFailingBlocksNewPressesUntilItGoesThrough() {
        let injector = FakeInjector(), keyboard = make(injector)
        var broken = false
        injector.fails = { broken && $0.isRelease }
        XCTAssertEqual(keyboard.beginSwitch(), .success)
        broken = true
        XCTAssertNotEqual(keyboard.finishSwitch(cancel: false), .success)
        XCTAssertFalse(keyboard.ready)
        let before = injector.sent.count
        XCTAssertNotEqual(keyboard.send(key: .enter), .success)
        XCTAssertNotEqual(keyboard.send(chord: [.primaryLeft, key("KeyA")]), .success)
        XCTAssertNotEqual(keyboard.hold(owner: "x", key: key("KeyA"), pressed: true), .success)
        XCTAssertEqual(injector.sent.count, before, "nothing new was pressed")
        broken = false
        keyboard.flush()
        XCTAssertTrue(keyboard.ready)
        XCTAssertTrue(injector.nothingHeld)
        XCTAssertEqual(keyboard.send(key: .enter), .success)
    }

    func testShortcutsPressTheirModifiersThenTheKeyAndReleaseInReverse() {
        let cases: [(KeyOutput.Shortcut, Int, InputModifiers)] = [
            (.paste, 9, .primary), (.copy, 8, .primary), (.undo, 6, .primary), (.selectAll, 0, .primary),
            (.redo, 6, [.primary, .shift]), (.cut, 7, .primary), (.save, 1, .primary), (.interrupt, 8, .control),
            (.zoomIn, 24, .primary), (.zoomOut, 27, .primary), (.reset, 29, .primary)]
        for (shortcut, code, held) in cases {
            let injector = FakeInjector(), keyboard = make(injector)
            XCTAssertEqual(keyboard.send(shortcut), .success)
            let plan = Configuration.builtIn.macros[shortcut.rawValue]!
            let modifierCodes = plan.chord.dropLast().compactMap(\.macCode)
            XCTAssertEqual(codes(injector.sent), modifierCodes + [code, code] + modifierCodes.reversed())
            let ordinary = injector.sent.filter { if case .key(_, _, _, .key) = $0 { return true }; return false }
            XCTAssertEqual(ordinary.count, 2)
            XCTAssertEqual(modifiers([ordinary[0]]), [held])
            XCTAssertEqual(modifiers(injector.sent).last, [])
            let count = injector.sent.count
            keyboard.flush(); XCTAssertEqual(injector.sent.count, count)
        }
    }

    func testTextGoesInPiecesOfTwentyUnitsAndNeverSplitsAPair() {
        let injector = FakeInjector(), keyboard = make(injector)
        let text = String(repeating: "a", count: 19) + "😀" + String(repeating: "b", count: 24)
        XCTAssertEqual(keyboard.send(text: text, checkTarget: { true }), .success)
        let pieces: [String] = injector.sent.compactMap { if case .text(let piece, true) = $0 { return piece }; return nil }
        XCTAssertEqual(pieces.joined(), text)
        XCTAssertEqual(pieces.map { $0.utf16.count }, [19, 20, 6])
        XCTAssertEqual(downs(injector.sent), [true, false, true, false, true, false])
        XCTAssertTrue(injector.nothingHeld)
    }

    func testInvalidTextAndADryRunSendNothing() {
        let injector = FakeInjector(), keyboard = make(injector)
        for bad in ["", "a\nb", "\u{7}", String(repeating: "x", count: 513)] {
            XCTAssertEqual(keyboard.send(text: bad, checkTarget: { true }),
                           .failure(partial: false, message: L10n.t("app.keyboardOutput.textInvalid.error")))
        }
        var said: [String] = []
        keyboard.dryRun = true; keyboard.log = { said.append($0) }
        XCTAssertEqual(keyboard.send(text: "hello", checkTarget: { true }), .dryRun)
        XCTAssertEqual(keyboard.send(chord: [.primaryLeft, key("KeyA")]), .dryRun)
        XCTAssertEqual(keyboard.beginSwitch(), .dryRun)
        XCTAssertEqual(keyboard.hold(owner: "x", key: key("KeyA"), pressed: true), .dryRun)
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertEqual(said.count, 2)
        XCTAssertTrue(injector.offered.isEmpty)
    }

    func testATargetThatChangesStopsTheTextWithoutSendingTheRest() {
        let injector = FakeInjector(), keyboard = make(injector)
        var asked = 0
        let result = keyboard.send(text: String(repeating: "a", count: 45)) { asked += 1; return asked < 2 }
        XCTAssertEqual(result, .failure(partial: true, message: L10n.t("app.keyboardOutput.textTarget.error")))
        XCTAssertEqual(injector.sent.count, 2)
        XCTAssertTrue(injector.nothingHeld)
        XCTAssertTrue(keyboard.ready)
    }

    func testAnUnreachableTargetRefusesThePressAndNothingStaysHeld() {
        let injector = FakeInjector(), keyboard = make(injector)
        injector.unreachable = "locked"
        XCTAssertEqual(keyboard.send(key: .enter), .failure(partial: true, message: L10n.t("app.keyboardOutput.textSend.error")))
        XCTAssertNotEqual(keyboard.send(chord: [.primaryLeft, key("KeyA")]), .success)
        XCTAssertNotEqual(keyboard.beginSwitch(), .success)
        XCTAssertTrue(injector.sent.allSatisfy(\.isRelease), "only releases went through")
        XCTAssertTrue(injector.nothingHeld)
        injector.unreachable = nil
        keyboard.flush()
        XCTAssertEqual(keyboard.send(key: .enter), .success)
    }

    func testTheConfigurationsOwnChordAndTextAreWhatIsSent() {
        let configuration = ConfigFixture.value(#""slashText":"//","atText":"@@""#)
        let injector = FakeInjector(), keyboard = make(injector, configuration: configuration)
        XCTAssertEqual(keyboard.send(.slash), .success)
        XCTAssertEqual(injector.sent.first, .text("//", down: true))
        var live = Configuration.builtIn
        keyboard.useConfiguration { live }
        live = configuration
        injector.clear()
        XCTAssertEqual(keyboard.send(.at), .success)
        XCTAssertEqual(injector.sent.first, .text("@@", down: true))
    }

    func testAKeyIsThisSystemsCodeForIt() {
        let a = Key(name: "KeyA")!
        XCTAssertEqual(KeyOutput.systemKey(a)?.name, "KeyA")
        #if os(Windows)
        XCTAssertEqual(KeyOutput.systemKey(a)?.code, 0x1E)
        XCTAssertNil(KeyOutput.systemKey(.fn))
        #else
        XCTAssertEqual(KeyOutput.systemKey(a)?.code, 0)
        XCTAssertNil(KeyOutput.systemKey(.systemLeft))
        #endif
        XCTAssertEqual(KeyOutput.modifier(for: .primaryLeft), .primary)
        XCTAssertEqual(KeyOutput.modifier(for: .fn), .fn)
        XCTAssertNil(KeyOutput.modifier(for: a))
    }
}
