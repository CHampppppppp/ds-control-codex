import XCTest
@testable import DSConfig

/// AC-SAFE: the new safety rules, the warnings, and 按块恢复默认 (`Configuration.resetting`).
final class SafeResetTests: XCTestCase {
    private func config(_ body: String) throws -> Configuration {
        try Configuration.validated(Data(("{\"schemaVersion\":1" + (body.isEmpty ? "" : "," + body) + "}").utf8))
    }
    private func rule(of error: Error) -> String? { (error as? Configuration.Invalid)?.rule }

    // MARK: Safety rules

    func testTheRulesInOrder() {
        XCTAssertEqual(SafetyRules.all.map(\.name), ["safety.lockout", "safety.reachable", "safety.assets"])
    }

    func testShippedAndBuiltInPassEveryRule() throws {
        for c in [Configuration.shipped, .builtIn] { for r in SafetyRules.all { XCTAssertNoThrow(try r.check(c), r.name) } }
    }

    /// 退路手势按得出来: a stick-edge desktop switch that holds the wheel's own triggers never completes (the wheel takes
    /// the sticks first).
    func testAnExitGestureSwallowedByTheWheelIsRefused() throws {
        let swallowed = #""input":{"gestures":{"seq:r3>r2Full":"none","hold:lsUp+rsUp+l2Full+r2Full@1.0":"system_desktop"}}"#
        XCTAssertThrowsError(try config(swallowed)) { XCTAssertEqual(self.rule(of: $0), "safety.reachable", "\($0)") }
        let sticks = #""input":{"gestures":{"seq:l3>l2Full":"none","hold:lsDown+rsDown+l2Full+r2Full@1.0":"system_sticks"}}"#
        XCTAssertThrowsError(try config(sticks)) { XCTAssertEqual(self.rule(of: $0), "safety.reachable", "\($0)") }
        // Without that wheel gesture, or with a second way out, it is fine.
        XCTAssertNoThrow(try config(#""input":{"gestures":{"seq:r3>r2Full":"none","chord:l2Full+r2Full":"none","hold:lsUp+rsUp+l2Full+r2Full@1.0":"system_desktop"}}"#))
        XCTAssertNoThrow(try config(#""input":{"gestures":{"hold:lsUp+rsUp+l2Full+r2Full@1.0":"system_desktop"}}"#))
        XCTAssertNoThrow(try config(#""input":{"gestures":{"seq:r3>r2Full":"none","hold:lsUp+rsUp@1.0":"system_desktop"}}"#))
    }

    func testAssetPathsAreFoundAnywhere() {
        let object: [String: Any] = ["a": "assets/voice/a.wav", "b": ["x", "assets/coil/b.ahap", ["c": "assets/image/c.png"]], "d": "assetsx"]
        XCTAssertEqual(Configuration.assetPaths(in: object), ["assets/voice/a.wav", "assets/coil/b.ahap", "assets/image/c.png"])
    }

    func testAMissingAssetIsRefusedWhenCommitted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ac-safe-assets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets/image"), withIntermediateDirectories: true)
        let saved = Assets.shared; Assets.shared = Assets(root: root); defer { Assets.shared = saved }
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("assets/image/a.png"))
        XCTAssertNoThrow(try Assets.shared.check("assets/image/a.png"))
        XCTAssertEqual(Assets.shared.sha256("assets/image/a.png")?.count, 64)
        XCTAssertThrowsError(try Assets.shared.check("assets/image/gone.png"))
        XCTAssertThrowsError(try Assets.shared.check("assets/image/a.exe"))
    }

    // MARK: Warnings

    /// Supervisor's change 2: what DS Control ships warns about nothing.
    func testShippedHasNoWarnings() throws {
        XCTAssertEqual(WarningRules.current(.shipped).map(\.rule), [])
        XCTAssertEqual(WarningRules.current(.builtIn).map(\.rule), [])
        XCTAssertEqual(WarningRules.current(try Configuration.validated(Data(Configuration.shippedJSON.utf8))).map(\.rule), [])
    }

    func testAMacroNoKeyUsesIsAWarningUntilBound() throws {
        let unused = try config(#""macros":{"user:copy":{"keyCodes":[55,8]}}"#)
        let found = WarningRules.current(unused)
        XCTAssertEqual(found.map(\.rule), ["warning.macroUnused"])
        XCTAssertEqual(found.first?.ref, "macro:user:copy")
        XCTAssertEqual(found.first?.code, .warning)
        XCTAssertTrue(found.first?.reason.contains("copy") == true)
        let bound = try config(#""macros":{"user:copy":{"keyCodes":[55,8]}},"base":{"l2":"user:copy"}"#)
        XCTAssertEqual(WarningRules.current(bound).map(\.rule), [])
        // `plan` / `commit` only name the new ones.
        XCTAssertEqual(WarningRules.warnings(unused, unused).map(\.rule), [])
        XCTAssertEqual(WarningRules.warnings(bound, unused).map(\.rule), ["warning.macroUnused"])
    }

    func testAPartlyFilledWheelWarns() throws {
        let partly = try config(#""wheels":{"media":{"open":"gesture","slots":4,"cells":{"right":{"emoji":"⏭️","name":"下一首","action":"media_next"}}}}"#)
        let found = WarningRules.current(partly).filter { $0.rule == "warning.wheelEmpty" }
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.ref?.hasPrefix("wheel:media/item:") == true, "\(String(describing: found.first?.ref))")
    }

    func testAChangedAssetIsAWarningUntilCommittedAgain() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ac-safe-hash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets/image"), withIntermediateDirectories: true)
        let assets = Assets(root: root), file = root.appendingPathComponent("history/assets.json")
        try Data([1]).write(to: root.appendingPathComponent("assets/image/a.png"))
        // A configuration naming the file (any field: the walk finds it).
        var c = Configuration.shipped
        c.slashText = "assets/image/a.png"
        let hashes = AssetHashes(file: file)
        XCTAssertEqual(hashes.changed(in: c, assets: assets), [], "nothing recorded yet")
        hashes.remember(c, assets: assets)
        XCTAssertEqual(hashes.changed(in: c, assets: assets), [])
        try Data([2]).write(to: root.appendingPathComponent("assets/image/a.png"))
        XCTAssertEqual(hashes.changed(in: c, assets: assets), ["assets/image/a.png"])
        XCTAssertEqual(AssetHashes(file: file).changed(in: c, assets: assets), ["assets/image/a.png"], "kept across launches")
        hashes.remember(c, assets: assets)
        XCTAssertEqual(hashes.changed(in: c, assets: assets), [])
    }

    // MARK: Reset

    func testEveryBlockIsTheShippedConfiguration() throws {
        XCTAssertEqual(try Configuration.shipped.resetting(Set(ResetBlock.allCases)), .shipped)
        let changed = try config(#""base":{"l2":"copy"},"parameters":{"cursorSpeed":2100},"slashText":"x","apps":{"com.x":{"base":{"l2":"paste"}}}"#)
        XCTAssertEqual(try changed.resetting(Set(ResetBlock.allCases)), .shipped)
    }

    func testTheDefaultBlocksKeepProfilesMacrosAndWheelContent() throws {
        let c = try config(#""base":{"l2":"copy","r2":"user:copy"},"macros":{"user:copy":{"keyCodes":[55,8]}},"parameters":{"cursorSpeed":2100},"apps":{"com.x":{"base":{"l2":"paste"}}},"wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}"#)
        let reset = try c.resetting(ResetBlock.defaults)
        XCTAssertEqual(reset.base["l2"], Configuration.shipped.base["l2"])
        XCTAssertNotNil(reset.macros["user:copy"], "the user's macro stays")
        XCTAssertNotNil(reset.apps["com.x"], "the app's Profile stays")
        XCTAssertEqual(reset.wheel.count, 1, "the wheel's content stays")
        XCTAssertEqual(reset.parameters.numbers["cursorSpeed"], Configuration.shipped.parameters.numbers["cursorSpeed"])
        // Only what was chosen.
        let input = try c.resetting([.input])
        XCTAssertEqual(input.base["l2"], .copy)
        XCTAssertEqual(input.parameters.numbers["cursorSpeed"], Configuration.shipped.parameters.numbers["cursorSpeed"])
        XCTAssertNil(try c.resetting([.profiles]).apps["com.x"], "the app Profile goes (DS Control's own comes back as shipped)")
        XCTAssertTrue(try c.resetting([.wheelContent]).wheel.isEmpty)
    }

    /// A user macro still bound is never cut loose: resetting the macros alone is refused.
    func testABoundMacroRefusesItsReset() throws {
        let c = try config(#""base":{"r2":"user:copy"},"macros":{"user:copy":{"keyCodes":[55,8]}}"#)
        XCTAssertThrowsError(try c.resetting([.macros]))
        let both = try c.resetting([.macros, .keys])
        XCTAssertNil(both.macros["user:copy"])
    }

    func testAnUnknownBlockNamesTheOthers() {
        XCTAssertEqual(try ResetBlock.parse(["keys", "light"]), [.keys, .light])
        XCTAssertThrowsError(try ResetBlock.parse(["keys", "colours"])) { error in
            let problem = error as? ConfigProblem
            XCTAssertEqual(problem?.code, .unknownRef)
            XCTAssertEqual(problem?.ref, "block:colours")
            XCTAssertEqual(problem?.available, ResetBlock.allCases.map(\.rawValue))
        }
    }

    func testEveryBlockHasAName() throws {
        for block in ResetBlock.allCases { XCTAssertFalse(block.label.contains("reset.block"), block.rawValue) }
        XCTAssertEqual(ResetBlock.defaults, Set(ResetBlock.allCases).subtracting([.profiles, .macros, .wheelContent, .agent]))
        let custom = try config(#""agent":{"tier":"guide","apps":{"com.apple.Finder":"direct"},"domains":{"github.com":"direct"},"speech":true}"#)
        XCTAssertEqual(try custom.resetting([.agent]).agent, Configuration.shipped.agent)
    }

    // MARK: Ranges (supervisor's change 3)

    /// AC-SAFE adds no new range: every number a configuration takes is already bounded where it is read
    /// (`Configuration.number(_, path, range)`, key codes, delays, raw bytes). What ships still validates as it did.
    func testNoNewRangeRefusesWhatValidatedBefore() throws {
        XCTAssertNoThrow(try Configuration.validated(Data(Configuration.shippedJSON.utf8)))
        XCTAssertNoThrow(try Configuration.validated(Configuration.builtIn.encoded()))
        XCTAssertNoThrow(try Configuration.validated(Configuration.shipped.encoded()))
    }
}
