import DSBase
import DSProtocol
import Foundation
import PAL
import PALTesting
import VoiceCoil
import WebWire
import XCTest
@testable import DSAudio
@testable import DSConfig
@testable import DSRuntime
@testable import PickCore
@testable import DSTesting

/// Agent actions while this Mac's controller is away (2026-12-03 maintainer decision, work.md §4 and §11): refused
/// `CONTROLLER_AWAY` when the tier or the stillness guard needs the controller; unattended full-auto (direct, guard
/// off) goes ahead without cues and says so once per session; a cue that fails with the controller here is a playback
/// failure.
final class PickControllerAwayTests: XCTestCase {
    typealias Harness = AgentPickHarness

    func setUp(_ h: Harness, _ agent: Configuration.Agent, here: Bool, lead: Double = 0) {
        h.setConfirmed(agent)
        h.service.timing.directLead = lead
        h.service.timing.directLinger = 0
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
        h.service.pickList(refresh: false) { _ in }
        h.service.controllerHere = { here }
    }

    var awayReason: String { AgentPickService.cliMsg("cli.pick.err.controllerAway.error") }
    var unattendedNote: String { AgentPickService.cliMsg("cli.pick.controllerAway.unattended.status") }

    func press(_ h: Harness) -> CLIPickOutcome? {
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.runTimers()
        return out
    }

    func assertAway(_ out: CLIPickOutcome?, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .refused(code, reason, _, _) = out else {
            return XCTFail("expected CONTROLLER_AWAY, got \(String(describing: out))", file: file, line: line)
        }
        XCTAssertEqual(code, "CONTROLLER_AWAY", file: file, line: line)
        XCTAssertEqual(reason, awayReason, file: file, line: line)
    }

    // MARK: The decision

    func testTheVerdictIsDecidedByTierAndGuard() {
        typealias V = PickPreflight.ControllerVerdict
        XCTAssertEqual(PickPreflight.controller(present: true, tier: .confirm, stillnessGuard: true), V.here)
        XCTAssertEqual(PickPreflight.controller(present: false, tier: .confirm, stillnessGuard: false), V.away)
        XCTAssertEqual(PickPreflight.controller(present: false, tier: .guide, stillnessGuard: false), V.away)
        XCTAssertEqual(PickPreflight.controller(present: false, tier: .direct, stillnessGuard: true), V.away)
        XCTAssertEqual(PickPreflight.controller(present: false, tier: .direct, stillnessGuard: false), V.unattended)
        XCTAssertEqual(PickPreflight.controller(present: false, tier: nil, stillnessGuard: true), V.away)
        XCTAssertEqual(PickPreflight.controller(present: false, tier: nil, stillnessGuard: false), V.unattended,
                       "a page not read yet is decided again once its tier is known")
        XCTAssertEqual(PickRegistry.refusalHints["CONTROLLER_AWAY"], "cli.pick.controllerAway.hint")
    }

    // MARK: Away and the controller is needed: refused before anything is announced

    func testConfirmTierWithTheControllerAwayIsRefusedAndNothingIsAnnounced() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .confirm), here: false)
        assertAway(press(h))
        XCTAssertTrue(h.announcements.isEmpty, "nothing announced")
        XCTAssertTrue(h.cues.isEmpty, "no cue tried")
        XCTAssertTrue(h.ax.activated.isEmpty)
        XCTAssertNil(h.service.active)
        XCTAssertFalse(h.logs.contains { $0.contains("agent-pick-") }, "not reported as a cue that failed")
    }

    func testGuideTierScrollWithTheControllerAwayIsRefused() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .guide), here: false)
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1, why: "看下面")) { out = $0 }
        h.runTimers()
        assertAway(out)
        XCTAssertTrue(h.announcements.isEmpty)
        XCTAssertTrue(h.nativeScrolls.isEmpty)
    }

    func testDirectWithTheGuardOnAndTheControllerAwayIsRefused() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .direct), here: false)
        assertAway(press(h))
        XCTAssertTrue(h.announcements.isEmpty)
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    func testBringingTheTargetForwardWithTheControllerAwayIsRefusedBeforeItShows() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .direct), here: true)
        h.front = (77, "com.apple.finder", "Finder")
        h.service.controllerHere = { false }
        var result: Result<Void, CLIPickListError>?
        h.service.ensureFrontmost(target: (42, "com.anthropic.claudefordesktop", "Claude")) { result = $0 }
        guard case .failure(let err) = result else { return XCTFail("expected a refusal, got \(String(describing: result))") }
        XCTAssertEqual(err.code, "CONTROLLER_AWAY")
        XCTAssertTrue(h.announcements.isEmpty)
    }

    // MARK: Away, full-auto: unattended

    func testFullAutoWithTheControllerAwayActsWithoutCuesAndSaysSoOncePerSession() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .direct, stillnessGuard: false), here: false)
        guard case .acted(_, let first, _, _, _, _, _, _) = press(h) else { return XCTFail("expected acted") }
        XCTAssertEqual(h.ax.activated, [1], "performed")
        XCTAssertTrue(h.cues.isEmpty, "no haptic cue")
        XCTAssertEqual(h.announcements.count, 1, "still announced (highlight, glow)")
        XCTAssertEqual(first.actionNotes.filter { $0 == unattendedNote }.count, 1, "said in the reply")
        let logLine = L10n.t("app.agentPick.log.controllerAwayUnattended.status")
        XCTAssertEqual(h.logs.filter { $0 == logLine }.count, 1, "and in the log")

        guard case .acted(_, let second, _, _, _, _, _, _) = press(h) else { return XCTFail("expected acted") }
        XCTAssertFalse(second.actionNotes.contains(unattendedNote), "once per session")
        XCTAssertEqual(h.logs.filter { $0 == logLine }.count, 1)

        var scrolled: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1, why: nil)) { scrolled = $0 }
        h.runTimers()
        guard case .scrolled(_, _, _, _, _, _, let snap) = scrolled else { return XCTFail("expected scrolled, got \(String(describing: scrolled))") }
        XCTAssertFalse(snap?.readNotes.contains(unattendedNote) == true)
        XCTAssertFalse(h.nativeScrolls.isEmpty)

        // A new control session says it again.
        h.service.controllerSessionStarted()
        guard case .acted(_, let third, _, _, _, _, _, _) = press(h) else { return XCTFail("expected acted") }
        XCTAssertTrue(third.actionNotes.contains(unattendedNote))
        XCTAssertTrue(h.cues.isEmpty)
    }

    // MARK: Here, but the cue does not play

    func testACueThatFailsWithTheControllerHereIsAPlaybackFailureWithItsReason() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .direct, stillnessGuard: false), here: true)
        h.cueWorks = false
        h.service.cueFailureReason = { _ in "cli.pick.cueReason.hapticsOff.label" }
        guard case let .refused(code, reason, _, _) = press(h) else { return XCTFail("expected refused") }
        XCTAssertEqual(code, "NOT_PICKABLE")
        let why = AgentPickService.cliMsg("cli.pick.cueReason.hapticsOff.label")
        XCTAssertEqual(reason, AgentPickService.cliMsg("cli.pick.err.cuePlayback.error", ["reason": why]))
        XCTAssertNotEqual(reason, awayReason)
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    // MARK: The controller leaves while the action waits

    func holdThenLeave(_ h: Harness) -> () -> CLIPickOutcome? {
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        XCTAssertNotNil(h.service.hold, "held while the person works")
        XCTAssertNil(out)
        h.service.controllerHere = { false }
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        h.runTimers(maxDelay: PickRegistry.personQuietSeconds + 0.5)
        return { out }
    }

    func testTheControllerLeavingDuringAHoldRefusesTheReleaseWhenItIsNeeded() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .direct), here: true, lead: 0.12)
        let out = holdThenLeave(h)
        assertAway(out())
        XCTAssertTrue(h.ax.activated.isEmpty, "nothing performed")
    }

    func testTheControllerLeavingDuringAHoldGoesOnUnattendedWhenFullAuto() throws {
        let h = try Harness()
        setUp(h, Configuration.Agent(tier: .direct, stillnessGuard: false), here: true, lead: 0.12)
        let out = holdThenLeave(h)
        guard case .acted(_, let element, _, _, _, _, _, _) = out() else { return XCTFail("expected acted, got \(String(describing: out()))") }
        XCTAssertEqual(h.ax.activated, [1])
        XCTAssertTrue(element.actionNotes.contains(unattendedNote))
        XCTAssertFalse(h.cues.map(\.0).contains(.release), "no cue once the controller left")
    }
}
