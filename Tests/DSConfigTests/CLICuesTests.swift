import XCTest
@testable import DSConfig

/// AC-COVER B4: the voice-coil cues, materials and events in `dsctl` — every control point, a change by a word, what
/// a write says (only what moved), refusals with the way on, `--file` in and `export` out, and `try`, which plays a
/// draft and saves nothing.
final class CLICuesTests: XCTestCase {
    /// One own cue (`my-tap`: an envelope and a wood hit) that `wheel-pick` plays; one own trigger effect (`my-wall`, R2)
    /// that the confirm use plays.
    static let start = """
    {"schemaVersion": 1,
     "haptics": {"cues": {"my-tap": {"layers": [
                    {"envelope": {"amp": [{"t": 0, "v": 0}, {"t": 0.003, "v": 1}, {"t": 0.12, "v": 0, "bend": 3}],
                                  "freq": [{"t": 0, "hz": 170}, {"t": 0.12, "hz": 110}]}},
                    {"hits": [{"kind": "impact", "material": "wood", "amp": 0.5, "pan": 0}]}]}},
                 "events": {"wheel-pick": {"cue": "my-tap"}}},
     "triggerEffects": {"library": {"my-wall": {"trigger": "R2", "effect": {"type": "feedback", "position": 4, "strength": 5}}}},
     "triggerUses": {"press-confirm": "my-wall"}}
    """
    static func lab() throws -> CLILab { CLILab(try Configuration.validated(Data(start.utf8))) }

    // MARK: Reads

    func testACueShowsEveryPointAndWhoPlaysIt() throws {
        let lab = try Self.lab()
        let list = lab.dsctl("cues")
        XCTAssertEqual(list.code, "OK", list.text)
        XCTAssertTrue(list.text.contains("Cues: 1 of yours, \(ConfigNames.shipped.coilCues.count) built in"), list.text)
        XCTAssertTrue(list.lines.contains { $0.contains("my-tap") && $0.contains("2 layers: envelope, hits · 120ms · peak 1 · 110–170Hz · 1 use") }, list.text)

        let cue = lab.dsctl("cue my-tap")
        XCTAssertEqual(cue.code, "OK", cue.text)
        for line in ["my-tap: 2 layers: envelope, hits · 120ms · peak 1 · 110–170Hz", "  Played by: event wheel-pick",
                     "  amp (time:level[:bend])  0ms:0 3ms:1 120ms:0:3", "  freq (time:Hz)  0ms:170 120ms:110",
                     "  1  impact wood · level 0.5 · pan 0", "Feel it: dsctl try cue my-tap"] {
            XCTAssertTrue(cue.lines.contains(line), "\(line)\n\(cue.text)")
        }

        let builtIn = lab.dsctl("cue tick")
        XCTAssertEqual(builtIn.code, "OK")
        XCTAssertTrue(builtIn.text.contains("Copy it: dsctl cue add my-tick --like tick"), builtIn.text)

        XCTAssertEqual(lab.dsctl("cue confirm-wall").code, "TRIGGER_ONLY", "a trigger preset is pointed to its own command")
        let missing = lab.dsctl("cue my-tapp")
        XCTAssertEqual(missing.code, "NO_CUE")
        XCTAssertTrue(missing.text.contains("Did you mean: my-tap?"), missing.text)
    }

    // MARK: Writes

    func testSetAndChangeSayOnlyWhatMoved() throws {
        let lab = try Self.lab()
        let noise = lab.dsctl("cue set my-tap noise 0.2 --layer 1")
        XCTAssertEqual(noise.code, "OK", noise.text)
        XCTAssertTrue(noise.text.contains("cue my-tap: noise 0 → 0.2"), "the label once, a missing noise as 0: \(noise.text)")
        XCTAssertEqual(lab.current.haptics.cues["my-tap"]?.layers.count, 2)

        let softer = lab.dsctl("cue change my-tap softer")
        XCTAssertEqual(softer.code, "OK", softer.text)
        XCTAssertTrue(softer.text.contains("cue my-tap: peak 1 → 0.8"), softer.text)

        let longer = lab.dsctl("cue change my-tap longer")
        XCTAssertTrue(longer.text.contains("cue my-tap: length 120ms → 150ms"), longer.text)

        let made = lab.dsctl("cue add knock --like tick")
        XCTAssertEqual(made.code, "OK", made.text)
        XCTAssertTrue(made.text.contains("cue knock made: 1 layer: hits"), made.text)
        XCTAssertTrue(made.text.contains("Nothing plays knock yet"), made.text)
        XCTAssertNotNil(lab.current.haptics.cues["knock"])
    }

    func testCueWritesAreRefusedWithTheWayOn() throws {
        let lab = try Self.lab()
        let builtIn = lab.dsctl("cue set tick amp 0:0 4:1")
        XCTAssertEqual(builtIn.code, "BUILT_IN")
        XCTAssertTrue(builtIn.text.contains("dsctl cue add my-tick --like tick"), builtIn.text)
        let long = lab.dsctl("cue set my-tap amp 0:0 5000:1 --layer 1")
        XCTAssertEqual(long.code, "INVALID")
        XCTAssertTrue(long.text.contains("amp: must be from 0ms to 3000ms"), "said in the unit it is written in: \(long.text)")
        let high = lab.dsctl("cue set my-tap freq 0:5000 --layer 1")
        XCTAssertEqual(high.code, "INVALID")
        XCTAssertTrue(high.text.contains("layer 1 envelope.freq[0].hz"), "layers counted from 1: \(high.text)")
        XCTAssertEqual(lab.dsctl("cue add Bad_Name").code, "BAD_NAME")
        XCTAssertEqual(lab.dsctl("cue add my-tap").code, "TAKEN")
        XCTAssertEqual(lab.dsctl("cue change my-tap sideways").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("cue add t --like tick --file x.json", lines: ["{}"]).code, "USAGE", "one way to make a cue")
        XCTAssertEqual(lab.writes, 0)
    }

    func testRenameTakesItsUsersAlongAndRemoveWaitsForThem() throws {
        let lab = try Self.lab()
        let inUse = lab.dsctl("cue remove my-tap")
        XCTAssertEqual(inUse.code, "IN_USE")
        XCTAssertTrue(inUse.text.contains("my-tap is in use: event wheel-pick"), inUse.text)

        let renamed = lab.dsctl("cue rename my-tap my-knock")
        XCTAssertEqual(renamed.code, "OK", renamed.text)
        XCTAssertTrue(renamed.text.contains("cue my-tap renamed my-knock"), renamed.text)
        XCTAssertTrue(renamed.text.contains("event wheel-pick: my-tap → my-knock"), renamed.text)
        XCTAssertNil(lab.current.haptics.cues["my-tap"])
        XCTAssertEqual(lab.current.haptics.events["wheel-pick"]?.cue, "my-knock")

        XCTAssertEqual(lab.dsctl("event set wheel-pick unset").code, "OK")
        let removed = lab.dsctl("cue remove my-knock")
        XCTAssertEqual(removed.code, "OK", removed.text)
        XCTAssertTrue(lab.current.haptics.cues.isEmpty)
    }

    func testACueGoesOutAndComesBackAsAFile() throws {
        let lab = try Self.lab()
        let export = lab.dsctl("cue export my-tap")
        XCTAssertEqual(export.code, "OK")
        XCTAssertTrue(export.text.hasPrefix("{"), export.text)
        let added = lab.dsctl("cue add copy --file my-tap.json", lines: export.lines)
        XCTAssertEqual(added.code, "OK", added.text)
        XCTAssertEqual(lab.current.haptics.cues["copy"]?.layers, lab.current.haptics.cues["my-tap"]?.layers)

        // A built-in cue's numbers come out in their shortest form and read back the same.
        let tick = lab.dsctl("cue export tick")
        XCTAssertTrue(tick.text.contains("\"amp\" : 0.55,"), tick.text)
        XCTAssertEqual(lab.dsctl("cue add tick-copy --file tick.json", lines: tick.lines).code, "OK")

        XCTAssertEqual(lab.dsctl("cue add broken --file b.json", lines: ["{\"layers\": ["]).code, "FILE")
        let inApply = lab.dsctl("apply changes.txt", lines: ["cue add t5 --file my-tap.json"])
        XCTAssertNotEqual(inApply.code, "OK")
        XCTAssertTrue(inApply.text.contains("--file can't be used inside apply"), inApply.text)
    }

    // MARK: Materials

    func testMaterialsAreReadWrittenAndPutBack() throws {
        let lab = try Self.lab()
        XCTAssertTrue(lab.dsctl("materials").text.contains("wood"))
        let set = lab.dsctl("material set wood decay 40 noise 0.2")
        XCTAssertEqual(set.code, "OK", set.text)
        XCTAssertTrue(set.text.contains("material wood: decay 18ms → 40ms · noise 0.35 → 0.2"), set.text)
        XCTAssertEqual(lab.current.haptics.materials["wood"]?.decay ?? 0, 0.04, accuracy: 1e-9)

        let back = lab.dsctl("material remove wood")
        XCTAssertEqual(back.code, "OK", back.text)
        XCTAssertNil(lab.current.haptics.materials["wood"], "a built-in material as shipped is not written")
        XCTAssertEqual(lab.dsctl("material remove wood").code, "UNCHANGED")

        let short = lab.dsctl("material set wood decay 0.1")
        XCTAssertEqual(short.code, "INVALID")
        XCTAssertTrue(short.text.contains("decay: must be from 0.5ms to 2000ms"), short.text)
        XCTAssertEqual(lab.dsctl("material set wood colour 3").code, "BAD_PART")

        XCTAssertEqual(lab.dsctl("material add soft-wood --like wood").code, "OK")
        XCTAssertNotNil(lab.current.haptics.materials["soft-wood"])
    }

    // MARK: Events

    func testAnEventPlaysAnotherCueAStrengthOrNothing() throws {
        let lab = try Self.lab()
        let event = lab.dsctl("event wheel-pick")
        XCTAssertTrue(event.text.contains("wheel-pick plays my-tap"), event.text)
        XCTAssertTrue(event.text.contains("As shipped: tick"), event.text)
        XCTAssertTrue(lab.dsctl("events wheel").text.contains("wheel-pick    my-tap        changed"))

        let set = lab.dsctl("event set wheel-pick click --gain 0.8")
        XCTAssertEqual(set.code, "OK", set.text)
        XCTAssertTrue(set.text.contains("event wheel-pick: my-tap → click ×0.8"), set.text)
        XCTAssertEqual(lab.current.haptics.events["wheel-pick"], HapticEventSetting(cue: "click", enabled: nil, gain: 0.8))

        XCTAssertEqual(lab.dsctl("event set wheel-pick off").code, "OK")
        let on = lab.dsctl("event set wheel-pick tick")
        XCTAssertEqual(on.code, "OK", on.text)
        XCTAssertEqual(lab.current.haptics.events["wheel-pick"], HapticEventSetting(cue: nil, enabled: nil, gain: 0.8),
                       "the shipped cue is not written, and choosing a cue turns the event back on")

        XCTAssertEqual(lab.dsctl("event set wheel-pick unset").code, "OK")
        XCTAssertNil(lab.current.haptics.events["wheel-pick"])
        XCTAssertEqual(lab.dsctl("event set wheel-pick unset").code, "UNCHANGED")

        XCTAssertEqual(lab.dsctl("event set desktop-on off").code, "ALWAYS_ON")
        XCTAssertEqual(lab.dsctl("event set wheel-pick clik").code, "NO_CUE")
        let missing = lab.dsctl("event wheel-pik")
        XCTAssertEqual(missing.code, "NO_EVENT")
        XCTAssertTrue(missing.text.contains("Did you mean: wheel-pick?"), missing.text)
    }

    // MARK: try

    func testTryPlaysTheDraftAndSavesNothing() throws {
        let lab = try Self.lab()
        XCTAssertEqual(lab.dsctl("try cue tick").code, "NEEDS_APP", "only the App plays")
        let trier = Trier(lab)

        let changed = trier.dsctl("try cue my-tap change softer")
        XCTAssertEqual(changed.code, "OK", changed.text)
        XCTAssertTrue(changed.text.contains("cue my-tap: peak 1 → 0.8"), changed.text)
        XCTAssertTrue(changed.text.contains("Not saved. To keep it: dsctl cue change my-tap softer"), changed.text)
        XCTAssertEqual(trier.cues.last?.name, "my-tap")
        let played = try XCTUnwrap(trier.cues.last?.haptics.cues["my-tap"])
        XCTAssertNotEqual(played.layers, lab.current.haptics.cues["my-tap"]?.layers, "the draft is what plays")

        let plain = trier.dsctl("try cue tick --gain 0.5")
        XCTAssertEqual(plain.code, "OK")
        XCTAssertEqual(trier.cues.last?.gain, 0.5)
        XCTAssertTrue(plain.text.contains("dsctl cue add my-tick --like tick"), "a built-in cue is copied to be changed: \(plain.text)")

        let event = trier.dsctl("try event wheel-pick click")
        XCTAssertEqual(event.code, "OK", event.text)
        XCTAssertEqual(trier.cues.last?.name, "click")
        XCTAssertTrue(event.text.contains("Not saved. To keep it: dsctl event set wheel-pick click"), event.text)

        trier.plays = false
        XCTAssertEqual(trier.dsctl("try cue my-tap").code, "NOT_PLAYED")
        XCTAssertEqual(lab.writes, 0)
        XCTAssertEqual(lab.current.haptics.events["wheel-pick"]?.cue, "my-tap")
    }

    /// The App's side of `try cue`, `try event` and `try trigger`: what it was asked to play.
    final class Trier: CLIHost, CLICueTrying, CLITriggerTrying {
        let lab: CLILab
        var cues: [(name: String, gain: Double, haptics: Configuration.Haptics)] = []
        var triggers: [(effect: TriggerZoneEffect, sides: Set<String>, seconds: Double)] = []
        var plays = true
        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { true }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }
        func playCue(_ name: String, gain: Double, haptics: Configuration.Haptics) -> Bool { cues.append((name, gain, haptics)); return plays }
        func tryTrigger(_ effect: TriggerZoneEffect, sides: Set<String>, seconds: Double) -> Bool { triggers.append((effect, sides, seconds)); return plays }
        func dsctl(_ line: String) -> CLIReply {
            var reply: CLIReply?
            CLIEngine(host: self).run(CLIRequest(words: try! CLIWords.split(line), agent: nil, lines: nil)) { reply = $0 }
            return reply!
        }
    }
}
