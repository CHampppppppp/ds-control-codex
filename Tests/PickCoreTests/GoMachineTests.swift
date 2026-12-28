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

/// GO-4: the small state machine of `dsctl go`: every structure, the rules, the
/// limits, `NO_PROGRESS`, the trace, and that a step the machine runs is the same step as a line written on its own.
final class GoMachineTests: XCTestCase {
    typealias Harness = AgentPickHarness

    /// Three buttons: index 0 "Session A" (AX identity 1), 1 "Session B" (2), 2 `third` (3).
    let rects = [
        CGRect(x: 80, y: 120, width: 140, height: 32),
        CGRect(x: 320, y: 120, width: 140, height: 32),
        CGRect(x: 680, y: 540, width: 140, height: 32),
    ]

    private func harness(third: @escaping (Harness) -> String = { _ in "Settings" }) throws -> Harness {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.pickList(refresh: false) { _ in }   // the Agent's read: generation 1
        // Every later read shows the third button as `third` says, given what has been pressed so far.
        h.ax.onRefreshCall = { [unowned h, rects] in
            h.ax.refreshAnswer = pickSnapshot(rects, labels: ["Session A", "Session B", third(h)])
        }
        return h
    }

    /// The third button's label changes with every press: each loop round changes the screen.
    private func changing(_ h: Harness) -> String { "Settings \(h.ax.activated.count)" }

    private func request(_ text: String) -> CLIPickRunRequest {
        let (_, steps, plan) = CLIGo.prepare(lines: text.components(separatedBy: "\n"))
        return CLIPickRunRequest(steps: steps, go: plan)
    }

    private func run(_ h: Harness, _ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> CLIPickRunReport {
        var out: CLIPickOutcome?
        h.service.pickRun(request(text)) { out = $0 }
        for _ in 0..<2000 where !h.timers.isEmpty { h.runTimers() }
        guard case let .ran(report) = out else {
            XCTFail("expected a run report, got \(String(describing: out))", file: file, line: line)
            throw XCTSkip()
        }
        return report
    }

    // MARK: Structures

    func testIfTakesOneSideByTheElementTable() throws {
        let h = try harness()
        let r = try run(h, "if \"Settings\"\n  p 0\nelse\n  p 1\nend\np 2")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.ax.activated, [1, 3])

        let other = try harness()
        let r2 = try run(other, "if !\"Settings\"\n  p 0\nelse\n  p 1\nend\np 2")
        XCTAssertNil(r2.failure)
        XCTAssertEqual(other.ax.activated, [2, 3])

        let noElse = try harness()
        _ = try run(noElse, "if \"Nope\"\n  p 0\nend\np 1")
        XCTAssertEqual(noElse.ax.activated, [2], "no else: past the block")
    }

    func testIfOnAppPageAndState() throws {
        let h = try harness()
        let r = try run(h, "if app claude\n  p 0\nend\nif page inbox\n  p 1\nend\nif 2 checked\n  p 1\nelse\n  p 2\nend")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.ax.activated, [1, 3], "the app in front; an app has no page; the element is not checked")
    }

    func testRepeatRunsItsRounds() throws {
        let h = try harness(third: changing)
        let r = try run(h, "repeat 3\n  p 0\nend\np 1")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.ax.activated, [1, 1, 1, 2])
        XCTAssertEqual(r.go?.trace?.loops, [CLIGoLoopTrace(line: 1, word: "repeat", rounds: 3)])
        XCTAssertEqual(r.go?.trace?.actions, 4)
    }

    func testNestedLoopsCountEveryRound() throws {
        let h = try harness(third: changing)
        let r = try run(h, "repeat 2\n  repeat 3\n    p 0\n  end\nend")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.ax.activated.count, 6)
        XCTAssertEqual(r.go?.trace?.loops.map(\.rounds), [2, 6], "the inner loop starts again on each outer round")
    }

    func testUntilStopsWhenTheConditionHolds() throws {
        let h = try harness(third: { $0.ax.activated.count >= 2 ? "Done" : "Settings \($0.ax.activated.count)" })
        let r = try run(h, "until \"Done\" 5\n  p 0\nend\np 1")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.ax.activated, [1, 1, 2])
        XCTAssertEqual(r.go?.trace?.loops, [CLIGoLoopTrace(line: 1, word: "until", rounds: 2, met: true)])
    }

    func testUntilThatNeverHoldsStopsAtItsLine() throws {
        let h = try harness(third: changing)
        let r = try run(h, "p 1\nuntil \"Done\" 2\n  p 0\nend\np 1")
        XCTAssertEqual(r.failure?.code, "NOT_MET")
        XCTAssertEqual(r.failure?.raw, "until \"Done\" 2")
        XCTAssertNotNil(r.failure?.hint)
        XCTAssertEqual(h.ax.activated, [2, 1, 1])
    }

    func testARoundThatChangesNothingStopsNoProgress() throws {
        let h = try harness()
        let r = try run(h, "until \"Done\"\n  ~ p \"Nope\"\nend")
        XCTAssertEqual(r.failure?.code, "NO_PROGRESS")
        XCTAssertEqual(r.failure?.step, 1, "said at the loop's line")
        XCTAssertEqual(r.go?.trace?.loops.first?.rounds, 1, "one round, then it saw nothing changed")

        let still = try harness()
        let r2 = try run(still, "repeat 5\n  z 10\nend")
        XCTAssertEqual(r2.failure?.code, "NO_PROGRESS")
    }

    func testStopAndFailInsideALoop() throws {
        let h = try harness(third: changing)
        let r = try run(h, "repeat 3\n  p 0\n  stop enough\nend\np 1")
        XCTAssertNil(r.failure)
        XCTAssertEqual(r.go?.stoppedByProgram, 3)
        XCTAssertEqual(r.go?.stopText, "enough")
        XCTAssertEqual(h.ax.activated, [1])

        let f = try harness()
        let r2 = try run(f, "if !\"Export\"\n  fail no export button\nend\np 0")
        XCTAssertEqual(r2.failure?.code, "PROGRAM_FAILED")
        XCTAssertEqual(r2.failure?.reason, "no export button")
        XCTAssertTrue(f.ax.activated.isEmpty)
    }

    // MARK: Rules

    func testRuleRunsFirstThenTheRunGoesBack() throws {
        // The popup (the third button) is there until it is pressed.
        let h = try harness(third: { $0.ax.activated.contains(3) ? "Settings" : "Popup" })
        let r = try run(h, "on \"Popup\"\n  p 2\nend\np 0\np 1")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.ax.activated, [3, 1, 2], "the rule's body first, then the program from where it was")
        XCTAssertEqual(r.go?.trace?.rules, [CLIGoRuleTrace(line: 1, raw: "on \"Popup\"", fires: 1)])
        XCTAssertEqual(r.go?.trace?.actions, 3)
    }

    func testRuleThatKeepsHoldingStopsAtItsLimit() throws {
        let h = try harness(third: { _ in "Popup" })
        let r = try run(h, "on \"Popup\"\n  ~ p \"Nope\"\nend\np 0")
        XCTAssertEqual(r.failure?.code, "RULE_LIMIT")
        XCTAssertEqual(r.failure?.raw, "p 0", "stopped before the line it kept firing before")
        XCTAssertEqual(r.go?.trace?.rules.first?.fires, GoRegistry.maxRuleFires)
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    func testFailureInsideARuleSaysWhereTheProgramStood() throws {
        let h = try harness(third: { _ in "Popup" })
        let r = try run(h, "p 1\non \"Popup\"\n  p \"Nope\"\nend\np 0")
        XCTAssertEqual(r.failure?.code, "NOT_FOUND")
        XCTAssertEqual(r.failure?.raw, "p \"Nope\"")
        XCTAssertEqual(r.go?.trace?.resumeLine, 1, "the rule fired before the first line, written above it or not")
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    // MARK: Limits

    func testActionsStopAtTheLimit() throws {
        let h = try harness(third: changing)
        let r = try run(h, "repeat 50\n  p 0\n  p 1\n  p 0\nend")
        XCTAssertEqual(r.failure?.code, "TOO_MANY_ACTIONS")
        XCTAssertEqual(h.ax.activated.count, GoRegistry.maxActions)
        XCTAssertEqual(r.go?.trace?.actions, GoRegistry.maxActions)
    }

    func testTheWholeRunStopsAtItsTimeLimit() throws {
        let h = try harness(third: { h in
            if !h.ax.activated.isEmpty { h.clock = h.clock.addingTimeInterval(GoRegistry.maxRunSeconds + 1) }
            return "Settings \(h.ax.activated.count)"
        })
        let r = try run(h, "repeat 5\n  p 0\nend")
        XCTAssertEqual(r.failure?.code, "TIME_LIMIT")
        XCTAssertEqual(h.ax.activated, [1])
    }

    // MARK: The same step, the same feel

    /// A step the machine runs is the step written on its own: same tier path, same cues, nothing of its own.
    func testMachineStepsFeelExactlyLikeWrittenOnes() throws {
        let written = try harness(third: changing)
        _ = try run(written, "p 0\np 1\np 0")
        let machine = try harness(third: changing)
        let r = try run(machine, "repeat 1\n  p 0\nend\nif \"Session B\"\n  p 1\nend\nrepeat 1\n  p 0\nend")
        XCTAssertNil(r.failure)
        XCTAssertEqual(machine.ax.activated, written.ax.activated)
        XCTAssertEqual(machine.cues.map(\.0), written.cues.map(\.0))
        XCTAssertEqual(machine.announcements.count, written.announcements.count)
    }

    func testConfirmTierAsksForEveryStepInALoop() throws {
        let h = try harness(third: changing)
        h.setConfirmed(Configuration.Agent(tier: .confirm))
        var out: CLIPickOutcome?
        h.service.pickRun(request("repeat 2\n  p 0\nend")) { out = $0 }
        XCTAssertNil(out)
        XCTAssertTrue(h.ax.activated.isEmpty, "the first round waits for the person")
        XCTAssertNotNil(h.service.active, "asking")
    }

    /// A program with no structure carries no trace.
    func testPlainProgramHasNoTrace() throws {
        let h = try harness()
        let r = try run(h, "p 0")
        XCTAssertNil(r.go?.trace)
    }
}
