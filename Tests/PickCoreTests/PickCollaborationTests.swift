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

/// PICK-EGO collaboration (work.md §11): the person's activity never stops the Agent. An Agent action is held while the
/// person works and released once they are still; the person's changes reach the Agent on its next call ("same page").
final class PickCollaborationTests: XCTestCase {
    typealias Harness = AgentPickHarness

    func direct(_ h: Harness, lead: Double = 0.12) {
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = lead
        h.service.timing.directLinger = 0
    }

    /// The Agent's earlier call: what the person does after it is news to the Agent.
    func agentCalled(_ h: Harness) {
        h.service.pickPersonChanges { _ in }
    }

    func quiet(_ h: Harness) {
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        h.runTimers(maxDelay: PickRegistry.personQuietSeconds + 0.5)
    }

    // MARK: Hold until the person is still

    func testPersonInputDuringTheDelayHoldsTheActionThenReleasesItAfterQuiet() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        var progress: [String] = []
        h.service.pickAct(.init(ids: ["1:0"], action: "press"), onProgress: { progress.append($0) }) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        XCTAssertTrue(h.ax.activated.isEmpty, "held while the person works")
        XCTAssertEqual(h.cues.map(\.0), [.act, .hold], "the hold is felt once")
        XCTAssertTrue(progress.contains(AgentPickService.cliMsg("cli.pick.progress.held.status")), "the Agent sees it is waiting")
        XCTAssertTrue(h.logs.contains(L10n.t("pick.log.hold.start.status")))

        // The person moves again before the quiet period ends: the timer is armed again, no release yet.
        h.clock.addTimeInterval(1.0)
        h.service.personInput()
        h.runTimers(maxDelay: 2)
        XCTAssertNil(out)
        XCTAssertFalse(h.cues.map(\.0).contains(.release))

        quiet(h)
        XCTAssertEqual(h.cues.map(\.0).filter { $0 == .hold || $0 == .release }, [.hold, .release])
        XCTAssertEqual(h.ax.activated, [1], "performed once the person was still")
        guard case .acted = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertNil(h.service.hold)
    }

    func testNoPersonInputNoHold() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.runTimers(maxDelay: 0.15)
        XCTAssertEqual(h.ax.activated, [1])
        XCTAssertFalse(h.cues.map(\.0).contains(.hold))
        guard case .acted = out else { return XCTFail("expected acted, got \(String(describing: out))") }
    }

    func testThePersonWorkingUntilTheDeadlineHandsTheActionBackUndone() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        agentCalled(h)
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        // Continuous input: every quiet check finds the person still working; then the deadline.
        for _ in 0..<5 {
            h.clock.addTimeInterval(1.0)
            h.service.personInput()
            h.runTimers(maxDelay: 2)
        }
        XCTAssertNil(out)
        h.runTimers()
        guard case let .refused(code, reason, _, _) = out else { return XCTFail("expected PERSON_BUSY, got \(String(describing: out))") }
        XCTAssertEqual(code, "PERSON_BUSY")
        XCTAssertEqual(reason, AgentPickService.personBusy().reason)
        XCTAssertTrue(h.ax.activated.isEmpty, "nothing performed")
        XCTAssertEqual(h.cues.last?.0, .handBack)
        XCTAssertTrue(h.logs.contains(L10n.t("pick.log.hold.busy.status")))
        // The hand-back says what the person did meanwhile.
        var changes: CLIPickPersonChanges?
        h.service.pickPersonChanges { changes = $0 }
        XCTAssertEqual(changes?.inputCount, 6)
        XCTAssertNotNil(changes?.delta, "read once, against the Agent's last snapshot")
    }

    func testTheTargetChangingDuringTheHoldRefusesChangedByPersonAndPerformsNothing() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        agentCalled(h)
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        // The person closed the panel the button was in.
        h.ax.probeVerdict = .gone
        quiet(h)
        guard case let .refused(code, reason, _, _) = out else { return XCTFail("expected CHANGED_BY_PERSON, got \(String(describing: out))") }
        XCTAssertEqual(code, "CHANGED_BY_PERSON")
        XCTAssertTrue(reason.contains(AgentPickService.cliMsg("cli.pick.changed.gone.label")), reason)
        XCTAssertTrue(h.ax.activated.isEmpty)
        XCTAssertEqual(Array(h.cues.map(\.0).suffix(2)), [.release, .handBack], "released, checked once, handed back")
        // The person's diff for the refusal.
        h.ax.refreshAnswer = pickSnapshot([CGRect(x: 320, y: 120, width: 140, height: 32)], identities: [2], labels: ["Session B"])
        var changes: CLIPickPersonChanges?
        h.service.pickPersonChanges { changes = $0 }
        XCTAssertEqual(changes?.delta?.removedCount, 2)
    }

    func testAMovedTargetIsAChangeToo() {
        let was = PickRect(CGRect(x: 10, y: 10, width: 50, height: 20))
        XCTAssertNil(AgentPickService.heldProbe(.live(was), was: was))
        XCTAssertEqual(AgentPickService.heldProbe(.live(PickRect(CGRect(x: 10, y: 60, width: 50, height: 20))), was: was)?.code,
                       "CHANGED_BY_PERSON")
        XCTAssertEqual(AgentPickService.heldProbe(.disabled, was: was)?.code, "CHANGED_BY_PERSON")
    }

    func testTheFrontAppChangedDuringTheHoldIsAChange() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        h.front = (77, "com.apple.Notes", "Notes")
        h.service.frontmostDidChange()
        XCTAssertNil(out, "a held action is not refused when the person switches apps: it is checked at release")
        quiet(h)
        guard case let .refused(code, reason, _, _) = out else { return XCTFail("expected CHANGED_BY_PERSON, got \(String(describing: out))") }
        XCTAssertEqual(code, "CHANGED_BY_PERSON")
        XCTAssertTrue(reason.contains("Notes"), reason)
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    func testTakeoverDuringTheHoldStopsItWithNothingPerformed() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        _ = h.feed(DesktopInput.Snapshot())
        guard case let .refused(code, _, _, _) = out else { return XCTFail("expected TAKEOVER, got \(String(describing: out))") }
        XCTAssertEqual(code, "TAKEOVER")
        XCTAssertNil(h.service.hold)
        XCTAssertTrue(h.logs.contains(L10n.t("pick.log.hold.stopped.status")))
        h.clock.addTimeInterval(60)
        h.runTimers()
        h.runTimers()
        XCTAssertTrue(h.ax.activated.isEmpty, "nothing performed after the takeover")
    }

    func testCancelDuringTheHoldStopsIt() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        XCTAssertTrue(h.service.pickCancel())
        guard case let .refused(code, _, _, _) = out else { return XCTFail("expected DECLINED, got \(String(describing: out))") }
        XCTAssertEqual(code, "DECLINED")
        quiet(h)
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    /// The controller's confirm and decline of a pending request are the person answering the Agent, not the person
    /// working: approving goes ahead at once.
    func testConfirmAndDeclineOnTheControllerAreNotPersonInput() throws {
        let h = try Harness()   // confirm tier
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertNil(h.service.person.lastInput)
        XCTAssertEqual(h.ax.activated, [1])
        XCTAssertFalse(h.cues.map(\.0).contains(.hold))
        guard case .acted = out else { return XCTFail("expected acted, got \(String(describing: out))") }

        out = nil
        h.service.pickAct(.init(ids: ["1:1"], action: "press")) { out = $0 }
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        XCTAssertNil(h.service.person.lastInput)
        guard case let .refused(code, _, _, _) = out else { return XCTFail("expected DECLINED, got \(String(describing: out))") }
        XCTAssertEqual(code, "DECLINED")
    }

    /// A confirmed action still waits when the person is working with the mouse when they approve.
    func testAnApprovedActionWaitsForThePersonToo() throws {
        let h = try Harness()
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        XCTAssertTrue(h.ax.activated.isEmpty)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        quiet(h)
        XCTAssertEqual(h.ax.activated, [1], "once, after the person was still")
        guard case .acted = out else { return XCTFail("expected acted, got \(String(describing: out))") }
    }

    // MARK: Same page

    func testAPersonPadActionIsRecordedAndOpensTheAgentsNextReply() throws {
        let h = try Harness()
        h.service.pickList(refresh: false) { _ in }
        agentCalled(h)
        h.service.personDid(PickPersonDid(kind: "press", label: "Session B"))
        h.service.personDid(PickPersonDid(kind: "scroll", label: nil))
        h.service.personDid(PickPersonDid(kind: "scroll", label: nil))
        let person = h.service.callLog.filter { $0.actor == .person }
        XCTAssertEqual(person.map(\.result), ["press", "scroll"])
        XCTAssertEqual(person.last?.times, 2, "a scroll burst is one record")

        var changes: CLIPickPersonChanges?
        h.service.pickPersonChanges { changes = $0 }
        let got = try XCTUnwrap(changes)
        XCTAssertEqual(got.actions, [CLIPickPersonAction(kind: "press", label: "Session B", target: nil, count: 1),
                                     CLIPickPersonAction(kind: "scroll", label: nil, target: nil, count: 2)])
        XCTAssertEqual(got.inputCount, 0, "the pick layer is not counted as mouse or keyboard")
        let reply = PickDescriber.withPerson(got, CLIReply(lines: ["acted"]))
        XCTAssertEqual(reply.lines.first, L10n.t("cli.pick.person.title.status"))
        XCTAssertTrue(reply.text.contains("Session B"), reply.text)
        XCTAssertEqual(reply.lines.last, "acted")
        XCTAssertEqual((reply.data["personChanges"] as? [String: Any])?["actor"] as? String, "person")
        // Told once: the next call has nothing new.
        h.service.pickPersonChanges { changes = $0 }
        XCTAssertNil(changes)
    }

    func testNoPersonActivityMeansNoReadAndNoSection() throws {
        let h = try Harness()
        h.service.pickList(refresh: false) { _ in }
        agentCalled(h)
        let opened = h.ax.opened.count, refreshes = h.ax.refreshes
        var changes: CLIPickPersonChanges? = CLIPickPersonChanges()
        h.service.pickPersonChanges { changes = $0 }
        XCTAssertNil(changes)
        XCTAssertEqual(h.ax.opened.count, opened)
        XCTAssertEqual(h.ax.refreshes, refreshes, "no extra read")
        XCTAssertEqual(PickDescriber.withPerson(nil, CLIReply(lines: ["x"])).lines, ["x"])
    }

    func testTheAgentsFirstCallHasNoSection() throws {
        let h = try Harness()
        h.service.personInput()
        var changes: CLIPickPersonChanges? = CLIPickPersonChanges()
        h.service.pickPersonChanges { changes = $0 }
        XCTAssertNil(changes, "what came before the Agent's first call is not news to it")
    }

    func testIdsStayStableAcrossThePersonsChange() throws {
        let h = try Harness()
        agentCalled(h)
        var listed: CLIPickSnapshot?
        h.service.pickList(refresh: false) { if case .success(let s) = $0 { listed = s } }
        let before = try XCTUnwrap(listed).elements.map { "\($0.id)=\($0.label)" }
        XCTAssertEqual(before, ["1:0=Session A", "1:1=Session B", "1:2=Settings"])
        // The person opened a panel: a new button appears between the others.
        h.ax.refreshAnswer = pickSnapshot([
            CGRect(x: 80, y: 120, width: 140, height: 32), CGRect(x: 320, y: 120, width: 140, height: 32),
            CGRect(x: 500, y: 300, width: 140, height: 32), CGRect(x: 680, y: 540, width: 140, height: 32),
        ], identities: [1, 2, 9, 3], labels: ["Session A", "Session B", "Share", "Settings"], generation: 2)
        h.service.personInput()
        var changes: CLIPickPersonChanges?
        h.service.pickPersonChanges { changes = $0 }
        let delta = try XCTUnwrap(changes?.delta)
        XCTAssertEqual(delta.added.map(\.label), ["Share"])
        XCTAssertEqual(delta.removedCount, 0)
        let after = h.service.cached?.entries.map { "\($0.cli.id)=\($0.cli.label)" } ?? []
        for kept in before { XCTAssertTrue(after.contains(kept), "\(kept) kept its id: \(after)") }
        let share = h.service.cached?.entries.first { $0.cli.label == "Share" }?.cli.id
        XCTAssertNotNil(share)
        XCTAssertFalse(["1:0", "1:1", "1:2"].contains(share ?? ""), "the new button gets a new id")
        // The Agent acts on the old id without listing again.
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:2"], action: "press")) { out = $0 }
        h.runTimers()
        guard case let .acted(_, el, _, _, _, _, _, _) = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertEqual(el.label, "Settings")
        XCTAssertEqual(h.ax.activated, [3])
    }

    func testThePadLayerReportsWhatThePersonDid() {
        let source = PickFakeSource(), control = PickControl()
        var did: [PickPersonDid] = []
        control.source = source
        control.overlay = PickOverlay(canvas: PickFakeCanvas())
        control.onMain = { $0() }
        control.after = { _, _ in }
        control.screens = { [CGRect(x: 0, y: 0, width: 1000, height: 800)] }
        control.ownPid = 1
        control.did = { did.append($0) }
        source.pickable[42] = true
        control.frontChanged(pid: 42, bundle: "com.example.app")
        source.openAnswer = pickSnapshot([CGRect(x: 100, y: 100, width: 80, height: 30)], labels: ["Send"])
        control.perform([.open])
        control.perform([.activate(newTab: false), .close])
        XCTAssertEqual(did, [PickPersonDid(kind: "press", label: "Send")])
    }

    // MARK: What the person sees while it waits

    func testTheHeaderAndGlowShowTheHold() {
        var presence = PickPresence()
        _ = presence.called(busy: true)
        XCTAssertEqual(presence.holding(true).changes, [.edge(.idle)])
        XCTAssertTrue(presence.held)
        XCTAssertEqual(presence.busy(true).changes, [], "the calm glow stays while it waits")
        XCTAssertEqual(presence.rows, [PickStepRow(.holding, L10n.t("pick.presence.hold.title"))], "the strip says it waits")
        XCTAssertEqual(presence.holding(false).changes, [.edge(.working)], "released: the step runs, no pulse")
        XCTAssertEqual(presence.rows, [])
    }

    func testTheNewCuesAreDistinctGrainCues() {
        let table = Names.table
        for cue in [AgentPickCue.hold, .release, .handBack] {
            XCTAssertEqual(table.events[cue.event]?.cue, cue.event)
            guard case .grains? = table.cues[cue.event]?.kind else { return XCTFail("\(cue.event) is not a grain cue") }
            XCTAssertFalse(cue.grains(strength: 1).isEmpty)
            XCTAssertGreaterThan(cue.render(strength: 1, pan: 0).L.map(abs).max() ?? 0, 0, "\(cue.event) sounds")
        }
        let rendered = [AgentPickCue.hold, .release, .handBack].map { $0.render(strength: 1, pan: 0).L }
        XCTAssertNotEqual(rendered[0], rendered[1])
        XCTAssertNotEqual(rendered[1], rendered[2])
        XCTAssertNotEqual(rendered[0], rendered[2])
    }
}
