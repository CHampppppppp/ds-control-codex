// XP-108: what the keyboard and pointer are sent, as intents, for a fixed list of scenarios, against the answers kept
// in `Tests/Fixtures/xp108-intents.json`. The keys are resolved to their macOS codes on every system, so the file is
// the same wherever it is written, and the Mac's equivalence test (ds-padTests/InputEquivalenceTests) can turn the
// same file into CGEvents and compare them with what the App posted before.
//
// To write the file again after a deliberate change:  XP108_RECORD_INTENTS=1 swift test --filter InputGoldenTests

import XCTest
import DSConfig
import PAL
import PALTesting
@testable import DSRuntime

enum InputScenarios {
    static let macKey: (Key) -> InputKey? = { key in key.macCode.map { InputKey(name: key.name, code: UInt16($0)) } }
    static func keys(_ injector: FakeInjector, configuration: Configuration = .builtIn) -> KeyOutput {
        let keys = KeyOutput(configuration: configuration, injector: injector, resolve: macKey)
        keys.switcher = .primary; keys.system = .mac
        return keys
    }
    static func key(_ name: String) -> Key { Key(name: name)! }

    /// Keyboard scenarios, in the order of the file. Each has a twin of the same name on the App's old path in
    /// ds-padTests/InputEquivalenceTests.
    static let keyboard: [(name: String, run: (KeyOutput) -> Void)] = [
        ("tap-return", { _ = $0.send(key: .enter) }),
        ("tap-shift-return", { _ = $0.send(key: .enter, modifiers: .shift) }),
        ("tap-primary-tab", { _ = $0.send(key: .tab, modifiers: .primary) }),
        ("confirm-return", { _ = $0.confirmReturn(checkTarget: { true }) }),
        ("chord-primary-a-s-d-f", { _ = $0.send(chord: [.primaryLeft, key("KeyA"), key("KeyS"), key("KeyD"), key("KeyF")]) }),
        ("chord-key-before-modifier", { _ = $0.send(chord: [key("KeyA"), .primaryLeft]) }),
        ("chord-primary-shift-digit4", { _ = $0.send(chord: [.primaryLeft, .shiftLeft, key("Digit4")]) }),
        ("shortcut-paste", { _ = $0.send(.paste) }),
        ("shortcut-redo", { _ = $0.send(.redo) }),
        ("shortcut-interrupt", { _ = $0.send(.interrupt) }),
        ("symbol-slash", { _ = $0.send(.slash) }),
        ("symbol-at", { _ = $0.send(.at) }),
        ("text-short", { _ = $0.send(text: "hello", checkTarget: { true }) }),
        ("text-45-units-with-pairs", { _ = $0.send(text: String(repeating: "a", count: 19) + "😀" + String(repeating: "b", count: 24), checkTarget: { true }) }),
        ("hold-modifier", { _ = $0.hold(owner: "cross", key: .primaryLeft, pressed: true); _ = $0.hold(owner: "cross", pressed: false) }),
        ("hold-fn-then-flush", { _ = $0.hold(owner: "touchpadHold", key: .fn, pressed: true); $0.flush() }),
        ("hold-ordinary-key", { _ = $0.hold(owner: "square", key: key("KeyA"), pressed: true); _ = $0.hold(owner: "square", pressed: false) }),
        ("hold-modifier-with-tap-inside", { _ = $0.hold(owner: "cross", key: .primaryLeft, pressed: true); _ = $0.send(key: key("KeyA")); _ = $0.hold(owner: "cross", pressed: false) }),
        ("switch-begin-left-right-confirm", { _ = $0.beginSwitch(); _ = $0.stepSwitch(left: true); _ = $0.stepSwitch(left: false); _ = $0.finishSwitch(cancel: false) }),
        ("switch-begin-cancel", { _ = $0.beginSwitch(); _ = $0.finishSwitch(cancel: true) }),
    ]

    static func intents() -> [String: [InputIntent]] {
        var all: [String: [InputIntent]] = [:]
        for scenario in keyboard {
            let injector = FakeInjector()
            scenario.run(keys(injector))
            all[scenario.name] = injector.sent
        }
        return all
    }
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/xp108-intents.json")
}

final class InputGoldenTests: XCTestCase {
    func testKeyboardScenariosSendTheRecordedIntents() throws {
        let now = InputScenarios.intents()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if ProcessInfo.processInfo.environment["XP108_RECORD_INTENTS"] == "1" {
            var data = try encoder.encode(now)
            data.append(0x0A)
            try data.write(to: InputScenarios.file)
            return
        }
        let recorded = try JSONDecoder().decode([String: [InputIntent]].self, from: Data(contentsOf: InputScenarios.file))
        XCTAssertEqual(Set(recorded.keys), Set(now.keys))
        for (name, intents) in now {
            XCTAssertEqual(intents, recorded[name], name)
        }
    }

    /// Every scenario leaves nothing held: each press in it has its release after it.
    func testEveryScenarioEndsWithNothingHeld() {
        for scenario in InputScenarios.keyboard {
            let injector = FakeInjector()
            scenario.run(InputScenarios.keys(injector))
            XCTAssertTrue(injector.nothingHeld, scenario.name)
            XCTAssertFalse(injector.sent.isEmpty, scenario.name)
        }
    }
}
