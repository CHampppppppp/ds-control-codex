import XCTest
@testable import DSConfig

/// AC-COVER B4: trigger effects and uses in `dsctl` — the zones and bytes an effect sends, a change by a word, what a
/// write says, refusals with the way on, `--file` in and `export` out, and `try trigger`, which puts a draft on the
/// triggers for a few seconds and saves nothing. The configuration is `CLICuesTests.start` (`my-wall`: R2, feedback
/// 4/5, played by the confirm use).
final class CLITriggerEffectsTests: XCTestCase {
    func lab() throws -> CLILab { try CLICuesTests.lab() }

    /// Audit 11-30: raw bytes that a named type sends are saved as that type; bytes no type sends stay raw and are shown.
    func testRawBytesAreSavedByWhatTheyDo() throws {
        let lab = try lab()
        let wall = lab.dsctl("trigger effect add w raw bytes 25 48 00 07 00 00 00 00 00 00 00")
        XCTAssertEqual(wall.code, "OK", wall.text)
        XCTAssertTrue(wall.text.contains("Those bytes are weapon · start 3 · end 6 · strength 8: saved that way"), wall.text)
        XCTAssertEqual(lab.current.triggerEffects.library["w"]?.effect, .weapon(start: 3, end: 6, strength: 8))
        // Every shape a named type can make reads back as itself.
        for effect in CLITriggerEffects.starting.values where effect.type != "raw" && effect.type != "forceCurve" && effect.type != "vibrationCurve" {
            let back = try XCTUnwrap(CLITriggerEffects.named(effect.bytes()), effect.type)
            XCTAssertEqual(back.bytes(), effect.bytes(), effect.type)
        }
        XCTAssertEqual(CLITriggerEffects.named([0x00] + Array(repeating: 0, count: 10)), .off)

        let odd = lab.dsctl("trigger effect add odd raw bytes 21 08 00 07 00 00 00 00 00 00 00")
        XCTAssertTrue(odd.text.contains("No named effect sends those bytes: kept as raw"), odd.text)
        let shown = lab.dsctl("trigger effect odd")
        XCTAssertTrue(shown.lines.contains("  Bytes sent: 21 08 00 07 00 00 00 00 00 00 00"), shown.text)
    }

    func testAnEffectShowsItsZonesBytesAndUsers() throws {
        let lab = try lab()
        let list = lab.dsctl("trigger effects wall")
        XCTAssertEqual(list.code, "OK", list.text)
        XCTAssertTrue(list.text.contains("my-wall               R2 · feedback · position 4 · strength 5 · 1 use"), list.text)
        XCTAssertTrue(list.text.contains("confirm-wall          built in · weapon · start 3 · end 6 · strength 8 · 2 uses"), list.text)

        let own = lab.dsctl("trigger effect my-wall")
        for line in ["my-wall: feedback · position 4 · strength 5", "  Made for R2",
                     "  Resistance per zone (0 top → 9 bottom, 0–8): 0 0 0 0 5 5 5 5 5 5",
                     "  Played by: use press-confirm"] {
            XCTAssertTrue(own.lines.contains(line), "\(line)\n\(own.text)")
        }
        // A named effect is written and shown by what it does; the bytes are only in --json (audit 11-30).
        XCTAssertFalse(own.text.contains("Bytes sent"), own.text)
        XCTAssertEqual(lab.dsctl("trigger effect my-wall").data["bytes"] as? String, "21 f0 03 00 40 92 24 00 00 00 00")
        let preset = lab.dsctl("trigger effect confirm-wall")
        XCTAssertTrue(preset.lines.contains("  Acts from zone 3 to 6"), preset.text)
        XCTAssertTrue(preset.text.contains("Copy it: dsctl trigger effect add my-confirm-wall --like confirm-wall"), preset.text)
        XCTAssertTrue(lab.dsctl("trigger effect off").lines.contains("  No resistance in any zone"))

        let uses = lab.dsctl("trigger uses")
        XCTAssertTrue(uses.text.contains("my-wall (default confirm-wall)"), uses.text)
        XCTAssertEqual(lab.dsctl("trigger effect my-wal").code, "NO_EFFECT")
    }

    func testWritesSayWhatMoved() throws {
        let lab = try lab()
        let made = lab.dsctl("trigger effect add stiff weapon start 2 end 5 strength 7 for L2 --name Stiff")
        XCTAssertEqual(made.code, "OK", made.text)
        XCTAssertTrue(made.text.contains("trigger effect stiff made: weapon · start 2 · end 5 · strength 7 · for L2 · “Stiff”"), made.text)
        let entry = try XCTUnwrap(lab.current.triggerEffects.library["stiff"])
        XCTAssertEqual(entry.trigger, "L2")
        XCTAssertEqual(entry.label, "Stiff")

        XCTAssertTrue(lab.dsctl("trigger effect set my-wall strength 7").text.contains("trigger effect my-wall: strength 5 → 7"))
        XCTAssertTrue(lab.dsctl("trigger effect change my-wall softer").text.contains("trigger effect my-wall: strength 7 → 6"))
        XCTAssertTrue(lab.dsctl("trigger effect change my-wall earlier").text.contains("trigger effect my-wall: position 4 → 3"))
        let side = lab.dsctl("trigger effect set my-wall for both")
        XCTAssertTrue(side.text.contains("trigger effect my-wall for: R2 → both"), side.text)

        let copy = lab.dsctl("trigger effect add wall-copy --like confirm-wall")
        XCTAssertTrue(copy.text.contains("trigger effect wall-copy made: weapon · start 3 · end 6 · strength 8"), copy.text)
        let curve = lab.dsctl("trigger effect add ramp force-curve points 0:0 5:4 10:8")
        XCTAssertEqual(curve.code, "OK", curve.text)
        XCTAssertTrue(curve.text.contains("force-curve · points 0:0 5:4 10:8"), curve.text)
    }

    func testEffectWritesAreRefusedWithTheWayOn() throws {
        let lab = try lab()
        let builtIn = lab.dsctl("trigger effect set confirm-wall strength 7")
        XCTAssertEqual(builtIn.code, "BUILT_IN")
        XCTAssertTrue(builtIn.text.contains("dsctl trigger effect add my-confirm-wall --like confirm-wall"), builtIn.text)
        let far = lab.dsctl("trigger effect add x feedback position 12")
        XCTAssertEqual(far.code, "INVALID")
        XCTAssertTrue(far.text.contains("position: Must be a whole number from 0 to 9"), far.text)
        XCTAssertEqual(lab.dsctl("trigger effect add x wobble").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("trigger effect add my-wall feedback").code, "TAKEN")
        XCTAssertEqual(lab.dsctl("trigger effect set my-wall type slope").code, "BAD_PART")
        XCTAssertEqual(lab.dsctl("trigger effect change my-wall sideways").code, "BAD_VALUE")
        let inUse = lab.dsctl("trigger effect remove my-wall")
        XCTAssertEqual(inUse.code, "IN_USE")
        XCTAssertTrue(inUse.text.contains("my-wall is in use: use press-confirm"), inUse.text)
        let typo = lab.dsctl("trigger use press-confirmm my-wall")
        XCTAssertEqual(typo.code, "NO_USE")
        XCTAssertTrue(typo.text.contains("Did you mean: press-confirm?"), typo.text)
        XCTAssertEqual(lab.dsctl("trigger use press-confirm my-wall").code, "UNCHANGED")
        XCTAssertEqual(lab.writes, 0)
    }

    func testRenameTakesItsUsesAlongAndRemoveWaitsForThem() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("trigger rest r2 my-wall").code, "OK")
        let renamed = lab.dsctl("trigger effect rename my-wall hard-wall")
        XCTAssertEqual(renamed.code, "OK", renamed.text)
        XCTAssertTrue(renamed.text.contains("trigger effect my-wall renamed hard-wall"), renamed.text)
        XCTAssertTrue(renamed.text.contains("trigger use press-confirm: my-wall → hard-wall"), renamed.text)
        XCTAssertEqual(lab.current.triggerUses[use: "press-confirm"], "hard-wall")
        XCTAssertEqual(lab.current.triggerEffects.global.r2, "hard-wall", "where it rests follows too")

        XCTAssertEqual(lab.dsctl("trigger use press-confirm default").code, "OK")
        XCTAssertEqual(lab.current.triggerUses[use: "press-confirm"], "confirm-wall")
        XCTAssertEqual(lab.dsctl("trigger rest r2 unset").code, "OK")
        let removed = lab.dsctl("trigger effect remove hard-wall")
        XCTAssertEqual(removed.code, "OK", removed.text)
        XCTAssertTrue(lab.current.triggerEffects.library.isEmpty)
    }

    func testAnEffectGoesOutAndComesBackAsAFile() throws {
        let lab = try lab()
        let export = lab.dsctl("trigger effect export my-wall")
        XCTAssertEqual(export.code, "OK")
        let added = lab.dsctl("trigger effect add wall-two --file wall.json", lines: export.lines)
        XCTAssertEqual(added.code, "OK", added.text)
        XCTAssertEqual(lab.current.triggerEffects.library["wall-two"], lab.current.triggerEffects.library["my-wall"])
        let bare = lab.dsctl("trigger effect add bare --file e.json", lines: [#"{"type": "feedback", "position": 1, "strength": 2}"#])
        XCTAssertEqual(bare.code, "OK", "a bare effect is taken too: \(bare.text)")
        XCTAssertEqual(lab.current.triggerEffects.library["bare"]?.trigger, "both")
    }

    func testTryTriggerPutsTheDraftOnForAWhileAndSavesNothing() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("try trigger my-wall").code, "NEEDS_APP")
        let trier = CLICuesTests.Trier(lab)

        let tried = trier.dsctl("try trigger my-wall change firmer --for 2s")
        XCTAssertEqual(tried.code, "OK", tried.text)
        let last = try XCTUnwrap(trier.triggers.last)
        XCTAssertEqual(last.sides, ["R2"], "the side it is made for")
        XCTAssertEqual(last.seconds, 2)
        XCTAssertEqual(last.effect.json["strength"] as? Int, 6, "the draft is what is sent")
        XCTAssertTrue(tried.text.contains("trigger effect my-wall: strength 5 → 6"), tried.text)
        XCTAssertTrue(tried.text.contains("Not saved. To keep it: dsctl trigger effect change my-wall firmer"), tried.text)

        let preset = trier.dsctl("try trigger confirm-wall l2")
        XCTAssertEqual(preset.code, "OK", preset.text)
        XCTAssertEqual(trier.triggers.last?.sides, ["L2"])
        XCTAssertEqual(trier.triggers.last?.seconds, 8)
        XCTAssertTrue(preset.text.contains("Copy it: dsctl trigger effect add my-confirm-wall --like confirm-wall"), preset.text)
        XCTAssertEqual(preset.data["side"] as? String, "l2")
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: trier.dsctl("try trigger confirm-wall").json), "no empty value in the reply")

        XCTAssertEqual(trier.dsctl("try trigger my-wall --for 60s").code, "BAD_VALUE")
        trier.plays = false
        XCTAssertEqual(trier.dsctl("try trigger my-wall").code, "NOT_PLAYED")
        XCTAssertEqual(lab.writes, 0)
        XCTAssertEqual(lab.current.triggerEffects.library["my-wall"]?.effect.json["strength"] as? Int, 5)
    }
}
