import XCTest
@testable import DSConfig

/// GO-4: the small state machine as the run's steps (structures become jumps, rules follow the program), and the
/// trace line in the reply.
final class GoMachineEntryTests: XCTestCase {
    private func program(_ text: String) -> (GoProgram, [CLIPickRunStep], CLIGoPlan) {
        CLIGo.prepare(lines: text.components(separatedBy: "\n"))
    }

    func testIfElseBecomesABranchAndAJump() {
        let (_, steps, plan) = program("if \"Save\"\n  p 1\nelse\n  p 2\nend\np 3")
        XCTAssertEqual(steps.map(\.line), [1, 2, 3, 4, 6])
        XCTAssertEqual(steps[0].kind, .branch(.shown(GoName(label: "Save")), otherwise: 3))
        XCTAssertEqual(steps[2].kind, .jump(to: 4))
        XCTAssertEqual(steps[2].raw, "else")
        XCTAssertTrue(plan.structured)
        XCTAssertEqual(plan.mainSteps, 5)

        let (_, noElse, _) = program("if !\"Save\"\n  p 1\nend\np 3")
        XCTAssertEqual(noElse[0].kind, .branch(.notShown(GoName(label: "Save")), otherwise: 2))
    }

    func testLoopsBecomeAHeadAndAnEnd() {
        let (_, steps, _) = program("repeat 3\n  until \"Done\" 4\n    s d\n  end\nend\np 1")
        XCTAssertEqual(steps[0].kind, .loop(.times(3), exit: 5))
        XCTAssertEqual(steps[1].kind, .loop(.until(.shown(GoName(label: "Done")), rounds: 4), exit: 4))
        XCTAssertEqual(steps[3].kind, .loopEnd(head: 1))
        XCTAssertEqual(steps[4].kind, .loopEnd(head: 0))
        XCTAssertEqual(steps[4].line, 5)
        XCTAssertTrue(steps.prefix(5).allSatisfy { $0.kind.isControl == ($0.kind != .scrollIn(direction: "down", pages: 1, within: nil)) })
    }

    func testRulesFollowTheProgramsOwnSteps() {
        let (_, steps, plan) = program("on \"Allow\"\n  ~ p \"Don't\"\nend\np 1\nq 2")
        XCTAssertEqual(plan.mainSteps, 2, "p 1 and the wrong line")
        XCTAssertEqual(plan.rules, [CLIGoRule(line: 1, raw: "on \"Allow\"", condition: .shown(GoName(label: "Allow")), start: 2)])
        XCTAssertTrue(steps[2].optional)
        XCTAssertEqual(steps[3].kind, .ruleEnd)
        guard case .refuse(code: "BAD_VERB", _, _) = steps[1].kind else { return XCTFail("\(steps[1].kind)") }
    }

    func testPlainProgramIsNotStructured() {
        let (_, _, plan) = program("p 1\nstop")
        XCTAssertFalse(plan.structured)
        XCTAssertTrue(plan.rules.isEmpty)
    }

    // MARK: The reply

    func testTraceLineAndJSON() {
        let (_, steps, plan) = program("on \"允许通知\"\n  p \"不允许\"\nend\nuntil \"没有更多了\" 30\n  s d\nend\np 9")
        let trace = CLIGoTrace(actions: 37, loops: [CLIGoLoopTrace(line: 4, word: "until", rounds: 12, met: true)],
                               rules: [CLIGoRuleTrace(line: 1, raw: "on \"允许通知\"", fires: 2)])
        let outcome = CLIPickOutcome.ran(CLIPickRunReport(totalSteps: steps.count, completed: [], go: CLIGoDetail(done: [5, 7], trace: trace)))
        let reply = L10n.using("en") { PickDescriber.go(outcome, plan: plan, steps: steps) }
        XCTAssertEqual(reply.lines[0], "go 7/7 · done")
        XCTAssertEqual(reply.lines[1], "go 37 actions · until ×12 · on \"允许通知\" ×2 · ended: done")
        XCTAssertEqual(reply.pinnedHead, 2)
        let t = reply.data["trace"] as? [String: Any]
        XCTAssertEqual(t?["actions"] as? Int, 37)
        XCTAssertEqual(t?["ended"] as? String, "done")
        XCTAssertEqual((t?["loops"] as? [[String: Any]])?.first?["rounds"] as? Int, 12)
        XCTAssertEqual((t?["loops"] as? [[String: Any]])?.first?["met"] as? Bool, true)
        XCTAssertEqual((t?["rules"] as? [[String: Any]])?.first?["fires"] as? Int, 2)
    }

    /// A failure in a loop names its line and the code ends the trace.
    func testTraceEndsWithTheCode() {
        let (_, steps, plan) = program("p 1\nrepeat 5\n  z 10\nend\np 2")
        let trace = CLIGoTrace(actions: 2, loops: [CLIGoLoopTrace(line: 2, word: "repeat", rounds: 1)])
        let failure = CLIPickRunFailure(step: 2, raw: "repeat 5", code: "NO_PROGRESS", reason: "Round 1 changed nothing", hint: "Read again")
        let outcome = CLIPickOutcome.ran(CLIPickRunReport(totalSteps: steps.count, completed: [], failure: failure,
                                                          go: CLIGoDetail(done: [1, 3], trace: trace)))
        let reply = L10n.using("en") { PickDescriber.go(outcome, plan: plan, steps: steps) }
        XCTAssertEqual(reply.code, "NO_PROGRESS")
        XCTAssertEqual(reply.lines[0], "go 1/5 · stopped at line 2")
        XCTAssertEqual(reply.lines[1], "go 2 actions · repeat ×1 · ended: NO_PROGRESS")
        XCTAssertTrue(reply.lines.contains("✗ 2  repeat 5  → NO_PROGRESS: Round 1 changed nothing"), reply.text)
        XCTAssertEqual(reply.data["stoppedAt"] as? Int, 2)
    }

    /// A failure inside a rule's body: the failing line, and where the program stood (not run from there).
    func testFailureInARuleSaysWhereToGoOn() {
        let (_, steps, plan) = program("p 1\np 2\np 3\non \"Pop\"\n  p \"Nope\"\nend")
        let trace = CLIGoTrace(actions: 3, rules: [CLIGoRuleTrace(line: 4, raw: "on \"Pop\"", fires: 1)], resumeLine: 2)
        let ruleStep = steps.firstIndex { $0.line == 5 }! + 1
        let failure = CLIPickRunFailure(step: ruleStep, raw: "p \"Nope\"", code: "NOT_FOUND", reason: "no Nope")
        let outcome = CLIPickOutcome.ran(CLIPickRunReport(totalSteps: steps.count, completed: [], failure: failure,
                                                          go: CLIGoDetail(done: [1], trace: trace)))
        let reply = L10n.using("en") { PickDescriber.go(outcome, plan: plan, steps: steps) }
        XCTAssertEqual(reply.lines[0], "go 1/6 · stopped at line 5")
        XCTAssertTrue(reply.lines.contains("  ↳ the rule fired before line 2; go on from that line"), reply.text)
        XCTAssertEqual(reply.data["notRun"] as? [Int], [2, 3, 4, 6])
        XCTAssertEqual((reply.data["trace"] as? [String: Any])?["resumeLine"] as? Int, 2)
    }

    func testGoWaitsLongerThanTheLongestProgram() {
        XCTAssertGreaterThan(ToolWire.clientTimeout(for: ["go"]), GoRegistry.maxRunSeconds)
    }
}
