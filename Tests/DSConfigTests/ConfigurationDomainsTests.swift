import Foundation
import XCTest
@testable import DSConfig
@testable import DSTesting

/// CFG-CORE: the settings blocks (`haptics`, `light`, `triggerUses`, `dictation`, `appearance`, `handBackRules`, `input`).
final class ConfigurationDomainsTests: XCTestCase {
    private func rejected(_ body: String, file: StaticString = #filePath, line: UInt = #line) {
        let r = ConfigFixture.resolve("{\"schemaVersion\":1," + body + "}")
        XCTAssertFalse(r.diagnostics.isEmpty, body, file: file, line: line)
        XCTAssertEqual(r.configuration, .builtIn, "the whole file falls back", file: file, line: line)
    }

    func testBlocksParse() {
        let c = ConfigFixture.value(#""haptics":{"feel":"wood","strength":0.6},"light":{"breathe":false,"meter":{"gateDB":12,"floorDB":-50}},"#
            + #""triggerUses":{"safety-wall":"damped-wall"},"dictation":{"autoSend":true,"sendDelayMs":1200},"#
            + #""input":{"desktopAtLaunch":false,"edgePush":{"distance":300}},"handBackRules":{"steam":false}"#)
        XCTAssertEqual(c.haptics.feel, "wood"); XCTAssertEqual(c.haptics.strength, 0.6)
        XCTAssertFalse(c.light.breathe); XCTAssertEqual(c.light.gateDB, 12); XCTAssertEqual(c.light.floorDB, -50); XCTAssertNil(c.light.ceilDB)
        XCTAssertEqual(c.triggerUses[use: "safety-wall"], "damped-wall")
        XCTAssertTrue(c.dictation.autoSend); XCTAssertEqual(c.dictation.sendDelayMs, 1200)
        XCTAssertFalse(c.input.desktopAtLaunch); XCTAssertEqual(c.input.edgeDistance, 300)
        XCTAssertFalse(c.handBackRules.steam)
    }
    func testBadValuesAreRejected() {
        rejected(#""haptics":{"feel":"velvet"}"#)
        rejected(#""haptics":{"strength":2}"#)
        rejected(#""haptics":{"unknown":1}"#)
        rejected(#""light":{"meter":{"gateDB":"8"}}"#)
        rejected(#""light":{"meter":{"rangeDB":1}}"#)
        // CFG-TRIGGER: any use may pick any effect, but the name must be one.
        rejected(#""triggerUses":{"safety-wall":"no-such-effect"}"#)
        rejected(#""triggerUses":{"recording":"Confirm Wall"}"#)
        rejected(#""dictation":{"memoLocale":"中文"}"#)
        rejected(#""appearance":{"shell":"red"}"#)
        rejected(#""input":{"edgePush":{"distance":10}}"#)
        rejected(#""haptics":[]"#)
        rejected(#""haptics":{"rumbleStrength":256}"#)
        rejected(#""parameters":{"safeThreshold":0.99}"#)
        rejected(#""dictation":{"sendDelayMs":-1}"#)
        rejected(#""dictation":{"autoSend":"yes"}"#)
        rejected(#""light":{"meter":{"floorDB":5}}"#)
        rejected(#""input":{"desktopAtLaunch":1}"#)
    }
    func testBlocksAreGlobalOnly() {
        // CFG-WHEEL: `wheels` is the one block an app may carry (its own droplets; WheelConfigurationTests).
        for block in Configuration.blocks.map(\.key) where block != "wheels" {
            rejected("\"apps\":{\"com.example.app\":{\"\(block)\":{}}}")
        }
    }
    func testDiffLeavesDefaultsOutAndRoundTrips() throws {
        let defaults = try XCTUnwrap(JSONSerialization.jsonObject(with: Configuration.builtIn.encoded(differencesOnly: true)) as? [String: Any])
        for block in Configuration.blocks.map(\.key) { XCTAssertNil(defaults[block], block) }
        var c = Configuration.builtIn
        c.haptics.feel = "wood"; c.light.floorDB = -40; c.input.edgePause = 0.5
        let data = try c.encoded(differencesOnly: true)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((root["haptics"] as? [String: Any])?.keys.sorted(), ["feel"])
        XCTAssertNil(root["dictation"])
        // App layers inherit Global's blocks, so compare what is written, and the blocks themselves.
        let read = try Configuration.validated(data)
        XCTAssertEqual(try read.encoded(differencesOnly: true), data)
        XCTAssertEqual(read.haptics, c.haptics); XCTAssertEqual(read.light, c.light); XCTAssertEqual(read.input, c.input)
        XCTAssertEqual(read.effective(for: Configuration.selfApp).haptics.feel, "wood")
    }
    /// Over Bluetooth a memo needs the system input on DualSense Microphone, so the lock is on unless someone turns it off.
    func testTheMicrophoneLockIsOnByDefaultAndOnlyAnOffIsWritten() throws {
        XCTAssertTrue(Configuration.builtIn.dictation.micLock)
        let untouched = try JSONSerialization.jsonObject(with: Configuration.builtIn.encoded(differencesOnly: true)) as? [String: Any] ?? [:]
        XCTAssertNil((untouched["dictation"] as? [String: Any])?["micLock"])
        var off = Configuration.builtIn; off.dictation.micLock = false
        let written = try JSONSerialization.jsonObject(with: off.encoded(differencesOnly: true)) as? [String: Any] ?? [:]
        XCTAssertEqual((written["dictation"] as? [String: Any])?["micLock"] as? Bool, false)
    }
    func testResetKeepsTheBlocks() throws {
        var c = Configuration.builtIn
        c.haptics.strength = 0.4; c.dictation.micLock = false
        c.parameters.numbers["cursorSpeed"] = 500
        let reset = try c.resettingGlobal()
        XCTAssertEqual(reset.haptics.strength, 0.4); XCTAssertFalse(reset.dictation.micLock)
        XCTAssertEqual(reset.parameters.numbers["cursorSpeed"], 1600)
    }
    func testOneMebibyteBoundary() {
        XCTAssertEqual(Configuration.maxBytes, 1_048_576)
        let pad = { (n: Int) in "{\"schemaVersion\":1" + String(repeating: " ", count: n) + "}" }
        let fits = pad(Configuration.maxBytes - 19), over = pad(Configuration.maxBytes - 18)
        XCTAssertEqual(fits.utf8.count, Configuration.maxBytes)
        XCTAssertEqual(ConfigFixture.resolve(fits).diagnostics, [])
        XCTAssertFalse(ConfigFixture.resolve(over).diagnostics.isEmpty)
    }
    func testCatalogListsEveryBlockRow() {
        let paths = Configuration.blocks.flatMap(\.settings).compactMap { $0["path"] as? String }
        XCTAssertEqual(Set(paths).count, paths.count)
        for path in ["haptics.feel", "light.meter.gateDB", "triggerUses.safety-wall", "dictation.autoSend", "input.edgePush.distance",
                     "handBackRules.steam", "appearance.shell"] {
            XCTAssertTrue(paths.contains(path), path)
        }
    }
}
