import XCTest
@testable import DSConfig
@testable import DSTesting

/// R1: one input pattern, at most one effect. Many patterns may share an effect.
final class BindingsTests: XCTestCase {
    private func conflict(_ body: String) -> String? {
        do { _ = try Configuration.validated(Data(("{\"schemaVersion\":1," + body + "}").utf8)); return nil }
        catch { return Configuration.fieldErrors(error).map { $0["message"]! }.joined() }
    }

    func testDefaultsAndPersonalConfigHaveNoConflict() {
        XCTAssertTrue(Bindings.conflicts(Configuration.builtIn.bindings).isEmpty)
        XCTAssertNil(conflict(#""base":{"r2":"mouse_left"},"parameters":{"cursorSpeed":1440,"touchpadSensitivity":0.315}"#))
    }

    func testSameEffectOnManyInputsIsAllowed() {
        XCTAssertNil(conflict(#""base":{"square":"copy","l2":"copy"},"macro":{"cross":"copy"},"triggers":{"hold:triangle":"copy","double:circle":"copy"}"#))
    }

    func testEachOverlapKindIsRejectedNamingBothSides() {
        let cases: [(String, [String])] = [
            (#""triggers":{"hold:options":"copy"}"#, [L10n.t("app.bindings.conflict.duplicate.error", ["side": "「长按 Options」"])]),             // same trigger in two sections
            (#""triggers":{"chord:circle+cross+triangle":"copy","chord:cross+circle":"cut"}"#, ["✕+○", "✕+○+△"]),  // chord inside a chord
            (#""triggers":{"chord:r2+r3+cross":"copy"}"#, [L10n.t("app.config.bindings.triggers.fixedKeys.error")]),                                // L2, R2, R3 keep their fixed jobs
            (#""triggers":{"hold:r1":"copy"}"#, ["内置"]),                                             // reserved hold
            (#""triggers":{"hold:home":"copy"}"#, ["长按 PS", "按住 PS 0.6 秒", L10n.t("app.bindings.systemGesture.name")]),              // TSK-INPUT: summoning the app
            (#""triggers":{"seq:home>cross":"copy"}"#, ["前置键 PS", L10n.t("app.bindings.systemGesture.name")]),                     // a PS prefix would give up that hold
            (#""triggers":{"hold:touchpad":"copy"}"#, [L10n.t("app.bindings.conflict.duplicate.error", ["side": "「长按 触控板」"])]),                    // the same touchpad region
            (#""triggers":{"seq:cross>circle":"copy","hold:cross":"cut"}"#, ["前置键 ✕", "长按 ✕"]),     // a prefix gives up its long-press
            (#""triggers":{"seq:r1>cross":"copy"}"#, ["内置"]),                                         // R1's long-press is the app switcher
            (#""triggers":{"seq:l2+cross>up":"copy","chord:cross+l2":"cut"}"#, [L10n.t("app.config.bindings.triggers.fixedKeys.error")]),           // L2 only as a prefix
            (#""triggers":{"combo:up":"copy","seq:l1+l2>up":"cut"}"#, [L10n.t("app.config.bindings.triggers.duplicate.error")]),                  // older spelling of the same combo
        ]
        for (body, names) in cases {
            guard let message = conflict(body) else { XCTFail("accepted: \(body)"); continue }
            for name in names { XCTAssertTrue(message.contains(name), "\(body) → \(message)") }
        }
    }

    func testTimingSeparatedGesturesAndCombosDoNotConflict() {
        XCTAssertNil(conflict(#""triggers":{"hold:cross":"copy","double:cross":"cut","chord:circle+cross":"paste"}"#))
        XCTAssertNil(conflict(#""triggers":{"seq:l1+l2>up,up":"copy","seq:l1+l2>up,up,down":"cut"}"#))  // shorter runs match only on release
        XCTAssertNil(conflict(#""triggers":{"chord:cross+l1":"copy","seq:cross>circle":"cut","chord:circle+cross":"paste"}"#))  // together vs one after another
        XCTAssertNotNil(conflict(#""triggers":{"seq:l1+l2>l1,up":"copy"}"#))                         // a prefix key is not a step
        XCTAssertNotNil(conflict(#""triggers":{"seq:l1>up":"copy"}"#))                               // L1 then a key is macro.up
        XCTAssertNotNil(conflict(#""triggers":{"chord:touchpad+cross":"copy"}"#))                   // malformed triggers rejected
        XCTAssertNil(conflict(#""triggers":{"tap:touchpadLeft":"copy","tap:touchpadQ2":"cut"}"#))   // design 13: the smaller region overrides
    }

    func testAppLayerIsAThinDiffCheckedAgainstGlobal() throws {
        let value = ConfigFixture.value(#""base":{"square":"copy"},"apps":{"com.apple.dt.Xcode":{"base":{"r2":"cmd_tab"},"parameters":{"cursorSpeed":900}}}"#)
        let xcode = value.effective(for: "com.apple.dt.Xcode")
        XCTAssertEqual(xcode.base["square"], .copy)            // follows Global
        XCTAssertEqual(xcode.base["r2"], .cmd_tab)
        XCTAssertEqual(xcode.parameters.cursorSpeed, 900)
        XCTAssertEqual(value.effective(for: "other"), value.effective(for: nil))
        let apps = value.object(differencesOnly: true)["apps"] as! [String: [String: Any]]
        XCTAssertEqual(Set(apps["com.apple.dt.Xcode"]!.keys), ["base", "parameters"])
        XCTAssertEqual(try Configuration.validated(value.encoded()), value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly: true)), value)
        // Lock and idle stay Global only; a conflict that appears only after overlay names the app.
        XCTAssertNotNil(conflict(#""apps":{"x":{"parameters":{"idleSleepMinutes":5}}}"#))
        let message = conflict(#""triggers":{"seq:cross>circle":"copy"},"apps":{"com.x":{"triggers":{"hold:cross":"cut"}}}"#)
        XCTAssertTrue(message?.contains("com.x") == true, message ?? "accepted")
    }

    func testDictationHoldOnlyGoesWhereItsReleaseIsSeen() {
        for (body,ok) in [("\"base\":{\"square\":\"dictation\"}",true),("\"macro\":{\"cross\":\"dictation\"}",true),
                          ("\"base\":{\"l1\":\"dictation\"}",false),("\"base\":{\"touchpad\":\"dictation\"}",false)] {
            XCTAssertEqual(ConfigFixture.resolve("{\"schemaVersion\":1,"+body+"}").diagnostics.isEmpty,ok,body)
        }
    }
    /// Design 13: resetting brings Global back and leaves app layers, user macros and the trash alone.
    func testResettingGlobalKeepsAppLayersAndUserMacros() throws {
        let value = ConfigFixture.value(#""base":{"square":"copy"},"macros":{"user:hi":{"keyCodes":[4],"mode":"tap"}},"apps":{"com.x":{"base":{"cross":"user:hi"}}}"#)
        let reset = try value.resettingGlobal()
        XCTAssertEqual(reset.base, Configuration.builtIn.base)
        XCTAssertEqual(reset.effective(for: "com.x").base["cross"], Configuration.Action(rawValue: "user:hi"))
        XCTAssertEqual(reset.effective(for: "com.x").base["square"], Configuration.builtIn.base["square"])
        XCTAssertEqual(try Configuration.shipped.resettingGlobal(), .shipped)
    }
    /// C 块验收: a new install starts from the shipped Global; a macro deleted from it stays deleted once saved.
    func testShippedGlobalIsTheDefaultAndItsMacrosCanBeDeleted() throws {
        let shipped = Configuration.shipped, github = Configuration.Action(rawValue: "user:打开 GitHub 页面")!
        XCTAssertNotEqual(shipped, .builtIn)
        XCTAssertEqual(shipped.triggers[Bindings.Trigger("double:r1")!], Configuration.Action(rawValue: "memo_record"))
        XCTAssertEqual(shipped.sequences[github.rawValue], [.open("github.com")])
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        XCTAssertEqual(Configuration.resolve(arguments: [], home: home).configuration, shipped)
        var object = shipped.object()
        var macros = object["macros"] as! [String: Any]; macros[github.rawValue] = nil; object["macros"] = macros
        var triggers = object["triggers"] as! [String: Any]
        for (key, value) in triggers where value as? String == github.rawValue { triggers[key] = "none" }
        object["triggers"] = triggers
        let deleted = try Configuration.validated(JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(try Configuration.validated(deleted.encoded(differencesOnly: true)).sequences[github.rawValue])
    }
    /// Design 13: the toggle has its own key; older files sent the hold key for both.
    func testDictationToggleHasItsOwnKeyAndOldFilesKeepTheirs() {
        XCTAssertEqual(Configuration.builtIn.macros["dictation_toggle"]?.mode, .tap)
        let old = ConfigFixture.value(#""macros":{"dictation":{"keyCodes":[96],"mode":"hold"}}"#)
        XCTAssertEqual(old.macros["dictation_toggle"]?.keys(on: .mac)?.map(\.macCode), [96])
        XCTAssertEqual(old.macros["dictation_toggle"]?.keys(on: .win), Configuration.builtIn.macros["dictation_toggle"]?.keys(on: .win), "those files are a Mac's")
        XCTAssertNil(old.plan(of: .dictation_toggle), "the toggle is never sent as a plain key")
    }
    func testTrashAndEditTimesStayOutsideTheCheckAndRoundTrip() throws {
        let value = ConfigFixture.value(#""triggers":{"hold:cross":"copy"},"trash":{"hold:cross":{"action":"cut","apps":{"com.x":"paste"}}}"#)
        XCTAssertEqual(value.trash["hold:cross"], .init(action: .cut, apps: ["com.x": .paste]))   // the same input in trash is no conflict
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly: true)), value)
        XCTAssertNotNil(conflict(#""trash":{"hold:nothing":{"action":"copy"}}"#))
        XCTAssertNotNil(conflict(#""trash":{"hold:cross":{"action":"binding:9"}}"#))
        // Edit times only order the page's cards: they round-trip, stay Global, and must be whole seconds.
        let edited = ConfigFixture.value(#""editedAt":{"base.cross":1794805000,"triggers.hold:cross":1794805100}"#)
        XCTAssertEqual(edited.editedAt["base.cross"], 1794805000)
        XCTAssertEqual(try Configuration.validated(edited.encoded(differencesOnly: true)), edited)
        XCTAssertNotNil(conflict(#""editedAt":{"base.cross":1.5}"#))
        XCTAssertNotNil(conflict(#""apps":{"com.x":{"editedAt":{"base.cross":1}}}"#))
    }
}

/// TSK-INPUT R3/R5: PS keeps a short press only, and the built-in hold is listed with the other locked gestures.
final class AppHoldConfigurationTests: XCTestCase {
    func testPSCannotHoldADownAndTheLockedGestureIsListed() {
        let r = ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"home":"dictation"}}"#)
        XCTAssertTrue(r.diagnostics.joined().contains("base.home"), r.diagnostics.joined())
        XCTAssertNil(Configuration.catalog["holdUnsupportedSlots"].flatMap { ($0 as? [String: [String]])?["base"]?.contains("home") == true ? nil : "missing" })
        // CFG-INPUT: PS's hold is a system gesture now, listed with the others and bound in `input.gestures`.
        let gestures = Configuration.catalog["systemGestures"] as? [[String: Any]] ?? []
        XCTAssertEqual(gestures.first { $0["action"] as? String == "system_showApp" }?["default"] as? String, "hold:home@0.6")
    }
}

/// TSK-VIMIUM R7: a double L1 is the web selection layer's, everywhere; the maintainer's own combos still fit around it.
final class WebHintsBindingTests: XCTestCase {
    private func conflict(_ body: String) -> String? {
        do { _ = try Configuration.validated(Data(("{\"schemaVersion\":1," + body + "}").utf8)); return nil }
        catch { return Configuration.fieldErrors(error).map { $0["message"]! }.joined() }
    }

    func testTheDoubleTapIsReserved() {
        guard let message = conflict(#""triggers":{"double:l1":"copy"}"#) else { return XCTFail("accepted") }
        XCTAssertTrue(message.contains(L10n.t("app.bindings.conflict.sideFrom.name", ["label": "双击 L1", "path": L10n.t("app.bindings.systemGesture.name")])), message)   // CFG-INPUT: a system gesture now
    }

    func testTheMaintainersCombosAndShippedDefaultsDoNotConflict() {
        XCTAssertTrue(Bindings.conflicts(Configuration.builtIn.bindings).isEmpty)
        XCTAssertNil(conflict(#""base":{"home":"copy"},"triggers":{"chord:r1+circle":"copy","chord:r1+square":"cut","double:r1":"memo_record","double:touchpad":"paste","seq:l1+l2>right,left,right,left":"copy"}"#))
    }

    func testTheLockedGestureIsListedForTheCombosPanel() {
        let gestures = Configuration.catalog["systemGestures"] as? [[String: Any]] ?? []
        let web = gestures.first { $0["action"] as? String == "system_webHints" }
        XCTAssertEqual(web?["default"] as? String, "double:l1")
        // NAMES 12-09: 直达点击 works in every app now, so its hint no longer asks for Chrome.
        XCTAssertEqual(web?["default"] as? String, Configuration.Input.webHintsDefault.key)
        XCTAssertFalse((web?["description"] as? String ?? "Chrome").contains("Chrome"))
    }
}
