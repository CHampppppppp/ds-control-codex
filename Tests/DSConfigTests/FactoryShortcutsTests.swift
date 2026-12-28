import XCTest
@testable import DSConfig

/// FACTORY (maintainer 12-08): the important system functions have factory shortcuts. They validate with the shipped
/// table, reach every configuration that does not set the same input, step aside for a user's own overlapping combo
/// (the file still validates and is not changed), come back with 恢复默认, and `dsctl` lists them.
final class FactoryShortcutsTests: XCTestCase {
    private func read(_ body: String) throws -> Configuration {
        try Configuration.validated(Data(("{\"schemaVersion\":1" + (body.isEmpty ? "" : "," + body) + "}").utf8))
    }
    private let keyboard = Bindings.Trigger("hold:l3+r3")!, handoff = Bindings.Trigger(.seq, ["triangle"], after: ["l1"])
    private let memo = Bindings.Trigger("double:r1")!, dictation = Bindings.Trigger("double:touchpad")!

    func testTheShippedTableValidatesWithNoConflicts() throws {
        XCTAssertNoThrow(try Configuration.check(.builtIn))
        XCTAssertNoThrow(try Configuration.validated(Data(Configuration.shippedJSON.utf8)), "the seed a new install starts with")
        let shipped = Configuration.shipped
        XCTAssertEqual(shipped.triggers[keyboard], .keyboard_toggle)
        XCTAssertEqual(handoff.key, "seq:l1>triangle", "as the page names the L1 layer's △")
        XCTAssertEqual(Configuration.factoryShortcuts[handoff], .handoff)
        XCTAssertEqual(shipped.triggers[memo], .memo_record, "R1 twice: in the seed, not built in (R1 would wait for it)")
        XCTAssertNil(Configuration.builtIn.triggers[memo])
        XCTAssertEqual(Configuration.builtIn.triggers[dictation], .dictation_toggle)
        // Maintainer 2026-12-22: the seed binds the action, never a key; its keys are Doubao's own on each system.
        XCTAssertEqual(shipped.triggers[dictation], .dictation_toggle)
        XCTAssertEqual(shipped.macros["dictation_toggle"]?.keys(on: .mac)?.map(\.name), ["AltRight"])
        for c in [shipped, .builtIn, try read(#""macros":{"dictation":{"keyCodes":[61]}}"#)] {
            XCTAssertEqual(c.macros["dictation_toggle"]?.keys(on: .win)?.map(\.name), ["AltRight", "Space"])
        }
        XCTAssertEqual(Configuration.builtIn.macro["triangle"], .handoff, "L1 + △ is 多机切换's factory shortcut")
        XCTAssertEqual(shipped.macro["triangle"], .handoff)
        XCTAssertNil(Configuration.builtIn.triggers[Bindings.Trigger("chord:create+options")!], "no chord on Tab / ⇧Tab")
        // Each system function, by its factory input (the system gestures are the input block's).
        let gestures = Configuration.Input.defaultGestures
        XCTAssertEqual(gestures[Configuration.Input.wheelDefault], .system_wheel("main"), "装备栏")
        XCTAssertEqual(gestures[Configuration.Input.showAppDefault], .system_showApp, "the DS Control window")
        XCTAssertEqual(gestures[Configuration.Input.desktopDefault], .system_desktop, "手柄锁")
        // NAMES 12-09: L1 twice → 直达点击 is marked a factory shortcut, but stays the system gesture, never a trigger.
        XCTAssertEqual(gestures[Configuration.Input.webHintsDefault], .system_webHints)
        XCTAssertEqual(Configuration.factoryShortcuts[Configuration.Input.webHintsDefault], .system_webHints)
        XCTAssertNil(Configuration.factoryBuiltIn[Configuration.Input.webHintsDefault])
        XCTAssertNil(Configuration.builtIn.triggers[Configuration.Input.webHintsDefault])
        XCTAssertEqual(Configuration.builtIn.base["home"], Configuration.Action.none, "a short PS stays free to map")
    }

    func testTheyReachAConfigurationWithNoOverride() throws {
        let c = try read("")
        for (trigger, action) in Configuration.factoryBuiltIn { XCTAssertEqual(c.triggers[trigger], action, trigger.key) }
        let older = try read(#""triggers":{"chord:r1+circle":"media_play"}"#)
        XCTAssertEqual(older.triggers[keyboard], .keyboard_toggle, "a file written before they existed gets them")
        XCTAssertEqual(older.apps[Configuration.selfApp]?.triggers[keyboard], .keyboard_toggle, "and its Profiles inherit them")
    }

    func testTheUsersOwnBindingOnTheSameInputWins() throws {
        let c = try read(#""triggers":{"hold:l3+r3":"media_play","double:r1":"none"}"#)
        XCTAssertEqual(c.triggers[keyboard], .media_play)
        XCTAssertEqual(c.triggers[memo], Configuration.Action.none, "a default turned off stays off")
        XCTAssertEqual(c.macro["triangle"], .handoff)
    }

    func testAnOverlappingCombosMakesTheDefaultStepAside() throws {
        // The user's hold of both sticks and more: the same input as the default by the conflict rule.
        let c = try read(#""triggers":{"hold:l3+r3+cross":"media_play"}"#)
        XCTAssertNil(c.triggers[keyboard], "the default gives way; the file still validates")
        XCTAssertEqual(c.triggers[Bindings.Trigger("hold:l3+r3+cross")!], .media_play)
        XCTAssertEqual(c.triggers[dictation], .dictation_toggle, "the others stay")
        // A clash in one app's Profile: only that app loses it.
        let app = try read(#""apps":{"com.example.game":{"triggers":{"hold:l3+r3+cross":"media_play"}}}"#)
        XCTAssertEqual(app.triggers[keyboard], .keyboard_toggle)
        XCTAssertNil(app.apps["com.example.game"]?.triggers[keyboard])
        XCTAssertEqual(app.apps[Configuration.selfApp]?.triggers[keyboard], .keyboard_toggle)
    }

    func testR3OnlyInAGroupHeldTogether() throws {
        XCTAssertNoThrow(try read(#""triggers":{"hold:l3+r3":"media_play"}"#))
        for written in ["tap:r3", "chord:l3+r3", "double:r3"] {
            XCTAssertThrowsError(try read("\"triggers\":{\"\(written)\":\"media_play\"}"), written)
        }
    }

    func testResetToDefaultsBringsThemBack() throws {
        let c = try read(#""triggers":{"hold:l3+r3":"none","double:r1":"media_play"},"macro":{"triangle":"none"}"#)
        let reset = try c.resetting([.keys])
        XCTAssertEqual(reset.triggers[keyboard], .keyboard_toggle)
        XCTAssertEqual(reset.macro["triangle"], .handoff)
        XCTAssertEqual(reset.triggers[memo], .memo_record)
    }

    /// An update adds L1 + R1 → AIDA only where R1 twice is in use and nothing says otherwise.
    func testWhichOlderConfigurationsGetAida() throws {
        let chord = Bindings.Trigger("chord:l1+r1")!, twice = #""double:r1":"memo_record""#
        let given = try XCTUnwrap(read("\"triggers\":{\(twice)},\"apps\":{\"com.example.app\":{\"base\":{\"cross\":\"copy\"}}}").addingAidaShortcut())
        XCTAssertEqual(given.triggers[chord], .aida_toggle)
        XCTAssertEqual(given.triggers[memo], .memo_record)
        XCTAssertEqual(given.apps["com.example.app"]?.triggers[chord], .aida_toggle, "the apps inherit it")
        for (body, why) in [("", "R1 would begin to wait"), (#""double:r1":"none""#, "R1 twice is off"), (twice + #","chord:l1+r1":"copy""#, "the user's own"),
                            (twice + #","chord:l1+r1":"none""#, "turned off"), (twice + #","chord:l1+r1+cross":"copy""#, "it would clash"),
                            (twice + #","chord:create+cross":"aida_toggle""#, "AIDA has a key")] {
            XCTAssertNil(try read("\"triggers\":{\(body)}").addingAidaShortcut(), why)
        }
        var deleted = try read("\"triggers\":{\(twice)}")
        XCTAssertNil(deleted.addingAidaShortcut(past: [["triggers": ["chord:l1+r1": "aida_toggle"]]]), "had it, and took it away")
        deleted.trash[chord.key] = .init(action: .aida_toggle)
        XCTAssertNil(deleted.addingAidaShortcut())
    }

    func testDsctlListsThem() throws {
        let lab = CLILab(try read(""))
        let l3 = lab.dsctl("key l3").text
        XCTAssertTrue(l3.contains("hold l3+r3") && l3.contains("keyboard-toggle · factory default"), l3)
        let triangle = lab.dsctl("key triangle").text
        XCTAssertTrue(triangle.contains("hop · factory default"), triangle)
        let r1 = CLILab(Configuration.shipped).dsctl("key r1").text
        XCTAssertTrue(r1.contains("snap-memo · factory default"), "the seeded one too: " + r1)
        XCTAssertFalse(lab.dsctl("key l3").text.contains("middle-click · factory"), "a plain key is not one")
        let changed = CLILab(try read(#""triggers":{"hold:l3+r3":"media_play"}"#)).dsctl("key l3").text
        XCTAssertFalse(changed.contains("factory default"), "the user's own is not marked: " + changed)
    }
}
