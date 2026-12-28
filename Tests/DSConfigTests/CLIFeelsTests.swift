import XCTest
@testable import DSConfig

/// AC-COVER B3: each function's feel and each trigger's resting effect in `dsctl` (`feel`, `bind --feel`, `try feel`,
/// `trigger rest`, what `key` and `keys` say), and a feel going with its function (maintainer 2026-11-30).
final class CLIFeelsTests: XCTestCase {
    static let chrome = "com.google.Chrome"
    /// Global: ✕ clicks at 0.8, ○ is silent, L2 rests at light-feedback. Chrome: its own ○ (copy) ticks, its L2 rests off.
    static let start = """
    {"schemaVersion": 1,
     "apps": {"com.google.Chrome": {"base": {"circle": "copy"}}},
     "haptics": {"bindings": {"base.cross": {"cue": "click", "gain": 0.8}, "base.circle": {"enabled": false}},
                 "appBindings": {"com.google.Chrome": {"base.circle": {"cue": "tick"}}}},
     "triggerEffects": {"global": {"l2": "light-feedback"}, "apps": {"com.google.Chrome": {"l2": "off"}}}}
    """
    func lab() throws -> CLILab { CLILab(try Configuration.validated(Data(Self.start.utf8))) }
    /// Chrome's name as replies give it (its bundle id where the Mac does not have it).
    let chromeName = CLISpell.appName(CLIFeelsTests.chrome)

    // MARK: feel

    func testFeelSetsAStrengthOffAndTheDefaultAgain() throws {
        let lab = try lab()
        let set = lab.dsctl("feel cross tick")
        XCTAssertEqual(set.code, "OK", set.text)
        XCTAssertTrue(set.text.contains("Global  cross feel: click ×0.8 → tick ×0.8"), "the strength stays with a new cue: \(set.text)")
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"], HapticEventSetting(cue: "tick", enabled: nil, gain: 0.8))

        XCTAssertEqual(lab.dsctl("feel cross --gain 100%").code, "OK")
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"], HapticEventSetting(cue: "tick", enabled: nil, gain: nil), "1 is not written")

        XCTAssertEqual(lab.dsctl("feel cross none").code, "OK")
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"]?.enabled, false)
        let unset = lab.dsctl("feel cross unset")
        XCTAssertEqual(unset.code, "OK", unset.text)
        XCTAssertTrue(unset.text.contains("cross feel: none → default"), unset.text)
        XCTAssertNil(lab.current.haptics.bindings["base.cross"])

        let again = lab.dsctl("feel cross unset")
        XCTAssertEqual(again.code, "UNCHANGED", again.text)
        XCTAssertTrue(again.text.contains("Global  cross feel: default"), again.text)
    }

    func testFeelIsRefusedWithTheWayOn() throws {
        let lab = try lab()
        let misspelt = lab.dsctl("feel cross clik")
        XCTAssertEqual(misspelt.code, "NO_CUE")
        XCTAssertTrue(misspelt.text.contains("Did you mean: click?"), misspelt.text)
        XCTAssertEqual(lab.dsctl("feel cross").code, "USAGE", "no feel given")
        XCTAssertEqual(lab.dsctl("feel cross none --gain 0.5").code, "USAGE")
        XCTAssertEqual(lab.dsctl("feel cross click --gain 3").code, "BAD_VALUE")
        let silent = lab.dsctl("feel circle --gain 0.5")
        XCTAssertEqual(silent.code, "BAD_VALUE", "a strength needs a cue on a silent place: \(silent.text)")
        let nothing = lab.dsctl("feel hold ps click")
        XCTAssertEqual(nothing.code, "NOTHING_BOUND")
        XCTAssertTrue(nothing.text.contains("dsctl bind hold ps <action> --feel <cue>"), nothing.text)
        XCTAssertEqual(lab.dsctl("bind cross paste --replace --gain 0.5").code, "USAGE", "--gain without --feel")
        XCTAssertEqual(lab.writes, 0)
    }

    func testAnAppsOwnFeel() throws {
        let lab = try lab()
        let own = lab.dsctl("feel cross tick --app com.google.Chrome")
        XCTAssertEqual(own.code, "OK", own.text)
        XCTAssertTrue(own.text.contains(chromeName + "  cross feel: Global's (click ×0.8) → tick"), own.text)
        XCTAssertEqual(lab.current.haptics.appBindings[Self.chrome]?["base.cross"]?.cue, "tick")
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"]?.cue, "click", "Global keeps its own")
    }

    // MARK: A feel goes with its function

    func testAFeelGoesWithItsFunctionAndComesBackWithUndo() throws {
        let lab = try lab()
        let bound = lab.dsctl("bind cross keys cmd+t --replace")
        XCTAssertEqual(bound.code, "OK", bound.text)
        XCTAssertNil(lab.current.haptics.bindings["base.cross"])
        XCTAssertTrue(bound.text.contains("cross: its feel was for the function that was there, so it went with it"), bound.text)
        XCTAssertTrue(bound.text.contains("dsctl feel <input> <cue>"), bound.text)

        let version = try XCTUnwrap(bound.data["version"] as? String)
        XCTAssertEqual(lab.dsctl("undo " + version).code, "OK")
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"]?.cue, "click", "undo puts the feel back with the function")
    }

    func testBindWithAFeelSetsBothAndSaysNothingWent() throws {
        let lab = try lab()
        let bound = lab.dsctl("bind cross keys cmd+t --replace --feel tick --gain 0.5")
        XCTAssertEqual(bound.code, "OK", bound.text)
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"], HapticEventSetting(cue: "tick", enabled: nil, gain: 0.5))
        XCTAssertFalse(bound.text.contains("went with it"), "chosen again in the same write: \(bound.text)")

        let feelOnly = lab.dsctl("bind cross keys cmd+t --feel click")
        XCTAssertEqual(feelOnly.code, "OK", "the function already there, only the feel changes: \(feelOnly.text)")
        XCTAssertEqual(lab.current.haptics.bindings["base.cross"]?.cue, "click")
        XCTAssertEqual(lab.dsctl("bind cross keys cmd+t --feel click").code, "UNCHANGED")
    }

    func testUnbindAndBackToGlobalTakeTheirFeels() throws {
        let lab = try lab()
        let free = lab.dsctl("unbind cross")
        XCTAssertEqual(free.code, "OK", free.text)
        XCTAssertNil(lab.current.haptics.bindings["base.cross"])
        XCTAssertTrue(free.text.contains("nothing is bound there now, so its feel went too"), free.text)

        let back = lab.dsctl("unbind circle --app com.google.Chrome")
        XCTAssertEqual(back.code, "OK", back.text)
        XCTAssertNil(lab.current.haptics.appBindings[Self.chrome]?["base.circle"])
        XCTAssertTrue(back.text.contains(chromeName + "  circle: back to Global's, feel included"), back.text)
        XCTAssertEqual(lab.current.haptics.bindings["base.circle"]?.enabled, false, "Global's own stays")
    }

    func testAnAppThatFollowsGlobalChangesWithIt() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("feel cross tick --app com.google.Chrome").code, "OK")
        // Chrome does what Global does on ✕: Global's function changes, so does Chrome's, and its feel goes.
        let bound = lab.dsctl("bind cross keys cmd+t --replace")
        XCTAssertEqual(bound.code, "OK", bound.text)
        XCTAssertNil(lab.current.haptics.appBindings[Self.chrome]?["base.cross"], bound.text)
        XCTAssertTrue(bound.text.contains(chromeName + "  cross: its feel was for the function"), bound.text)
        // Chrome's own ○ is another function from Global's: Global's change leaves Chrome's feel.
        XCTAssertEqual(lab.dsctl("bind circle keys cmd+w --replace").code, "OK")
        XCTAssertEqual(lab.current.haptics.appBindings[Self.chrome]?["base.circle"]?.cue, "tick")
    }

    /// The page's `feelsCleared` and `hasOwnCue` give the same answers (`ui/src/core/feels.cases.json`).
    func testTheRulesMatchThePage() throws {
        var file = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.cases)) as! [String: Any]
        let cases = file["cleared"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for test in cases {
            let name = test["name"] as! String
            func config(_ key: String) throws -> Configuration {
                try Configuration.validated(JSONSerialization.data(withJSONObject: test[key]!))
            }
            let found = Configuration.feelsCleared(from: try config("before"), to: try config("after"))
            let expected = (test["cleared"] as! [[String: Any]]).map {
                Configuration.FeelCleared(app: $0["app"] as? String, place: $0["place"] as! String, why: .init(rawValue: $0["why"] as! String)!)
            }
            XCTAssertEqual(found, expected, name)
        }
        for test in file["rests"] as! [[String: Any]] {
            func config(_ key: String) throws -> Configuration {
                try Configuration.validated(JSONSerialization.data(withJSONObject: test[key]!))
            }
            let expected = (test["cleared"] as! [[String: Any]]).map { Configuration.RestCleared(app: $0["app"] as? String, side: $0["side"] as! String) }
            XCTAssertEqual(Configuration.restsCleared(from: try config("before"), to: try config("after")), expected, test["name"] as! String)
        }
        let actions = Configuration.Action.allCases.map(\.rawValue).sorted()
        let own = Configuration.Action.allCases.filter(Configuration.ownCue).map(\.rawValue).sorted()
        if ProcessInfo.processInfo.environment["DS_WRITE_FEEL_CASES"] == "1" {
            file["actions"] = actions; file["ownCue"] = own
            let data = try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try (String(decoding: data, as: UTF8.self) + "\n").write(to: Self.cases, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(file["actions"] as? [String], actions, "DS_WRITE_FEEL_CASES=1 swift test --filter CLIFeelsTests")
        XCTAssertEqual(file["ownCue"] as? [String], own)
    }
    static let cases = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("ui/src/core/feels.cases.json")

    // MARK: trigger rest

    func testTriggerRest() throws {
        let lab = try lab()
        let off = lab.dsctl("trigger rest l2 off")
        XCTAssertEqual(off.code, "OK", off.text)
        XCTAssertTrue(off.text.contains("Global  L2 at rest: light-feedback → off (not set)"), off.text)
        XCTAssertTrue(off.text.contains("These apps rest L2 at their own and do not follow: " + chromeName), off.text)
        XCTAssertNil(lab.current.triggerEffects.global.l2)

        let follow = lab.dsctl("trigger rest l2 unset --app com.google.Chrome")
        XCTAssertEqual(follow.code, "OK", follow.text)
        XCTAssertNil(lab.current.triggerEffects.apps[Self.chrome], "an App with neither side left drops out")

        XCTAssertEqual(lab.dsctl("trigger rest r2 confirm-wall --app com.google.Chrome").code, "OK")
        XCTAssertEqual(lab.current.triggerEffects.apps[Self.chrome]?.r2, "confirm-wall")
        XCTAssertEqual(lab.dsctl("trigger rest r2 confirm-wall --app com.google.Chrome").code, "UNCHANGED")
        XCTAssertEqual(lab.dsctl("trigger rest l3 off").code, "BAD_INPUT")
        let unknown = lab.dsctl("trigger rest l2 confirm-wal")
        XCTAssertEqual(unknown.code, "NO_EFFECT")
        XCTAssertTrue(unknown.text.contains("Did you mean: confirm-wall?"), unknown.text)
    }

    /// The maintainer's Chrome, 2026-12-23: the walls stayed after the functions on L2 / R2, then the Profile, went.
    func testARestingEffectGoesWithTheLastFunctionOnItsTrigger() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("bind r2 keys cmd+w --app com.google.Chrome --replace").code, "OK")
        XCTAssertEqual(lab.dsctl("trigger rest r2 confirm-wall --app com.google.Chrome").code, "OK")
        let gone = lab.dsctl("unbind r2 --app com.google.Chrome")
        XCTAssertEqual(gone.code, "OK", gone.text)
        XCTAssertNil(lab.current.triggerEffects.apps[Self.chrome]?.r2, gone.text)
        XCTAssertTrue(gone.text.contains("R2 has no function any more"), gone.text)
        XCTAssertEqual(lab.current.triggerEffects.apps[Self.chrome]?.l2, "off", "L2 had no function: chosen for the App")
        let version = try XCTUnwrap(gone.data["version"] as? String)
        XCTAssertEqual(lab.dsctl("undo " + version).code, "OK")
        XCTAssertEqual(lab.current.triggerEffects.apps[Self.chrome]?.r2, "confirm-wall")

        let reset = try lab.current.resetting([.profiles])
        XCTAssertNil(reset.triggerEffects.apps[Self.chrome])
        XCTAssertNil(reset.haptics.appBindings[Self.chrome])
    }

    // MARK: Reading

    func testKeyAndKeysSayTheFeelAndTheRest() throws {
        let lab = try lab()
        let key = lab.dsctl("key cross")
        XCTAssertTrue(key.text.contains("left-click · feel click ×0.8"), key.text)
        let chrome = lab.dsctl("key circle --app com.google.Chrome")
        XCTAssertTrue(chrome.text.contains("copy (cmd+c) · feel tick (own)"), chrome.text)
        let l2 = lab.dsctl("key l2 --app com.google.Chrome")
        XCTAssertTrue(l2.lines.contains { $0.hasPrefix("L2 at rest") && $0.hasSuffix("off · own") }, l2.text)
        XCTAssertEqual((l2.data["resting"] as? [[String: Any]])?.first?["effect"] as? String, "off")

        let keys = lab.dsctl("keys")
        XCTAssertTrue(keys.text.contains("circle    right-click · feel none"), keys.text)
        XCTAssertTrue(keys.text.contains("at rest: light-feedback"), keys.text)
        let rows = try XCTUnwrap(keys.data["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.first { $0["input"] as? String == "cross" }?["feel"] as? String, "feel click ×0.8")
        let appKeys = lab.dsctl("keys --app com.google.Chrome")
        XCTAssertTrue(appKeys.text.contains("feel click ×0.8 (from Global)"), appKeys.text)
        XCTAssertTrue(appKeys.text.contains("at rest: off (own)"), appKeys.text)
    }

    // MARK: try feel

    func testTryFeelPlaysWhatThePlaceSounds() throws {
        let lab = try lab()
        let offline = lab.dsctl("try feel cross")
        XCTAssertEqual(offline.code, "NEEDS_APP", "only the App plays: \(offline.text)")
        XCTAssertEqual(lab.dsctl("try feel circle").data["played"] as? Bool, false, "silent needs nothing played")

        let player = Player(lab)
        let played = player.dsctl("try feel cross")
        XCTAssertEqual(played.code, "OK", played.text)
        XCTAssertEqual(player.played, [.cue("click", gain: 0.8)])
        XCTAssertTrue(played.text.contains("Played Global  cross: click ×0.8"), played.text)
        XCTAssertEqual(player.dsctl("try feel square").code, "OK")
        XCTAssertEqual(player.played.last, .event(Configuration.defaultFeelEvent), "no feel: the default tap")
        player.plays = false
        XCTAssertEqual(player.dsctl("try feel cross").code, "NOT_PLAYED")
        XCTAssertEqual(lab.writes, 0)
    }

    /// The App's side of `try feel`: what it was asked to play.
    final class Player: CLIHost, CLIHapticTrying {
        let lab: CLILab
        var played: [Configuration.FeelSound] = [], plays = true
        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { true }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }
        func playFeel(_ sound: Configuration.FeelSound) -> Bool { played.append(sound); return plays }
        func dsctl(_ line: String) -> CLIReply {
            var reply: CLIReply?
            CLIEngine(host: self).run(CLIRequest(words: try! CLIWords.split(line), agent: nil, lines: nil)) { reply = $0 }
            return reply!
        }
    }
}
