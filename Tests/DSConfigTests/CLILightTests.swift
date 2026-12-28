import XCTest
@testable import DSConfig

/// AC-COVER B6: `dsctl light …` (each state's look, the order, the look each Agent notice shows, an app's own colour),
/// `try light` and the settings the whole bar shares (`settings light`).
final class CLILightTests: XCTestCase {
    static let chrome = "com.google.Chrome"
    var saved: Assets!
    override func setUp() { saved = Assets.shared }
    override func tearDown() { Assets.shared = saved }

    /// The App's side: what it was asked to show.
    final class Host: CLIHost, CLILightTrying {
        let lab: CLILab
        var shows = true
        var shown: [(look: LightLook, seconds: Double)] = []
        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { lab.canWrite }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }
        func tryLight(_ look: LightLook, seconds: Double) -> Bool { shown.append((look, seconds)); return shows }

        @discardableResult
        func dsctl(_ line: String) -> CLIReply {
            let engine = CLIEngine(host: self)
            var reply: CLIReply?
            engine.run(CLIRequest(words: try! CLIWords.split(line))) { reply = $0 }
            lab.clock += 2
            return reply!
        }
    }

    /// The shipped configuration, and Chrome with a Profile of its own (so `--app` finds it on any Mac).
    func lab() throws -> CLILab {
        CLILab(try Configuration.validated(Data(#"{"schemaVersion":1,"apps":{"com.google.Chrome":{"base":{"circle":"copy"}}}}"#.utf8)))
    }
    func stored(_ lab: CLILab, _ path: [String]) -> Any? { ConfigDocument(lab.current).value(at: path) }

    func testTheOverviewListsEveryStateInOrderWithWhatItShows() throws {
        let lab = try lab()
        let reply = lab.dsctl("light")
        XCTAssertEqual(reply.code, "OK")
        XCTAssertTrue(reply.text.hasPrefix("Light bar on · brightness 100% · breathe on · voice light on · player lights off · mic light off"), reply.text)
        let rows = reply.lines.filter { $0.hasPrefix("  ") && !$0.hasPrefix("  inherit") }.map { $0.split(separator: " ")[0] }
        XCTAssertEqual(rows.map(String.init), ConfigNames.shipped.lightPriority)
        XCTAssertTrue(reply.text.contains("normal ") && reply.text.contains("blue · breathe 4s 20%–100% · player 00100"), reply.text)
        XCTAssertTrue(reply.text.contains("cyan · solid 100% · for 0.3s · player 11111"), reply.text)
        XCTAssertTrue(reply.text.contains("inherit · breathe 1.2s 20%–100% · player 01110"), reply.text)
        XCTAssertEqual(reply.data["order"] as? [String], ConfigNames.shipped.lightPriority)
    }

    func testOneStateShowsEveryPartAndWhichTheEffectUses() throws {
        let lab = try lab()
        let normal = lab.dsctl("light normal")
        XCTAssertTrue(normal.text.hasPrefix("normal ("), normal.text)
        XCTAssertTrue(normal.lines.contains("Always on: it gives every part no state above it gives"), normal.text)
        func row(_ reply: CLIReply, _ part: String) -> String? { reply.lines.first { $0.hasPrefix("  " + part + " ") } }
        XCTAssertTrue(row(normal, "colour")?.contains("blue") == true && row(normal, "colour")?.contains("#004dff") == true)
        XCTAssertTrue(row(normal, "period")?.contains("used by breathe") == true, normal.text)
        XCTAssertTrue(row(normal, "curve")?.contains("kept; breathe does not use it") == true, normal.text)
        XCTAssertNil(row(normal, "duration"), "normal is not a notice")
        XCTAssertTrue(normal.lines.contains("This is the look DS Control comes with."))
        XCTAssertTrue(normal.lines.contains("See it on the controller: dsctl try light normal"))

        let done = lab.dsctl("light agent-done")
        XCTAssertTrue(row(done, "duration")?.contains("follow") == true, done.text)
        let battery = lab.dsctl("light low-battery")
        XCTAssertTrue(battery.lines.contains("On at or under 20% battery while not charging"), battery.text)
        XCTAssertTrue(row(battery, "colour")?.contains("inherit") == true, battery.text)
        XCTAssertTrue(row(battery, "period")?.contains("not used (inherit)") == true, battery.text)

        let wrong = lab.dsctl("light nromal")
        XCTAssertEqual(wrong.code, "NO_STATE")
        XCTAssertTrue(wrong.lines.contains("Did you mean: normal?"), wrong.text)
    }

    func testSetSaysEachPartBeforeAndAfterAndWhatANewEffectUses() throws {
        let lab = try lab()
        let reply = lab.dsctl("light set normal colour red effect solid")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.lines.contains("  light normal: colour blue → red; effect breathe → solid"), reply.text)
        XCTAssertTrue(reply.lines.contains("  solid uses max 100%"), reply.text)
        XCTAssertFalse(reply.text.contains("player lights are off"), "the pattern did not change")
        XCTAssertEqual(stored(lab, ["light", "states", "normal", "color"]) as? String, "#ff0000")
        XCTAssertEqual(stored(lab, ["light", "states", "normal", "effect"]) as? String, "solid")
        XCTAssertTrue(lab.dsctl("light normal").text.contains("Changed from DS Control's own: colour blue → red; effect breathe → solid. Back: dsctl light set normal default"))

        let breathe = lab.dsctl("light set normal effect breathe period 2s min 10")
        XCTAssertTrue(breathe.lines.contains("  light normal: effect solid → breathe; period 4s → 2s; min 20% → 10%"), breathe.text)
        XCTAssertTrue(breathe.lines.contains("  breathe uses period 2s, min 10%, max 100%"), breathe.text)

        let back = lab.dsctl("light set normal default")
        XCTAssertTrue(back.lines.contains("  light normal back to DS Control's own: colour red → blue; period 2s → 4s; min 10% → 20%"), back.text)
        XCTAssertNil(stored(lab, ["light", "states", "normal"]))
        XCTAssertEqual(lab.dsctl("light set normal default").code, "UNCHANGED")
    }

    func testALookTheSameAsDSControlsOwnIsNotKept() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("light set normal colour blue").code, "UNCHANGED", "blue is normal's own colour")
        lab.dsctl("light set normal colour red")
        let back = lab.dsctl("light set normal colour #004dff")
        XCTAssertTrue(back.lines.contains("  light normal back to DS Control's own: colour red → blue"), back.text)
        XCTAssertNil(stored(lab, ["light", "states", "normal"]))
    }

    func testChangeWords() throws {
        let lab = try lab()
        XCTAssertTrue(lab.dsctl("light change normal slower").lines.contains("  light normal: period 4s → 5s"))
        XCTAssertTrue(lab.dsctl("light change normal faster").lines.contains("  light normal back to DS Control's own: period 5s → 4s"))
        XCTAssertTrue(lab.dsctl("light change normal dimmer").lines.contains("  light normal: min 20% → 16%; max 100% → 80%"))
        lab.dsctl("light set normal min 100% max 100%")
        let brightest = lab.dsctl("light change normal brighter")
        XCTAssertEqual(brightest.code, "UNCHANGED")
        XCTAssertTrue(brightest.lines.contains("A state goes no brighter; the whole bar: dsctl set light-brightness 100%"), brightest.text)
        let solid = lab.dsctl("light change agent-done slower")
        XCTAssertEqual(solid.code, "NO_SPEED")
        XCTAssertTrue(solid.lines.contains("Make it breathe or blink first: dsctl light set agent-done effect breathe"), solid.text)
        XCTAssertEqual(lab.dsctl("light change normal slowr").code, "BAD_VALUE")
    }

    func testOrderSaysWhatMovedAndAStateNormalHides() throws {
        let lab = try lab()
        let moved = lab.dsctl("light order low-battery above listening")
        XCTAssertTrue(moved.lines.contains("  light order: low-battery moved above listening"), moved.text)
        XCTAssertEqual((stored(lab, ["light", "priority"]) as? [String])?.firstIndex(of: "low-battery"), 6)
        let hidden = lab.dsctl("light order sticks-locked last")
        XCTAssertTrue(hidden.lines.contains("  light order: sticks-locked moved below normal"), hidden.text)
        XCTAssertTrue(hidden.text.contains("sticks-locked is below normal, which is always on, so it never gives a part"), hidden.text)
        XCTAssertTrue(lab.dsctl("light sticks-locked").text.contains("Move it: dsctl light order sticks-locked above normal"))
        let back = lab.dsctl("light order default")
        XCTAssertEqual(back.code, "OK")
        XCTAssertEqual(lab.current.light.priority, nil)
        XCTAssertEqual(lab.dsctl("light order normal above normal").code, "USAGE")
    }

    func testAnAgentNoticeCanShowAnotherStatesLook() throws {
        let lab = try lab()
        let reply = lab.dsctl("light agent done listening")
        XCTAssertTrue(reply.lines.contains("  light agent done: shows agent-done → listening"), reply.text)
        XCTAssertEqual(lab.current.light.agentState(.done), "listening")
        XCTAssertTrue(lab.dsctl("light agent-done").text.contains("The Agent's done notice shows listening's look instead. Its own again: dsctl light agent done default"))
        XCTAssertTrue(lab.dsctl("light listening").text.contains("The Agent's done notice shows this look too"))
        XCTAssertTrue(lab.dsctl("light").text.contains("shows listening's look"))
        lab.dsctl("light agent done default")
        XCTAssertNil(stored(lab, ["light", "agent", "done"]).flatMap { $0 as? String }.flatMap { $0 == "agent-done" ? nil : $0 })
        XCTAssertEqual(lab.current.light.agent, [:])
        XCTAssertEqual(lab.dsctl("light agent finished listening").code, "USAGE")
    }

    func testAnAppHasItsOwnNormalColourOnly() throws {
        let lab = try lab()
        let own = lab.dsctl("light set normal colour orange --app com.google.Chrome")
        XCTAssertEqual(own.code, "OK", own.text)
        XCTAssertTrue(own.text.contains("light normal: colour blue (from Global) → orange"), own.text)
        XCTAssertEqual(lab.current.light.apps[Self.chrome].map(LightNames.hex), "#ff7300")
        XCTAssertTrue(lab.dsctl("light apps").text.contains(Self.chrome), "listed")
        let shown = lab.dsctl("light normal --app com.google.Chrome")
        XCTAssertTrue(shown.lines.contains { $0.hasPrefix("  colour") && $0.contains("orange") }, shown.text)
        XCTAssertEqual(lab.dsctl("light set normal effect solid --app com.google.Chrome").code, "GLOBAL_ONLY")
        XCTAssertEqual(lab.dsctl("light set listening colour red --app com.google.Chrome").code, "GLOBAL_ONLY")

        // Changing normal's colour says which apps keep their own.
        let global = lab.dsctl("light set normal colour red")
        XCTAssertTrue(global.text.contains("These apps keep their own colour:"), global.text)
        XCTAssertFalse(lab.dsctl("light set normal period 2s").text.contains("keep their own colour"), "only when the colour changed")

        let back = lab.dsctl("light set normal default --app com.google.Chrome")
        XCTAssertTrue(back.text.contains("colour orange → red (from Global)"), back.text)
        XCTAssertEqual(lab.current.light.apps, [:])
    }

    func testSpellings() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("light set sticks-locked colour #123456").code, "OK")
        XCTAssertTrue(lab.dsctl("light").text.contains("#123456 · inherit effect"), "a colour without a name is its hex")
        XCTAssertEqual(lab.dsctl("light set listening colour warm-white player inherit").code, "OK")
        XCTAssertTrue(lab.dsctl("light listening").lines.contains { $0.hasPrefix("  colour") && $0.contains("warm-white") })
        let colour = lab.dsctl("light set normal colour blu")
        XCTAssertEqual(colour.code, "BAD_VALUE")
        XCTAssertTrue(colour.lines.contains("Did you mean: blue?"), colour.text)
        XCTAssertEqual(lab.dsctl("light set normal colur red").code, "NO_PART")
        XCTAssertEqual(lab.dsctl("light set normal colour").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("light set normal min 80% max 50%").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("light set normal period 40").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("light set normal player 0010").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("light set listening duration 2s").code, "NOT_TIMED")
        XCTAssertEqual(lab.dsctl("light set macro-hint duration follow").code, "BAD_VALUE", "macro-hint has a time of its own")
        XCTAssertEqual(lab.dsctl("light set agent-done duration 3s").code, "OK")
        XCTAssertEqual(stored(lab, ["light", "states", "agent-done", "duration"]) as? Double, 3)
        XCTAssertTrue(lab.dsctl("light set agent-done duration follow").text.contains("duration 3s → follow"))
        XCTAssertNil(stored(lab, ["light", "states", "agent-done"]))
        let ms = lab.dsctl("light set listening period 800ms")
        XCTAssertTrue(ms.text.contains("period 1.2s → 0.8s"), ms.text)
    }

    func testWhatElseDecidesWhetherItShows() throws {
        let lab = try lab()
        lab.dsctl("set light-breathe off")
        XCTAssertTrue(lab.dsctl("light normal").text.contains("Breathing is off for the whole bar, so this stays solid. Turn it on: dsctl set light-breathe on"))
        lab.dsctl("set voice-light off")
        XCTAssertTrue(lab.dsctl("light listening-voice").text.contains("Voice light is off, so this state never comes on"))
        lab.dsctl("set light-bar off")
        XCTAssertTrue(lab.dsctl("light").text.contains("The light bar is off, so no state shows. Turn it on: dsctl set light-bar on"))
        // A pattern written while the player lights are off says so once.
        let player = lab.dsctl("light set normal player 11111")
        XCTAssertTrue(player.text.contains("The player lights are off, so the pattern does not show"), player.text)
        // A reminder that turns a state on.
        Assets.shared = Assets(root: lab.folder)
        XCTAssertEqual(lab.dsctl("alarm set stand light agent-done").code, "OK")
        XCTAssertTrue(lab.dsctl("light agent-done").text.contains("Reminders that turn it on: stand"))
    }

    func testTryShowsALookWithoutSaving() throws {
        let lab = try lab(), host = Host(lab)
        let reply = host.dsctl("try light agent-done")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.shown.last?.seconds, 5)
        XCTAssertEqual(host.shown.last?.look.color.map(LightNames.hex), "#00ff00")
        XCTAssertTrue(reply.lines[0].hasPrefix("Showing agent-done for 5 s: green · solid 100%"), reply.text)
        host.dsctl("try light listening --for 2s")
        XCTAssertEqual(host.shown.last?.seconds, 2)
        XCTAssertEqual(host.shown.last?.look.color.map(LightNames.hex), "#004dff", "listening takes normal's colour")
        XCTAssertTrue(host.dsctl("try light listening").text.contains("From normal (always on): colour blue"))

        let draft = host.dsctl("try light listening set colour violet")
        XCTAssertEqual(host.shown.last?.look.color.map(LightNames.hex), "#8c00ff")
        XCTAssertTrue(draft.text.contains("light listening: colour inherit → violet"), draft.text)
        XCTAssertTrue(draft.text.contains("Not saved. To keep it: dsctl light set listening colour violet"), draft.text)
        XCTAssertTrue(host.dsctl("try light normal change slower").text.contains("Not saved. To keep it: dsctl light change normal slower"))
        XCTAssertEqual(lab.writes, 0)

        host.shows = false
        XCTAssertEqual(host.dsctl("try light normal").code, "NOT_PLAYED")
        host.shows = true
        XCTAssertEqual(host.dsctl("try light normal --for 60s").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("try light normal").code, "NEEDS_APP", "only the App shows a light")
        lab.dsctl("set light-bar off")
        XCTAssertEqual(host.dsctl("try light normal").code, "OFF")
    }

    func testSettingsTheWholeBarShares() throws {
        let lab = try lab()
        XCTAssertTrue(lab.dsctl("settings light").text.contains("light-brightness"))
        XCTAssertTrue(lab.dsctl("settings light --all").text.contains("voice-light-floor    auto  auto · -100dB–0dB"))
        lab.dsctl("set light-brightness 50%")
        XCTAssertEqual(lab.current.light.brightness, 0.5)
        lab.dsctl("set low-battery-light 30%")
        XCTAssertEqual(lab.current.light.lowBatteryPercent, 30)
        lab.dsctl("set mic-light pulse")
        XCTAssertEqual(lab.current.light.micLED, "pulse")
        XCTAssertEqual(lab.dsctl("set voice-light-gate 10dB").code, "OK")
        XCTAssertEqual(lab.current.light.gateDB, 10)
        let floor = lab.dsctl("set voice-light-floor -60dB")
        XCTAssertTrue(floor.text.contains("voice-light-floor: auto → -60dB"), floor.text)
        XCTAssertEqual(lab.current.light.floorDB, -60)
        XCTAssertNotEqual(lab.dsctl("set voice-light-ceiling -70dB").code, "OK", "the ceiling is above the floor")
        XCTAssertEqual(lab.dsctl("set voice-light-ceiling -20").code, "OK")
        lab.dsctl("set voice-light-floor auto")
        XCTAssertNil(lab.current.light.floorDB)
        XCTAssertEqual(lab.dsctl("set voice-light-floor 10dB").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("set light-brightness 50% --app com.google.Chrome").code, "GLOBAL_ONLY")
    }
}
