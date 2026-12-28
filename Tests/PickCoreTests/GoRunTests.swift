import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

/// GO-3: the run of `dsctl go`: as far as it gets, `~`, `?`, ○, the locked
/// screen, and the wait for the screen to settle.
final class GoRunTests: XCTestCase {
    typealias Harness = AgentPickHarness

    private func harness() throws -> Harness {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.pickList(refresh: false) { _ in }   // the Agent's read: generation 1
        return h
    }

    private func request(_ text: String) -> CLIPickRunRequest {
        let (_, steps, plan) = CLIGo.prepare(lines: text.components(separatedBy: "\n"))
        return CLIPickRunRequest(steps: steps, go: plan)
    }

    private func drain(_ h: Harness) {
        for _ in 0..<100 where !h.timers.isEmpty { h.runTimers() }
    }

    private func report(_ outcome: CLIPickOutcome?, file: StaticString = #filePath, line: UInt = #line) -> CLIPickRunReport? {
        guard case let .ran(report) = outcome else { XCTFail("expected a run report, got \(String(describing: outcome))", file: file, line: line); return nil }
        return report
    }

    func testRunsAsFarAsItGetsAndKeepsWhatRan() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\np \"Nope\"\np 1")) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertEqual(h.ax.activated, [1], "line 1 ran; nothing after the failure")
        XCTAssertEqual(r.failure?.code, "NOT_FOUND")
        XCTAssertEqual(r.failure?.step, 2)
        XCTAssertEqual(r.go?.done, [1])
        XCTAssertNil(h.service.scriptAbort)
    }

    func testAWrongLineFailsOnlyItself() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\nq 3\np 1")) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertEqual(h.ax.activated, [1])
        XCTAssertEqual(r.failure?.code, "BAD_VERB")
        XCTAssertNotNil(r.failure?.hint)
        XCTAssertEqual(r.go?.done, [1])
    }

    func testOptionalLineFailureIsNotedAndTheRunGoesOn() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("~ p \"Nope\"\np 1")) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertNil(r.failure)
        XCTAssertEqual(r.go?.skipped.map(\.line), [1])
        XCTAssertEqual(r.go?.skipped.first?.code, "NOT_FOUND")
        XCTAssertEqual(r.go?.done, [2])
        XCTAssertEqual(h.ax.activated, [2])
    }

    /// `?` reads what changed and the run goes on; `z` waits its time; neither gets a reaction window.
    func testLookAndPauseGoOnWithoutReactionTime() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("z 200\n?\n\"Session B\"")) { out = $0 }
        XCTAssertEqual(h.timers.map(\.0), [0.2], "only the pause is waited for")
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertNil(r.failure)
        XCTAssertEqual(r.go?.done, [1, 2, 3])
        XCTAssertEqual(r.go?.looks.map(\.line), [2])
        XCTAssertNotNil(r.go?.looks.first?.delta)
        XCTAssertEqual(h.ax.activated, [2], "a name matched exactly one element")
    }

    /// After a line that changes something, the next starts at the first accessibility change (or after 0.3 s).
    func testNextLineStartsAtTheFirstAccessibilityChange() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\np 1")) { out = $0 }
        h.runTimers()   // line 1's reaction window: performed
        XCTAssertEqual(h.ax.activated, [1])
        XCTAssertEqual(h.service.axChangeWaiters.count, 1)
        XCTAssertTrue(h.timers.contains { $0.0 == GoRegistry.settleSeconds })
        let announcedBefore = h.announcements.count
        h.service.axDidRefresh(try XCTUnwrap(h.ax.openAnswer))
        XCTAssertTrue(h.service.axChangeWaiters.isEmpty)
        XCTAssertGreaterThan(h.announcements.count, announcedBefore, "line 2 began at the change, not at the deadline")
        drain(h)
        XCTAssertNil(try XCTUnwrap(report(out)).failure)
        XCTAssertEqual(h.ax.activated, [1, 2], "the deadline that fires later does not run line 2 twice")
    }

    /// ○ while running: the line in hand finishes, the run stops before the next (`STOPPED_BY_PERSON`).
    func testCircleStopsAfterTheLineInHand() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\np 1\np 2")) { out = $0 }
        let passed = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        XCTAssertFalse(passed.buttons.contains(.circle), "○ is taken by the run")
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertNil(out, "the line in hand is not cut short")
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertEqual(h.ax.activated, [1])
        XCTAssertEqual(r.failure?.code, "STOPPED_BY_PERSON")
        XCTAssertEqual(r.failure?.step, 2)
        XCTAssertTrue(h.cues.contains { $0.0 == .deny })
        XCTAssertNil(h.service.scriptPersonStop)
    }

    /// A locked screen: the run stops at once (the line in hand is not done), held input is let go, control ends as on
    /// a takeover; every call is refused until it opens, then the next call is told once.
    func testLockedScreenStopsAtOnceAndRefusesUntilOpen() throws {
        let h = try harness()
        var locked = false, released = 0
        h.service.screenLocked = { locked }
        h.service.releaseHeldInput = { released += 1 }
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\np 1")) { out = $0 }
        XCTAssertNil(out)
        locked = true
        h.service.sessionMayHaveLocked()
        let r = try XCTUnwrap(report(out))
        XCTAssertEqual(r.failure?.code, "SCREEN_LOCKED")
        XCTAssertEqual(r.failure?.step, 1)
        XCTAssertEqual(released, 1)
        XCTAssertEqual(h.takeoverCancels, 1, "control ends as on Create + Options")
        XCTAssertEqual(h.cues.last?.0, .takeover)
        XCTAssertNil(h.service.scriptAbort)
        drain(h)
        XCTAssertTrue(h.ax.activated.isEmpty, "the line in hand was not done")

        var again: CLIPickOutcome?
        h.service.pickRun(request("p 0")) { again = $0 }
        guard case .refused(code: "SCREEN_LOCKED", _, _, _) = again else { return XCTFail("\(String(describing: again))") }
        var act: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { act = $0 }
        guard case .refused(code: "SCREEN_LOCKED", _, _, _) = act else { return XCTFail("\(String(describing: act))") }
        var state: CLIPickState?
        h.service.pickState { state = $0 }
        XCTAssertEqual(state?.locked, true)

        locked = false
        h.service.pickState { state = $0 }
        XCTAssertEqual(state?.locked, false)
        XCTAssertEqual(state?.unlockedSinceLastCall, true)
        h.service.pickState { state = $0 }
        XCTAssertEqual(state?.unlockedSinceLastCall, false, "said once; nothing resumes")
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    /// Nothing running: a lock still refuses the queued call and remembers it for the unlock notice.
    func testLockWithNothingRunningOnlyRemembersIt() throws {
        let h = try harness()
        var locked = true, released = 0
        h.service.screenLocked = { locked }
        h.service.releaseHeldInput = { released += 1 }
        h.service.sessionMayHaveLocked()
        XCTAssertEqual(released, 0)
        XCTAssertEqual(h.takeoverCancels, 0)
        locked = false
        var state: CLIPickState?
        h.service.pickState { state = $0 }
        XCTAssertEqual(state?.unlockedSinceLastCall, true)
    }

    /// GO-6: a `d` line runs (the drag itself: GoDragTests).
    func testDragRunsAfterTheLineBefore() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\nd 0 1")) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertNil(r.failure)
        XCTAssertEqual(r.go?.done, [1, 2])
        XCTAssertEqual(h.ax.activated, [1])
    }


    /// `pick run` keeps its old shape: all lines checked first, the old reply, the step gap.
    func testPickRunKeepsItsOldShape() throws {
        let h = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(.init(steps: [CLIPickRunStep(index: 1, raw: "1:0 press", kind: .act(ids: ["1:0"], action: "press", text: nil))])) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertNil(r.go)
        XCTAssertNil(r.failure)
        XCTAssertNil(h.service.scriptPersonStop, "○ is the person's own outside a go run")
    }

    func testStatusLineSaysFrontFocusAndHeld() throws {
        let h = try harness()
        h.service.uptime = { 812.4 }
        h.service.heldInputs = { ["cmd"] }
        var state: CLIPickState?
        h.service.pickState { state = $0 }
        XCTAssertEqual(state?.time, 812.4)
        XCTAssertEqual(state?.app, "Claude")
        XCTAssertEqual(state?.held, ["cmd"])
        XCTAssertEqual(state?.locked, false)
    }
}
