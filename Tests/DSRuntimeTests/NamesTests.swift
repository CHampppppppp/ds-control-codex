import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// CFG-CORE: the name tables. Each built-in event plays what its call site played before the tables; a name added in a
/// part outside `Names.contributions` is found and played without touching any central file.
final class NamesTests: XCTestCase {
    /// What each call site named before CFG-CORE (cue, priority), copied from the code at 024e81a.
    private let before: [String: (cue: String, priority: HapticPlayback.Priority)] = [
        "desktop-on": ("toggle-on", .toggle), "desktop-off": ("toggle-off", .toggle),
        "sticks-on": ("toggle-on", .toggle), "sticks-off": ("toggle-off", .toggle), "self-test": ("toggle-on", .toggle),
        "speech-enter": ("speech-enter", .speechEnter), "speech-release": ("speech-release", .release),
        "speech-estimated": ("speech-estimated", .estimated), "macro-layer": ("macro-texture", .layer),
        "return-armed": ("click", .layer),
        "handoff-away": ("toggle-on", .toggle), "handoff-home": ("toggle-off", .toggle), "handoff-refused": ("tutorial-fail", .toggle),
        "memo-recording-on": ("toggle-on", .toggle), "memo-recording-off": ("toggle-off", .toggle), "memo-failed": ("tutorial-fail", .toggle),
        "app-summon": ("summon", .layer), "app-dismiss": ("dismiss", .layer),
        "agent-done": ("agent-done", .agent), "agent-approval": ("agent-approval", .agent), "agent-error": ("agent-error", .agent),
        "page-tutorial-tick": ("tutorial-tick", .layer), "page-tutorial-success": ("tutorial-success", .layer),
        "page-tutorial-fail": ("tutorial-fail", .layer), "page-tutorial-clear": ("tutorial-clear", .layer),
        "page-speech-release": ("speech-release", .layer),
        "wheel-pick": ("tick", .layer), "wheel-folder": ("tick", .layer),
    ]

    func testBuiltInEventsPlayWhatTheirCallSitesPlayed() {
        let table = Names.table
        for (event, expected) in before {
            let entry = table.events[event]
            XCTAssertEqual(entry?.cue, expected.cue, event)
            XCTAssertEqual(entry?.priority, expected.priority, event)
        }
        for cue in WebCue.allCases { XCTAssertEqual(table.events[cue.event]?.cue, cue.event) }
        for kind in ReminderKind.allCases { XCTAssertEqual(table.events["reminder-" + kind.rawValue]?.cue, "reminder-" + kind.rawValue) }
        // Every page cue the bridge accepts has its event.
        for name in PageBridge.pageHaptics { XCTAssertNotNil(table.events["page-" + name], name) }
    }
    func testCueTableHasEveryPresetAndEveryGrainCueAndNoDuplicates() {
        let table = Names.table
        XCTAssertEqual(table.duplicates, [])
        for name in HapticPresets.builtIn.names { XCTAssertNotNil(table.cues[name], name) }
        for name in ["tick", "summon", "dismiss"] + WebCue.allCases.map(\.event) + ReminderKind.allCases.map({ "reminder-" + $0.rawValue }) {
            guard case .grains? = table.cues[name]?.kind else { return XCTFail("\(name) is not a grain cue") }
        }
        XCTAssertEqual(Configuration.validatedCueName("tick"), "tick")
        XCTAssertNil(Configuration.validatedCueName("no-such-cue"))
    }
    /// The grains an event renders are the samples the old functions rendered.
    func testGrainCuesRenderTheSameSamples() throws {
        let events = HapticEvents()
        var played: [([Float], [Float])] = []
        events.enabled = { true }; events.forwarding = { false }
        events.feel = { ("wood", 0.8) }
        events.playCoils = { played.append(($0, $1)); return true }
        events.playPreset = { _, _ in XCTFail("not a preset"); return false }

        XCTAssertTrue(events.emit("wheel-pick", pan: 0.5))
        XCTAssertTrue(events.emit("app-summon"))
        XCTAssertTrue(events.emit("app-dismiss"))
        XCTAssertTrue(events.emit(WebCue.detent.event, pan: -0.3))
        let seconds = try XCTUnwrap(events.emitTimed("reminder-water"))
        let expected = [VoiceCoilHaptics.tick(feel: "wood", strength: 0.8, pan: 0.5), VoiceCoilHaptics.summon(strength: 0.8),
                        VoiceCoilHaptics.dismiss(strength: 0.8), VoiceCoilHaptics.web(.detent, feel: "wood", strength: 0.8, pan: -0.3),
                        ReminderCues.cue(.water, strength: 0.8)]
        XCTAssertEqual(played.count, expected.count)
        for (got, want) in zip(played, expected) { XCTAssertEqual(got.0, want.L); XCTAssertEqual(got.1, want.R) }
        XCTAssertEqual(seconds, Double(expected[4].L.count) / 48_000)
    }
    /// Grains stay silent with haptics off and while the other Mac drives the controller (as each call site checked).
    func testGrainCuesAreGatedLikeTheCallSites() {
        let events = HapticEvents()
        var played = 0
        events.feel = { ("rubber", 1) }
        events.playCoils = { _, _ in played += 1; return true }
        events.enabled = { false }; events.forwarding = { false }
        XCTAssertFalse(events.emit("app-summon"))
        events.enabled = { true }; events.forwarding = { true }
        XCTAssertFalse(events.emit("app-summon"))
        XCTAssertEqual(played, 0)
        var presets: [(String, HapticPlayback.Priority)] = []
        events.playPreset = { presets.append(($0, $1)); return true }
        XCTAssertTrue(events.emit("handoff-refused"))
        XCTAssertEqual(presets.first?.0, "tutorial-fail"); XCTAssertEqual(presets.first?.1, .toggle)
    }
    func testUnknownEventIsLoggedAndNotPlayed() {
        let events = HapticEvents()
        var logged: [String] = []
        events.log = { logged.append($0) }
        events.playPreset = { _, _ in XCTFail(); return true }
        XCTAssertFalse(events.emit("no-such-event"))
        XCTAssertEqual(logged.count, 1)
    }
    /// Acceptance 5: a new event is one entry in a domain's part; nothing central changes.
    func testANewEventInADomainPartIsFoundAndPlayed() {
        let domain = Names(events: [.init(name: "example-new-event", cue: "tick")])
        let events = HapticEvents()
        events.table = Names.Table(Names.contributions + [domain])
        var played = 0
        events.enabled = { true }; events.forwarding = { false }; events.feel = { ("rubber", 1) }
        events.playCoils = { _, _ in played += 1; return true }
        XCTAssertTrue(events.emit("example-new-event"))
        XCTAssertEqual(played, 1)
        XCTAssertEqual(events.table.duplicates, [])
        // A part that repeats a name is caught.
        XCTAssertEqual(Names.Table(Names.contributions + [Names(events: [.init(name: "app-summon", cue: "tick")])]).duplicates, ["event:app-summon"])
        XCTAssertEqual(Names.Table([Names(events: [.init(name: "x", cue: "missing")])]).duplicates, ["missing-cue:x"])
    }
}
