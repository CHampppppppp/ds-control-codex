import XCTest
@testable import DSConfig

/// GO-3: `dsctl go` read into the run's steps, its reply, the status line on every
/// `pick` reply, and the screen lock that refuses every call.
final class GoRunEntryTests: XCTestCase {
    private func program(_ text: String) -> (GoProgram, [CLIPickRunStep], CLIGoPlan) {
        CLIGo.prepare(lines: text.components(separatedBy: "\n"))
    }

    // MARK: Lines into steps

    func testLinesBecomeStepsWithTheirLineNumbersAndOptionalMark() {
        let (_, steps, plan) = program("""
        # 存一份
        why 保存报告
        5
        ~ p "关闭"

        f 7 季度报告
        k return
        s d 2
        w "已保存" 2
        z 300
        ?
        """)
        XCTAssertEqual(plan.writtenLines, [2, 3, 4, 6, 7, 8, 9, 10, 11])
        XCTAssertEqual(steps.map(\.line), [3, 4, 6, 7, 8, 9, 10, 11])
        XCTAssertEqual(steps.map(\.index), Array(1...8))
        XCTAssertEqual(steps.map(\.optional), [false, true, false, false, false, false, false, false])
        XCTAssertEqual(steps[0].kind, .target(.index(5), action: "press", text: nil))
        XCTAssertEqual(steps[1].kind, .target(.name(GoName(label: "关闭")), action: "press", text: nil))
        XCTAssertEqual(steps[2].kind, .target(.index(7), action: "fill", text: "季度报告"))
        XCTAssertEqual(steps[4].kind, .scrollIn(direction: "down", pages: 2, within: nil))
        XCTAssertEqual(steps[5].kind, .waitFor(.name(GoName(label: "已保存")), timeout: 2))
        XCTAssertEqual(steps[6].kind, .pause(milliseconds: 300))
        XCTAssertEqual(steps[7].kind, .look)
        XCTAssertTrue(steps.allSatisfy { $0.why == "保存报告" })
        XCTAssertEqual(steps.map(\.kind.readOnly), [false, false, false, false, true, true, true, true])
    }

    /// A wrong line is the last step and fails only itself: the lines before it are sent to run.
    func testAWrongLineIsTheLastStep() {
        let (_, steps, _) = program("p 1\nq 2\np 3")
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].kind, .target(.index(1), action: "press", text: nil))
        guard case let .refuse(code, _, hint) = steps[1].kind else { return XCTFail("\(steps[1].kind)") }
        XCTAssertEqual(code, "BAD_VERB")
        XCTAssertNotNil(hint)
        XCTAssertEqual(steps[1].line, 2)
    }

    /// GO-6: a drag is a step of its own that runs, in both forms.
    func testDragIsAStepThatRuns() {
        let (_, drag, _) = program("d 1 2 fast\np 3")
        XCTAssertEqual(drag[0].kind, .drag(.index(1), to: .target(.index(2)), speed: .fast))
        XCTAssertFalse(drag[0].kind.readOnly, "a drag changes something: reaction time, the tier")
        XCTAssertEqual(drag.count, 2)
        let (_, offset, _) = program("d 1 +240,-10")
        XCTAssertEqual(offset[0].kind, .drag(.index(1), to: .offset(dx: 240, dy: -10), speed: .balanced))
    }

    // MARK: The reply

    private func report(failureStep: Int?, code: String = "STALE_ELEMENT", steps: [CLIPickRunStep], go: CLIGoDetail,
                        delta: CLIPickDelta? = nil) -> CLIPickOutcome {
        let failure = failureStep.map { CLIPickRunFailure(step: $0, raw: steps[$0 - 1].raw, code: code, reason: "12 is gone") }
        return .ran(CLIPickRunReport(totalSteps: steps.count, completed: [], failure: failure, delta: delta, go: go))
    }

    func testReplySaysWhereItStoppedFirst() {
        let (_, steps, plan) = program("p 1\np 2\n# c\n~ p 3\np 4\np 5\np 6\nf 12 报告\np 8\np 9")
        let detail = CLIGoDetail(done: [1, 2, 5, 6, 7], skipped: [CLIGoSkip(line: 4, raw: "~ p 3", code: "NOT_FOUND", reason: "no 3")])
        let added = (0..<14).map { CLIPickElement(id: "3:\($0)", kind: "button", label: "b\($0)", position: "top", rect: [0, 0, 1, 1], actions: ["press"]) }
        let delta = CLIPickDelta(generation: 3, pageChanged: false, focus: nil, added: added, addedTotal: 14, removed: [], removedCount: 0, changed: [])
        let reply = L10n.using("en") { PickDescriber.go(report(failureStep: 7, steps: steps, go: detail, delta: delta), plan: plan, steps: steps) }
        XCTAssertEqual(reply.code, "STALE_ELEMENT")
        XCTAssertEqual(reply.lines[0], "go 6/9 · stopped at line 8")
        XCTAssertEqual(reply.lines[1], "✓ 1-2, 5-7")
        XCTAssertEqual(reply.lines[2], "~ 4 skipped → NOT_FOUND: no 3")
        XCTAssertEqual(reply.lines[3], "✗ 8  f 12 报告  → STALE_ELEMENT: 12 is gone")
        XCTAssertTrue(reply.lines[4].hasPrefix("  "), "the next step under the failure")
        XCTAssertEqual(reply.lines[5], "· 9-10 not run")
        XCTAssertEqual(reply.statusAt, 6, "the status line goes before Δ")
        XCTAssertEqual(reply.lines[6], "Δ +14 ~0 -0")
        XCTAssertEqual(reply.lines.count, 7 + 12 + 1, "at most 12 changes, then how many more")
        XCTAssertEqual(reply.lines.last, "  2 more")

        XCTAssertEqual(reply.data["ran"] as? Int, 6)
        XCTAssertEqual(reply.data["total"] as? Int, 9)
        XCTAssertEqual(reply.data["stoppedAt"] as? Int, 8)
        XCTAssertEqual(reply.data["notRun"] as? [Int], [9, 10])
        let failure = reply.data["failure"] as? [String: Any]
        XCTAssertEqual(failure?["line"] as? Int, 8)
        XCTAssertEqual(failure?["code"] as? String, "STALE_ELEMENT")
        XCTAssertNotNil(failure?["hint"] as? String)
        XCTAssertEqual((reply.data["skipped"] as? [[String: Any]])?.first?["line"] as? Int, 4)
        XCTAssertNotNil(reply.data["delta"])
    }

    func testReplyWhenAllRanAndWhenStopEnded() {
        let (_, steps, plan) = program("p 1\n?\nstop 够了\np 4")
        let gone = CLIPickElement(id: "1:4", kind: "dialog", label: "保存", position: "center", rect: [0, 0, 1, 1], actions: [])
        let looked = CLIPickDelta(generation: 2, pageChanged: false, focus: nil, added: [], addedTotal: 0, removed: [gone], removedCount: 1,
                                  changed: [])
        let detail = CLIGoDetail(done: [1, 2, 3], looks: [CLIGoLook(line: 2, delta: looked)], stoppedByProgram: 3, stopText: "够了")
        let ended = L10n.using("en") { PickDescriber.go(report(failureStep: nil, steps: steps, go: detail), plan: plan, steps: steps) }
        XCTAssertEqual(ended.code, "OK")
        XCTAssertEqual(ended.lines, ["go 3/4 · ended by stop at line 3", "✓ 1-3", "stop: 够了", "· 4 not run", "? 2  Δ +0 ~0 -1", "  - 1:4 dialog \"保存\""])
        XCTAssertEqual(ended.data["endedAt"] as? Int, 3)
        XCTAssertEqual((ended.data["looks"] as? [[String: Any]])?.first?["line"] as? Int, 2)

        let (_, all, allPlan) = program("p 1\np 2")
        let done = L10n.using("en") { PickDescriber.go(report(failureStep: nil, steps: all, go: CLIGoDetail(done: [1, 2])), plan: allPlan, steps: all) }
        XCTAssertEqual(done.lines, ["go 2/2 · done", "✓ 1-2"])
    }

    /// A refusal before the first line ran is said in the run's shape: nothing ran, every line not run.
    func testRefusalBeforeTheFirstLineIsInTheRunShape() {
        let (_, steps, plan) = program("p 1\np 2")
        let reply = L10n.using("en") {
            PickDescriber.go(.refused(code: "BUSY", reason: "busy", otherElement: nil), plan: plan, steps: steps)
        }
        XCTAssertEqual(reply.lines[0], "go 0/2 · stopped at line 1")
        XCTAssertEqual(reply.lines[1], "✗ 1  p 1  → BUSY: busy")
        XCTAssertEqual(reply.lines.last, "· 2 not run")
    }

    // MARK: Through `dsctl go`

    func testGoSendsTheProgramAndAnswersWithTheStatusLine() {
        let host = PickLabHost()
        host.state = CLIPickState(time: 812.4, app: "Chrome", window: "收件箱", focus: "3:5", held: [])
        host.nextOutcome = .ran(CLIPickRunReport(totalSteps: 1, completed: [], go: CLIGoDetail(done: [1])))
        let reply = L10n.using("en") { host.run("go", lines: ["p \"Save\""]) }
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.lastRun?.go?.writtenLines, [1])
        XCTAssertEqual(host.lastRun?.steps.first?.kind, .target(.name(GoName(label: "Save")), action: "press", text: nil))
        XCTAssertEqual(reply.lines.first, "go 1/1 · done")
        XCTAssertEqual(reply.lines.last, "@ 812.40 Chrome \"收件箱\" · focus 3:5 · held none")
        let state = reply.data["state"] as? [String: Any]
        XCTAssertEqual(state?["focus"] as? String, "3:5")
        XCTAssertEqual(state?["app"] as? String, "Chrome")

        XCTAssertEqual(host.run("go", lines: ["# nothing"]).code, "USAGE", "only comments: nothing to run, the App is not asked")
        XCTAssertEqual(host.run("go").code, "USAGE", "no standard input")
    }

    /// Every `pick` reply ends with the status line; a host that does not know says nothing.
    func testEveryPickReplyEndsWithTheStatusLine() {
        let host = PickLabHost()
        XCTAssertFalse(host.run("pick").text.contains("@ "), "no state, no line")
        host.state = CLIPickState(time: 3, app: "Claude", held: ["cmd", "mouse-left"])
        for line in ["pick", "pick 1:0", "pick read", "pick scroll down", "pick keys cmd+a", "pick clipboard"] {
            let reply = L10n.using("en") { host.run(line) }
            XCTAssertEqual(reply.lines.last, "@ 3.00 Claude · focus none · held cmd+mouse-left", line)
            XCTAssertNotNil(reply.data["state"], line)
        }
    }

    /// The screen locked: every call is refused, reads included, and the App is not asked to do anything. Once open
    /// again, the next reply says so, once.
    func testLockedScreenRefusesEveryCallAndUnlockIsSaidOnce() {
        let host = PickLabHost()
        host.state = CLIPickState(time: 1, app: "Claude", locked: true)
        for line in ["pick", "pick list", "pick read", "pick 1:0", "pick scroll down", "pick keys cmd+a", "pick type hi", "pick clipboard",
                     "pick target", "pick show 1:0"] {
            XCTAssertEqual(host.run(line).code, "SCREEN_LOCKED", line)
        }
        let go = L10n.using("en") { host.run("go", lines: ["p 1", "p 2"]) }
        XCTAssertEqual(go.code, "SCREEN_LOCKED")
        XCTAssertEqual(go.lines.first, "go 0/2 · stopped at line 1")
        XCTAssertNil(host.lastAct)
        XCTAssertNil(host.lastRun)
        XCTAssertNil(host.lastScroll)
        XCTAssertEqual(host.personAsks, 0)

        host.state = CLIPickState(time: 2, app: "Claude", unlockedSinceLastCall: true)
        let first = L10n.using("en") { host.run("pick") }
        XCTAssertEqual(first.code, "OK")
        XCTAssertTrue(first.lines.contains("The screen was unlocked; nothing resumed. Read again first."), first.text)
        XCTAssertEqual(first.data["unlocked"] as? Bool, true)
        XCTAssertFalse(L10n.using("en") { host.run("pick") }.text.contains("unlocked"), "said once")
    }

    func testEveryNewKeywordAndCodeIsASCII() {
        for code in ["SCREEN_LOCKED", "STOPPED_BY_PERSON", "PROGRAM_FAILED", GoRegistry.notYetCode,
                     "TOO_MANY_ACTIONS", "TIME_LIMIT", "RULE_LIMIT", "NO_PROGRESS", "NOT_MET"] {
            XCTAssertTrue(code.allSatisfy(\.isASCII), code)
            XCTAssertNotNil(PickRegistry.refusalHints[code], code)
        }
    }
}
