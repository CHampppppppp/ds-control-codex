// CFG-HAPTIC 验证方案 §2.8 第 2–4 条：校验整份拒收、往返逐样本一致、复制品等于原提示、路由（换提示 / 关掉 / 力度 /
// HapticPlayback 发起的事件 / 另一台 Mac 接管）、AHAP 层等于素材检查读出的 AHAPWaveform.render 结果（测试包不依赖
// AHAPConversion，Package.swift 不动，所以经 `Assets.coil` 比）。
import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class HapticCueLibraryTests: XCTestCase {
    static func config(_ haptics: String) throws -> Configuration {
        try Configuration.validated(Data(("{\"schemaVersion\":1,\"haptics\":" + haptics + "}").utf8))
    }
    func rejected(_ haptics: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
        do { _ = try Self.config(haptics); XCTFail("应该拒收：\(haptics)", file: file, line: line); return nil }
        catch { return "\(error)" }
    }
    static let grains = #"{"layers":[{"grains":[{"freq":120,"duration":0.1,"decay":0.03,"amp":0.6,"pan":0}]}]}"#

    // MARK: 校验

    func testOutOfRangeAndUnknownAreRefusedWhole() {
        _ = rejected(#"{"cues":{"a":{"layers":[{"grains":[{"freq":5,"duration":0.1,"decay":0.03,"amp":0.6,"pan":0}]}]}}}"#)
        _ = rejected(#"{"cues":{"a":{"layers":[{"grains":[{"freq":120,"duration":0.1,"decay":0.03,"amp":1.6,"pan":0}]}]}}}"#)
        _ = rejected(#"{"cues":{"a":{"layers":[{"grains":[{"freq":120,"duration":0.1,"decay":0.03,"amp":0.6,"pan":0,"wobble":1}]}]}}}"#)
        _ = rejected(#"{"cues":{"a":{"layers":[{"hits":[{"kind":"impact","material":"jelly","amp":0.5,"pan":0}]}]}}}"#)
        _ = rejected(#"{"cues":{"Bad Name":"# + Self.grains + "}}")
        _ = rejected(#"{"cues":{"toggle-on":"# + Self.grains + "}}")
        _ = rejected(#"{"cues":{"a":{"layers":[]}}}"#)
        _ = rejected(#"{"cues":{"a":{"layers":[{"grains":[],"hits":[]}]}}}"#)
        _ = rejected(#"{"events":{"no-such-event":{"cue":"click"}}}"#)
        _ = rejected(#"{"events":{"app-summon":{"cue":"missing"}}}"#)
        _ = rejected(#"{"events":{"app-summon":{"gain":2}}}"#)
        _ = rejected(#"{"materials":{"motor":{"freq":100,"freqEnd":80,"decay":0.02,"noise":0,"duration":0.05}}}"#)
        _ = rejected(#"{"feel":"jelly"}"#)
        let layers = (0..<17).map { _ in #"{"grains":[{"freq":120,"duration":0.1,"decay":0.03,"amp":0.6,"pan":0}]}"# }.joined(separator: ",")
        _ = rejected(#"{"cues":{"a":{"layers":["# + layers + "]}}}")
    }

    func testDesktopOnCanBeChangedButNotSwitchedOff() throws {
        XCTAssertNotNil(rejected(#"{"events":{"desktop-on":{"enabled":false}}}"#)?.contains("不能关"))
        XCTAssertEqual(try Self.config(#"{"events":{"desktop-on":{"cue":"summon"}}}"#).haptics.events["desktop-on"]?.cue, "summon")
    }

    func testOverThreeSecondsIsRefused() {
        let error = rejected(#"{"cues":{"a":{"layers":[{"at":2.5,"grains":[{"freq":120,"duration":0.8,"decay":0.03,"amp":0.6,"pan":0}]}]}}}"#)
        XCTAssert(error?.contains("超过 3 秒") == true, "the refusal names the limit: " + (error ?? ""))
    }

    func testTriggerOnlyPresetsCannotBeAnEventsCue() {
        let triggerOnly = HapticPresets.builtIn.names.first { (try? HapticPresets.builtIn.preset(named: $0))?.pulses.isEmpty == true && Names.table.cues[$0] != nil }!
        XCTAssert(rejected(#"{"events":{"app-summon":{"cue":""# + triggerOnly + #""}}}"#)?.contains("只有扳机") == true)
        XCTAssertFalse(HapticCueRouting.builtInCoilCues.contains(triggerOnly))
    }

    func testMissingAssetIsRefused() {
        XCTAssertNotNil(rejected(#"{"cues":{"a":{"layers":[{"asset":"assets/haptics/none.wav"}]}}}"#))
    }

    // MARK: 往返

    func testUserCueSurvivesWritingAndReading() throws {
        let text = #"""
        {"materials":{"glass-2":{"freq":900,"freqEnd":700,"decay":0.02,"noise":0.1,"duration":0.08,"partial":2.7}},
         "voicing":{"lowHz":60},
         "cues":{"boom":{"label":"爆炸","layers":[
            {"grains":[{"freq":60,"freqEnd":30,"duration":0.4,"attack":0.01,"decay":0.2,"amp":1.2,"pan":0,"noise":0.4}],"seed":5},
            {"at":0.1,"hits":[{"kind":"impact","material":"glass-2","amp":0.5,"pan":0.3,"pitch":1.2},{"kind":"tap","amp":0.3,"pan":-1,"delay":0.05}],"followPan":true},
            {"at":0.2,"clip":{"name":"Rain","duration":1,"gain":2.5,"attack":0.1,"release":0.2,"releaseCurve":2,"panStart":-1,"panEnd":1,
                              "source":{"kind":"noise","freqStart":200,"freqEnd":80,"q":3,"amRate":4,"amDepth":0.5}}},
            {"at":0.4,"pulses":[{"atMS":0,"durationMS":40,"strong":200,"weak":0},{"atMS":60,"durationMS":30,"strong":0,"weak":180}],"muted":true}]}},
         "events":{"app-summon":{"cue":"boom","gain":0.8},"web-detent":{"enabled":false}}}
        """#
        let config = try Self.config(text)
        let again = try Configuration.validated(config.encoded(differencesOnly: true))
        XCTAssertEqual(again.haptics.cues, config.haptics.cues)
        XCTAssertEqual(again.haptics.materials, config.haptics.materials)
        XCTAssertEqual(again.haptics.events, config.haptics.events)
        XCTAssertEqual(again.haptics.voicing.lowHz, 60)
        let render = { (h: Configuration.Haptics) in
            try HapticCueRouting.render(cue: "boom", feel: "glass-2", strength: 1, pan: 0.5, haptics: h)
        }
        let a = try render(config.haptics), b = try render(again.haptics)
        XCTAssertEqual(a.L, b.L); XCTAssertEqual(a.R, b.R)
        XCTAssert(a.L.allSatisfy { abs($0) <= 1 })
        XCTAssertLessThanOrEqual(a.L.count, Int(HapticLimits.cueSeconds * 48_000))
    }

    func testDefaultConfigurationWritesNothingForHaptics() throws {
        let data = try Configuration.builtIn.encoded(differencesOnly: true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"cues\""))
    }

    // MARK: 复制品

    func testCopiesPlayWhatTheOriginalsPlay() throws {
        let haptics = Configuration.Haptics()
        var copies = 0
        for name in HapticCueRouting.builtInCoilCues where name != "dismiss" {
            guard let copy = HapticBuiltInCues.definition(name) else { continue }
            copies += 1
            // The copy goes through the configuration's JSON and back, as a saved copy does.
            let parsed = try HapticCueParser.cue(try HapticStudio.json(HapticCueJSON.cue(copy)), "cue")
            XCTAssertEqual(parsed, copy, name)
            // test-slim: two of the six feel × pan pairs (a coil feel panned left, the motor feel right) — the copy is the
            // same cue, so one pair that differs in both already shows it renders alike.
            for (feel, pan) in [("rubber", -1.0), ("motor", 0.6)] { do {
                let original = try HapticCueRouting.render(cue: name, feel: feel, strength: 0.8, pan: pan, haptics: haptics)
                let played = try HapticCueRenderer(materials: haptics.allMaterials, voicing: haptics.voicing, feel: feel, strength: 0.8, pan: pan).render(parsed)
                // The tick's buffer is the grain's length rounded up; when that is a whole number of samples the copy
                // has one more, past the grain's end (design 2.3).
                let extra = name == "tick" || name == "web-select" ? played.L.count - original.L.count : 0
                XCTAssert((0...1).contains(extra), name)
                XCTAssertEqual(Array(played.L.prefix(original.L.count)), original.L, "\(name) \(feel) \(pan)")
                XCTAssertEqual(Array(played.R.prefix(original.R.count)), original.R, "\(name) \(feel) \(pan)")
                XCTAssertEqual(played.L.count, original.L.count + extra, name)
            } }
        }
        XCTAssertGreaterThan(copies, 20)
    }

    // MARK: 路由

    final class Fake {
        var coils: [(L: [Float], R: [Float])] = []
        var presets: [String] = []
        var forwarding = false
        let events = HapticEvents()
        init(_ haptics: Configuration.Haptics) {
            events.enabled = { true }
            events.forwarding = { [unowned self] in forwarding }
            events.feel = { ("rubber", 1) }
            events.haptics = { haptics }
            events.log = { _ in }
            events.playCoils = { [unowned self] in coils.append(($0, $1)); return true }
            events.playPreset = { [unowned self] name, _ in
                presets.append(name)
                guard let preset = try? HapticPresets.builtIn.preset(named: name),
                      let sound = HapticCueRouting.sound(for: preset, feel: "rubber", strength: 1) else { return false }
                coils.append((sound.L, sound.R))
                return true
            }
        }
    }
    func withRouting<T>(_ haptics: Configuration.Haptics, _ body: () throws -> T) rethrows -> T {
        let saved = HapticCueRouting.haptics
        HapticCueRouting.haptics = { haptics }
        defer { HapticCueRouting.haptics = saved }
        return try body()
    }

    func testAnEventPlaysTheCueTheTableGivesIt() throws {
        let haptics = try Self.config(#"{"cues":{"mine":"# + Self.grains + #"},"events":{"app-summon":{"cue":"mine"},"web-wall":{"cue":"click"},"desktop-on":{"cue":"mine","gain":0.5}}}"#).haptics
        let fake = Fake(haptics)
        try withRouting(haptics) {
            // grains event → the user's cue
            XCTAssertNotNil(fake.events.emitTimed("app-summon"))
            let mine = try HapticCueRouting.render(cue: "mine", feel: "rubber", strength: 1, pan: 0, haptics: haptics)
            XCTAssertEqual(fake.coils.last?.L, mine.L)
            // grains event → a preset cue, rendered with the feel
            XCTAssertNotNil(fake.events.emitTimed("web-wall"))
            let click = try HapticCueRouting.render(cue: "click", feel: "rubber", strength: 1, pan: 0, haptics: haptics)
            XCTAssertEqual(fake.coils.last?.L, click.L)
            // preset event → still through HapticPlayback, the player sounds the user's cue at half strength
            XCTAssertNotNil(fake.events.emitTimed("desktop-on"))
            XCTAssertEqual(fake.presets.last, "toggle-on")
            let half = try HapticCueRouting.render(cue: "mine", feel: "rubber", strength: 0.5, pan: 0, haptics: haptics)
            XCTAssertEqual(fake.coils.last?.L, half.L)
            // the same preset played for another event keeps its own sound
            XCTAssertNotNil(fake.events.emitTimed("sticks-on"))
            let toggle = VoiceCoilHaptics.render(try HapticPresets.builtIn.preset(named: "toggle-on"), feel: "rubber", strength: 1)
            XCTAssertEqual(fake.coils.last?.L, toggle.L)
        }
    }

    func testSwitchedOffEventsStaySilent() throws {
        let haptics = try Self.config(#"{"events":{"web-wall":{"enabled":false},"handoff-away":{"enabled":false}}}"#).haptics
        let fake = Fake(haptics)
        withRouting(haptics) {
            XCTAssertNil(fake.events.emitTimed("web-wall"))
            XCTAssertNil(fake.events.emitTimed("handoff-away"))
            XCTAssert(fake.coils.isEmpty && fake.presets.isEmpty)
        }
    }

    func testStrengthScalesAGrainsEvent() throws {
        let haptics = try Self.config(#"{"events":{"web-wall":{"gain":0.5}}}"#).haptics
        let fake = Fake(haptics)
        _ = fake.events.emitTimed("web-wall", pan: 0.3)
        XCTAssertEqual(fake.coils.last?.L, VoiceCoilHaptics.web(.wall, feel: "rubber", strength: 0.5, pan: 0.3).L)
    }

    func testHapticPlaybacksOwnPlaysFollowTheTable() throws {
        let haptics = try Self.config(#"{"cues":{"mine":"# + Self.grains + #"},"events":{"speech-enter":{"cue":"mine"},"agent-done":{"enabled":false}}}"#).haptics
        try withRouting(haptics) {
            let enter = try HapticPresets.builtIn.preset(named: "speech-enter")
            let sound = HapticCueRouting.sound(for: enter, feel: "rubber", strength: 1)
            XCTAssertEqual(sound?.L, try HapticCueRouting.render(cue: "mine", feel: "rubber", strength: 1, pan: 0, haptics: haptics).L)
            XCTAssertEqual(sound.map { $0.ms }, Double(sound?.L.count ?? 0) / 48)
            XCTAssertNil(HapticCueRouting.sound(for: try HapticPresets.builtIn.preset(named: "agent-done"), feel: "rubber", strength: 1))
            // an event that asked for the preset itself is the one that counts
            let toggle = try HapticPresets.builtIn.preset(named: "toggle-on")
            let asSticks = HapticCueRouting.playing(event: "sticks-on", preset: "toggle-on") { HapticCueRouting.sound(for: toggle, feel: "rubber", strength: 1) }
            XCTAssertEqual(asSticks?.L, VoiceCoilHaptics.render(toggle, feel: "rubber", strength: 1).L)
        }
    }

    func testAnotherMacDrivingTheControllerSilencesGrains() throws {
        let fake = Fake(Configuration.Haptics())
        fake.forwarding = true
        XCTAssertNil(fake.events.emitTimed("web-wall"))
        XCTAssert(fake.coils.isEmpty)
    }

    // MARK: 素材（AHAP / wav）

    func testAnAHAPLayerIsWhatAHAPWaveformRenders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("haptic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try HapticStudio.folder(root)
        let ahap = Data(#"{"Pattern":[{"Event":{"EventType":"HapticTransient","Time":0,"EventParameters":[{"ParameterID":"HapticIntensity","ParameterValue":0.8}]}},{"Event":{"EventType":"HapticContinuous","Time":0.1,"EventDuration":0.3}}]}"#.utf8)
        try ahap.write(to: folder.appendingPathComponent("pop.ahap"))
        let saved = Assets.shared; Assets.shared = Assets(root: root); defer { Assets.shared = saved }
        let haptics = try Self.config(#"{"cues":{"pop":{"layers":[{"asset":"assets/haptics/pop.ahap","gain":0.5}]}}}"#).haptics
        let expected = try Assets(root: root).coil("assets/haptics/pop.ahap")
        XCTAssertGreaterThan(expected.L.count, 4800)
        XCTAssert(expected.L.contains { $0 != 0 })
        let played = try HapticCueRouting.render(cue: "pop", feel: "rubber", strength: 1, pan: 0, haptics: haptics)
        XCTAssertEqual(played.L.count, expected.L.count)
        XCTAssertEqual(played.L, expected.L.map { max(-1, min(1, $0 * 0.5)) })
    }


    func testRenderSummaryIsPeaksPerTenMilliseconds() {
        let summary = HapticStudio.summary(([Float](repeating: 0.5, count: 960) + [-0.9], [Float](repeating: 0, count: 961)))
        XCTAssertEqual(summary["left"] as? [Double], [0.5, 0.5, Double(Float(0.9))])
        XCTAssertEqual(summary["seconds"] as? Double ?? 0, 961.0 / 48_000, accuracy: 1e-9)
    }
}
