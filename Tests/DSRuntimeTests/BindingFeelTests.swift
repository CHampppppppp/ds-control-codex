import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// PROFILE-VIEW §18 (maintainer 2026-11-29: 「默认给他有一个这个手感」): every key, combo and touchpad place plays a
/// voice-coil feel when its function fires: its own when one is chosen, else the light default tap `binding-fired`.
final class BindingFeelTests: XCTestCase {
    private let chrome = "com.google.Chrome"

    // MARK: stored

    func testFeelsParseAndRoundTrip() throws {
        let c = ConfigFixture.value(#""haptics":{"bindings":{"base.cross":{"cue":"click","gain":0.8},"triggers.hold:cross":{"enabled":false}},"#
            + #""appBindings":{"com.google.Chrome":{"macro.square":{"cue":"summon"}}}},"#
            + #""triggerEffects":{"global":{"l2":"damped-wall"}}"#)
        XCTAssertEqual(c.haptics.bindings["base.cross"]?.cue, "click")
        XCTAssertEqual(c.haptics.bindings["base.cross"]?.gain, 0.8)
        XCTAssertEqual(c.haptics.bindings["triggers.hold:cross"]?.enabled, false)
        XCTAssertEqual(c.haptics.appBindings[chrome]?["macro.square"]?.cue, "summon")
        XCTAssertEqual(c.triggerEffects.global, .init(l2: "damped-wall", r2: nil))
        let again = Configuration.resolve(data: try c.encoded(), arguments: [])
        XCTAssertEqual(again.diagnostics, [])
        XCTAssertEqual(again.configuration.haptics, c.haptics)
        XCTAssertEqual(again.configuration.triggerEffects, c.triggerEffects)
        // Nothing set: nothing written.
        let plain = try JSONSerialization.jsonObject(with: Configuration.builtIn.encoded()) as? [String: Any]
        XCTAssertNil((plain?["haptics"] as? [String: Any])?["bindings"])
        XCTAssertNil((plain?["triggerEffects"] as? [String: Any])?["global"])
    }

    func testACombosFeelIsKeptUnderTheKeyTheFileWrites() {
        let written = Bindings.Trigger("chord:square+cross")!.key, other = written == "chord:square+cross" ? "chord:cross+square" : "chord:square+cross"
        let c = ConfigFixture.value(#""haptics":{"bindings":{"triggers.\#(other)":{"cue":"click"}}}"#)
        XCTAssertEqual(c.haptics.bindings, ["triggers." + written: c.haptics.bindings["triggers." + written]!])
        XCTAssertEqual(c.haptics.bindings["triggers." + written]?.cue, "click")
    }

    func testBadFeelsAreRejected() {
        for body in [
            #""haptics":{"bindings":{"base.nowhere":{"cue":"click"}}}"#,
            #""haptics":{"bindings":{"elsewhere.cross":{"cue":"click"}}}"#,
            #""haptics":{"bindings":{"triggers.hold:cross+cross@1.0":{"cue":"click"}}}"#,
            #""haptics":{"bindings":{"base.cross":{"cue":"missing"}}}"#,
            #""haptics":{"bindings":{"base.cross":{"gain":2}}}"#,
            #""haptics":{"appBindings":{"not a bundle":{"base.cross":{"cue":"click"}}}}"#,
            #""haptics":{"appBindings":{"com.google.Chrome":{"base.cross":{"cue":"missing"}}}}"#,
            #""triggerEffects":{"global":{"l2":"no-such-effect"}}"#,
        ] {
            XCTAssertFalse(ConfigFixture.resolve("{\"schemaVersion\":1," + body + "}").diagnostics.isEmpty, body)
        }
    }

    // MARK: which feel

    private func sound(_ place: String, _ c: Configuration, app: String? = nil) -> BindingFeel.Sound? {
        let layer = c.effective(for: app)
        return BindingFeel.sound(place, action: layer.action(atPlace: place), app: app, in: c)
    }

    func testAPlaceWithNoFeelPlaysTheDefaultTapAndOneWithAFeelPlaysIt() {
        let c = ConfigFixture.value(#""haptics":{"bindings":{"base.cross":{"cue":"click","gain":0.8},"base.circle":{"enabled":false},"base.square":{"gain":0.5}},"#
            + #""events":{"binding-fired":{"enabled":false,"cue":"summon"}}}"#)
        XCTAssertEqual(sound("base.triangle", .builtIn), .event("binding-fired"))
        XCTAssertEqual(sound("base.cross", c), .cue("click", gain: 0.8))
        XCTAssertNil(sound("base.circle", c), "无")
        // Only the strength chosen: the event table's cue for the default, played even with the default switched off.
        XCTAssertEqual(sound("base.square", c), .cue("summon", gain: 0.5))
        XCTAssertEqual(sound("base.triangle", c), .event("binding-fired"), "the event itself is off: HapticEvents stays silent")
    }

    func testAnActionWithItsOwnCueGetsNoDefaultTapButAChosenFeelPlays() {
        XCTAssertNil(sound("base.touchpadHold", .builtIn), "dictation")
        XCTAssertNil(sound("macro.triangle", .builtIn), "handoff")
        XCTAssertNil(sound("base.l2", .builtIn), "unbound")
        let c = ConfigFixture.value(#""haptics":{"bindings":{"macro.triangle":{"cue":"click"}}}"#)
        XCTAssertEqual(sound("macro.triangle", c), .cue("click", gain: 1))
    }

    func testAnAppFollowsGlobalWhereItFollowsItsKeysAndUsesItsOwnWhereItBindsAnother() {
        let c = ConfigFixture.value(#""apps":{"com.google.Chrome":{"base":{"cross":"copy"}}},"#
            + #""haptics":{"bindings":{"base.cross":{"cue":"click"},"base.circle":{"cue":"summon"}},"#
            + #""appBindings":{"com.google.Chrome":{"base.square":{"enabled":false}}}}"#)
        XCTAssertEqual(sound("base.circle", c, app: chrome), .cue("summon", gain: 1), "○ follows Global: so does its feel")
        XCTAssertEqual(sound("base.cross", c, app: chrome), .event("binding-fired"), "✕ is Chrome's own: Global's feel is not its")
        XCTAssertNil(sound("base.square", c, app: chrome), "Chrome's own feel for □")
        XCTAssertEqual(sound("base.square", c), .event("binding-fired"), "Global's □ is untouched")
    }

    // MARK: when

    private struct Rig {
        var engine: DesktopInput.Engine
        var places: [String] = []
        init(_ configuration: Configuration = .builtIn) {
            engine = DesktopInput.Engine(configuration: configuration)
            _ = engine.handle(.init(), cause: .install, at: 0)
        }
        /// Each output the coordinator would perform asks for its place, as `process` does.
        mutating func send(_ sample: DesktopInput.Snapshot, at now: Double, cause: DesktopInput.Cause = .input) {
            for output in engine.handle(sample, cause: cause, at: now) { if let place = engine.takeOrigin(output) { places.append(place) } }
        }
    }

    func testAPressPlaysOnceAndAHeldArrowOrDeleteDoesNotRepeatIt() {
        var r = Rig()
        r.send(.init(buttons: [.cross]), at: 1)
        r.send(.init(), at: 1.1)
        XCTAssertEqual(r.places, ["base.cross"], "a click: the press, not the release")
        r.places = []
        var t = 2.0
        r.send(.init(buttons: [.down]), at: t)
        while t < 3.5 { t += 1.0 / 120; r.send(.init(buttons: [.down]), at: t, cause: .tick) }
        XCTAssertEqual(r.places, ["base.down"], "held for 1.5 s: it repeats, the feel does not")
        r.send(.init(), at: 3.6)
        r.places = []
        t = 4
        r.send(.init(buttons: [.triangle]), at: t)
        while t < 5.5 { t += 1.0 / 120; r.send(.init(buttons: [.triangle]), at: t, cause: .tick) }
        XCTAssertEqual(r.places, ["base.triangle"])
    }

    func testAnL1LayerKeyPlaysTheLayersPlaceWhenTheChordLetsGo() {
        var r = Rig()
        r.send(.init(buttons: [.l1]), at: 1)
        r.send(.init(buttons: [.l1, .cross]), at: 1.05)
        r.send(.init(buttons: [.l1]), at: 1.1)
        r.send(.init(), at: 1.15)
        XCTAssertEqual(r.places, ["macro.cross"])
    }

    func testCombosAndHoldsOfTheKeysPagePlayTheirPlace() {
        let config = ConfigFixture.value(#""triggers":{"hold:square":"copy","hold:cross+circle@1.0":"cut"}"#)
        let f = OptionsCoordinatorFixture()
        f.coordinator.useConfiguration { config }
        f.coordinator.replaceSession(configuration: config, at: 0)
        var places: [String] = [], events: [String] = []
        f.coordinator.playFeel = { place, _, _ in places.append(place) }
        f.coordinator.emitEvent = { events.append($0) }
        func hold(_ sample: DesktopInput.Snapshot, from start: Double, to end: Double) {
            f.receive(sample, at: start)
            var t = start
            while t + 1.0 / 120 <= end { t += 1.0 / 120; f.receive(sample, at: t, cause: .tick) }
            f.receive(.init(), at: end + 0.05)
        }
        hold(.init(buttons: [.square]), from: 1, to: 2)
        XCTAssertEqual(places, ["triggers.hold:square"])
        places = []
        hold(.init(buttons: [.cross, .circle]), from: 3, to: 4.2)
        // The keys of a group still do their own press first (a click each), then the group fires once.
        XCTAssertEqual(places, ["base.cross", "base.circle", "triggers." + Bindings.Trigger("hold:cross+circle@1.0")!.key])
        XCTAssertEqual(events, [], "the feel is the confirmation: no `gesture-confirmed` on top")
        places = []
        f.receive(.init(buttons: [.triangle]), at: 5)
        f.receive(.init(), at: 5.05)
        XCTAssertEqual(places, ["base.triangle"])
    }

    // MARK: triggers

    func testGlobalsRestingTriggerIsEveryAppsUnlessItSetsItsOwn() throws {
        let clock = ConnectionClock()
        var frames: [HapticFrame] = []
        let playback = HapticPlayback(scheduler: clock.scheduler, gapMS: 60, sendDelayMS: 900, startDelayMS: 0, stopDelayMS: 0,
                                      motorPlayer: nil, rumbleScale: 1, write: { frames.append($0); return true })
        playback.resume(enabled: true)
        defer { playback.suspend(); Configuration.live = .builtIn }
        let wall = try XCTUnwrap(try HapticPresets.builtIn.preset(named: "damped-wall").triggerBytes())
        let off = [UInt8](repeating: 0, count: 11)
        let c = ConfigFixture.value(#""triggerEffects":{"global":{"r2":"damped-wall"},"apps":{"com.example.game":{"r2":"off"}}}"#)
        playback.front(app: "com.example.other", in: c)
        XCTAssertEqual(frames.last?.right, wall)
        playback.front(app: nil, in: c)
        XCTAssertEqual(frames.last?.right, wall)
        playback.front(app: "com.example.game", in: c)
        XCTAssertEqual(frames.last?.right, off, "the App's own 关 wins over Global")
    }
}
