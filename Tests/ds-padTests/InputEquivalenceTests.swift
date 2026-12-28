// XP-108: the events the App posts, before and after they are computed as intents.
// This target builds only on macOS. Both tests are skipped unless asked
// for. Nothing is posted to the system: every event is caught before it would be.
//
//   1. Record, on the App's own path (KeyboardOutput, Desktop), what each scenario posts:
//        XP108_RECORD=1 swift test --filter InputEquivalenceTests/testRecordWhatTheAppPosts
//      It writes Tests/Fixtures/xp108-cgevents.json. Check that file in.
//   2. Compare: the intents in Tests/Fixtures/xp108-intents.json (written by DSRuntimeTests/InputGoldenTests from the
//      shared senders, scenario for scenario) go through PlatformMac's MacInjector and must be the recorded events;
//      the pointer scenarios run the shared PointerOutput over MacInjector here, because they start from where the
//      pointer really is:
//        XP108_COMPARE=1 swift test --filter InputEquivalenceTests/testIntentsBecomeTheSameEvents
//
// Keep the mouse still while either runs: the pointer scenarios read its position.

import XCTest
import CoreGraphics
import PlatformMac
@testable import ds_pad

final class InputEquivalenceTests: XCTestCase {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
    private static let recorded = fixtures.appendingPathComponent("xp108-cgevents.json")
    private static let intents = fixtures.appendingPathComponent("xp108-intents.json")

    /// Everything about an event that the App sets or that a receiver reads.
    static func describe(_ event: CGEvent) -> String {
        let type = event.type
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            var units = [UniChar](repeating: 0, count: 64); var length = 0
            event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
            return "key type=\(type.rawValue) code=\(event.getIntegerValueField(.keyboardEventKeycode)) flags=\(event.flags.rawValue)"
                + " repeat=\(event.getIntegerValueField(.keyboardEventAutorepeat)) text=\(Array(units.prefix(length)))"
        case .scrollWheel:
            return "scroll continuous=\(event.getIntegerValueField(.scrollWheelEventIsContinuous))"
                + " point1=\(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) point2=\(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))"
                + " line1=\(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) line2=\(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))"
                + " phase=\(event.getIntegerValueField(.scrollWheelEventScrollPhase)) momentum=\(event.getIntegerValueField(.scrollWheelEventMomentumPhase))"
        default:
            return "mouse type=\(type.rawValue) button=\(event.getIntegerValueField(.mouseEventButtonNumber))"
                + " clicks=\(event.getIntegerValueField(.mouseEventClickState))"
                + " dx=\(event.getIntegerValueField(.mouseEventDeltaX)) dy=\(event.getIntegerValueField(.mouseEventDeltaY))"
                + " at=\(event.location.x),\(event.location.y)"
        }
    }

    // MARK: the App's own path

    /// The twins of DSRuntimeTests' `InputScenarios.keyboard`, by name, in the App's terms (macOS key codes).
    private static let keyboard: [(name: String, run: (KeyboardOutput) -> Void)] = [
        ("tap-return", { _ = $0.send(code: 36) }),
        ("tap-shift-return", { _ = $0.send(code: 36, flags: .maskShift) }),
        ("tap-primary-tab", { _ = $0.send(code: 48, flags: .maskCommand) }),
        ("confirm-return", { _ = $0.confirmReturn(checkTarget: { true }) }),
        ("chord-primary-a-s-d-f", { _ = $0.send(keys: [55, 0, 1, 2, 3]) }),
        ("chord-key-before-modifier", { _ = $0.send(keys: [0, 55]) }),
        ("chord-primary-shift-digit4", { _ = $0.send(keys: [55, 56, 21]) }),
        ("shortcut-paste", { _ = $0.send(.paste) }),
        ("shortcut-redo", { _ = $0.send(.redo) }),
        ("shortcut-interrupt", { _ = $0.send(.interrupt) }),
        ("symbol-slash", { _ = $0.send(.slash) }),
        ("symbol-at", { _ = $0.send(.at) }),
        ("text-short", { _ = $0.send(text: "hello", checkTarget: { true }) }),
        ("text-45-units-with-pairs", { _ = $0.send(text: String(repeating: "a", count: 19) + "😀" + String(repeating: "b", count: 24), checkTarget: { true }) }),
        ("hold-modifier", { _ = $0.hold(owner: "cross", code: 55, pressed: true); _ = $0.hold(owner: "cross", pressed: false) }),
        ("hold-fn-then-flush", { _ = $0.hold(owner: "touchpadHold", code: 63, pressed: true); $0.flush() }),
        ("hold-ordinary-key", { _ = $0.hold(owner: "square", code: 0, pressed: true); _ = $0.hold(owner: "square", pressed: false) }),
        ("hold-modifier-with-tap-inside", { _ = $0.hold(owner: "cross", code: 55, pressed: true); _ = $0.send(code: 0); _ = $0.hold(owner: "cross", pressed: false) }),
        ("switch-begin-left-right-confirm", { _ = $0.beginSwitch(); _ = $0.stepSwitch(left: true); _ = $0.stepSwitch(left: false); _ = $0.finishSwitch(cancel: false) }),
        ("switch-begin-cancel", { _ = $0.beginSwitch(); _ = $0.finishSwitch(cancel: true) }),
    ]

    private static func appKeyboard() -> [String: [String]] {
        var all: [String: [String]] = [:]
        for scenario in keyboard {
            var events: [String] = []
            let output = KeyboardOutput(post: { events.append(describe($0)) })
            scenario.run(output)
            all[scenario.name] = events
        }
        return all
    }

    /// The pointer scenarios, the same calls on either sender.
    private struct Pointer {
        var button: (MouseButton, Bool) -> Void
        var move: (Double, Double) -> Void
        var scroll: (Int32, Int32) -> Void
    }
    private static let pointer: [(name: String, run: (Pointer) -> Void)] = [
        ("pointer-left-click", { $0.button(.left, true); $0.button(.left, false) }),
        ("pointer-double-click", { $0.button(.left, true); $0.button(.left, false); $0.button(.left, true); $0.button(.left, false) }),
        ("pointer-right-click", { $0.button(.right, true); $0.button(.right, false) }),
        ("pointer-middle-click", { $0.button(.middle, true); $0.button(.middle, false) }),
        ("pointer-move", { $0.move(3.4, -4.6) }),
        ("pointer-drag", { $0.button(.left, true); $0.move(5, 6); $0.button(.left, false) }),
        ("pointer-scroll", { $0.scroll(-3, 12) }),
    ]

    private static func appPointer() -> [String: [String]] {
        let oldPost = Desktop.postEvent, oldAllowed = Desktop.outputAllowed, oldDry = Desktop.dryRun
        defer { Desktop.postEvent = oldPost; Desktop.outputAllowed = oldAllowed; Desktop.dryRun = oldDry }
        Desktop.outputAllowed = { true }; Desktop.dryRun = false
        var all: [String: [String]] = [:]
        for scenario in pointer {
            var events: [String] = []
            Desktop.postEvent = { events.append(describe($0)) }
            Desktop.pointer = Desktop.makePointer()
            scenario.run(Pointer(
                button: { button, down in Desktop.mouseButton(button == .left ? .left : button == .right ? .right : .center, down: down) },
                move: { Desktop.moveCursor(dx: $0, dy: $1) },
                scroll: { Desktop.scroll(dx: $0, dy: $1) }))
            Desktop.releaseMouseButtons()
            all[scenario.name] = events
        }
        return all
    }

    // MARK: the intents' path

    private static func intentKeyboard() throws -> [String: [String]] {
        let scenarios = try JSONDecoder().decode([String: [InputIntent]].self, from: Data(contentsOf: intents))
        var all: [String: [String]] = [:]
        for (name, list) in scenarios {
            var events: [String] = []
            let injector = MacInjector(post: { events.append(describe($0)) })
            try injector.submit(list)
            all[name] = events
        }
        return all
    }

    private static func intentPointer() -> [String: [String]] {
        var all: [String: [String]] = [:]
        for scenario in pointer {
            var events: [String] = []
            let injector = MacInjector(post: { events.append(describe($0)) })
            let output = PointerOutput(injector: injector, clock: AppEngine.clock, bounds: { Desktop.screenBounds() })
            scenario.run(Pointer(button: { output.button($0, down: $1) }, move: { output.move(dx: $0, dy: $1) },
                                 scroll: { output.scroll(dx: $0, dy: $1) }))
            output.releaseButtons()
            all[scenario.name] = events
        }
        return all
    }

    // MARK: the two steps

    func testRecordWhatTheAppPosts() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["XP108_RECORD"] == "1", "set XP108_RECORD=1 to record")
        let all = Self.appKeyboard().merging(Self.appPointer()) { first, _ in first }
        XCTAssertEqual(all.count, Self.keyboard.count + Self.pointer.count)
        XCTAssertTrue(all.values.allSatisfy { !$0.isEmpty })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(all)
        data.append(0x0A)
        try data.write(to: Self.recorded)
    }

    func testIntentsBecomeTheSameEvents() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["XP108_COMPARE"] == "1", "set XP108_COMPARE=1 to compare")
        let recorded = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: Self.recorded))
        let now = try Self.intentKeyboard().merging(Self.intentPointer()) { first, _ in first }
        XCTAssertEqual(Set(now.keys), Set(recorded.keys))
        for (name, events) in now.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(events, recorded[name], name)
        }
        // And the App's own path still posts what was recorded (the pointer has not moved, nothing else changed).
        let app = Self.appKeyboard().merging(Self.appPointer()) { first, _ in first }
        for (name, events) in app.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(events, recorded[name], "the App's own path: \(name)")
        }
    }
}
