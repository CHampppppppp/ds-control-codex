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

/// GO-8: the Agent's step strip. One path for a single act, `pick run` and `dsctl go`: the announcement opens a row, the
/// step's end closes it.
final class AgentStepStripTests: XCTestCase {
    private func press(_ label: String) -> PickStepFact { .act(action: "press", kind: "button", label: label) }
    private func words(_ label: String) -> String { PickStepLine.of(press(label)) }

    // MARK: The rows (pure)

    func testARowOpensAtTheAnnouncementAndClosesWithTheStep() {
        var p = PickPresence()
        _ = p.announced(pid: 7, bringsForward: false, step: press("Save"), why: " Keep\nthe draft ", token: 1)
        XCTAssertEqual(p.rows, [PickStepRow(.doing, words("Save"))])
        XCTAssertEqual(p.why, "Keep the draft")
        XCTAssertEqual(p.stepEnded(.done(nil)).changes, [.edge(.working)])
        XCTAssertEqual(p.rows, [PickStepRow(.done, words("Save"))])
        _ = p.announced(pid: 7, bringsForward: false, asks: true, step: press("Send"), token: 2)
        XCTAssertNil(p.why, "a step with no why of its own shows none")
        XCTAssertEqual(p.rows.map(\.mark), [.done, .asking])
        _ = p.approved()
        XCTAssertEqual(p.rows.map(\.mark), [.done, .doing])
        _ = p.holding(true)
        XCTAssertEqual(p.rows.last, PickStepRow(.holding, PickStepLine.holding))
        _ = p.holding(false)
        XCTAssertEqual(p.rows.last, PickStepRow(.doing, words("Send")), "back to its own row")
        _ = p.stepEnded(.failed(PickMiss("CHANGED_BY_PERSON")))
        XCTAssertEqual(p.rows.map(\.mark), [.done, .failed])
        XCTAssertTrue(p.rows[1].text.hasPrefix(words("Send")))
        _ = p.ended()
        XCTAssertEqual(p.rows, [])
        XCTAssertNil(p.why)
        XCTAssertEqual(p.stepEnded(.failed(PickMiss("NOT_FOUND"))), .init(), "no session: nothing to say")
    }

    func testTheSameStepAgainCountsOnlyAfterItWasDoneAndARedrawNeverCounts() {
        var p = PickPresence()
        for token in 1...3 {
            _ = p.announced(pid: 7, bringsForward: false, step: press("Next"), token: token)
            _ = p.announced(pid: 7, bringsForward: false, step: press("Next"), token: token)
            XCTAssertEqual(p.rows, [PickStepRow(.doing, words("Next"), count: token)])
            _ = p.stepEnded(.done(nil))
        }
        XCTAssertEqual(p.rows, [PickStepRow(.done, words("Next"), count: 3)])
        XCTAssertEqual(p.rows[0].times, "×3")
        _ = p.announced(pid: 7, bringsForward: false, step: press("Next"), token: 4)
        _ = p.stepEnded(.failed(PickMiss("DISABLED")))
        _ = p.announced(pid: 7, bringsForward: false, step: press("Next"), token: 5)
        XCTAssertEqual(p.rows.map(\.count), [3, 1, 1], "a step not done keeps its own row, and so does the one after it")
    }

    func testOnlyTheLastFourStayAndTheTopOneFades() {
        var p = PickPresence()
        for n in 1...6 {
            _ = p.announced(pid: 7, bringsForward: false, step: press("Item \(n)"), token: n)
            if n < 6 { _ = p.stepEnded(.done(nil)) }
        }
        XCTAssertEqual(p.rows.map(\.text), (3...6).map { words("Item \($0)") })
        let full = PickPresenceHeader.current(steps: p.rows)
        XCTAssertEqual((0..<4).map(full.faded), [true, false, false, false])
        XCTAssertFalse(PickPresenceHeader.current(steps: Array(p.rows.suffix(3))).faded(0))
    }

    func testARepliesEndIsTheSameForEveryRoad() {
        XCTAssertNil(PickStepEnd.of(.refused(code: "BUSY", reason: "", otherElement: nil)), "it never reached the screen")
        XCTAssertEqual(PickStepEnd.of(.refused(code: "DECLINED", reason: "", otherElement: nil)), .failed(PickMiss("DECLINED")))
        let report = CLIPickScrollReport(tier: .direct, direction: "down", pagesAsked: 2, pagesDone: 1, dx: nil, dy: nil)
        XCTAssertEqual(PickStepEnd.of(.scrolledInterrupted(report)), .done(nil), "only the read after it failed")
    }

    func testEveryShortReasonIsWordsInBothLanguages() {
        let codes = ["TAKEOVER", "STOPPED_BY_PERSON", "SCREEN_LOCKED", "DECLINED", "CHOSE_OTHER", "PERSON_BUSY", "CHANGED_BY_PERSON", "NOT_FOUND",
                     "AMBIGUOUS_TARGET", "TIMEOUT", "CONTROLLER_STILL", "CONTROLLER_AWAY", "DISABLED", "NO_FOCUSED_INPUT", "NEEDS_WHY", "NOT_PICKABLE",
                     "ACTIVATE_FAILED", "NO_PROGRESS", "NOT_MET", "TIME_LIMIT", PickMiss.badLine, PickMiss.programFailed, "SOMETHING_NEW"]
        for language in ["zh-Hans", "en"] {
            L10n.using(language) {
                for code in codes {
                    for name in [nil, "Export"] {
                        let line = PickMiss(code, name: name).words
                        XCTAssertFalse(line.isEmpty || line.contains("pick.presence") || line.contains("{"), "\(language) \(code): \(line)")
                    }
                }
            }
        }
    }

    // MARK: The corner (pure)

    func testTheStripKeepsClearOfWhatIsAboutToBeUsed() {
        let screen = CGRect(x: 0, y: 25, width: 1440, height: 800)
        let left = PickStripPlace.frame(height: 200, in: screen, corner: .left)
        XCTAssertEqual(left, CGRect(x: 24, y: 601, width: 340, height: 200))
        XCTAssertEqual(PickStripPlace.frame(height: 300, in: screen, corner: .left).maxY, left.maxY, "it grows upward")
        let right = PickStripPlace.frame(height: 200, in: screen, corner: .right)
        XCTAssertEqual(right.maxX, 1416)
        func corner(_ boxes: CGRect...) -> PickStripPlace.Corner { PickStripPlace.corner(height: 200, in: screen, clearOf: boxes) }
        let underLeft = CGRect(x: 100, y: 700, width: 60, height: 20), underRight = CGRect(x: 1200, y: 700, width: 60, height: 20)
        XCTAssertEqual(corner(), .left)
        XCTAssertEqual(corner(underRight), .left)
        XCTAssertEqual(corner(underLeft), .right)
        XCTAssertEqual(corner(CGRect(x: 600, y: 100, width: 10, height: 10), underLeft), .right, "either end of a drag")
        XCTAssertEqual(corner(underLeft, underRight), .left, "both covered: it stays")
    }

    func testAPagesBoxBecomesScreenPointsOnlyWhenTheWindowAddsUp() throws {
        let h = try AgentPickHarness()
        h.front = (51, "com.google.Chrome", "Google Chrome")
        h.service.pickList(refresh: false) { _ in }
        var snapshot = try XCTUnwrap(h.service.cached)
        XCTAssertEqual(snapshot.source, "web")
        let box = PickRect(CGRect(x: 10, y: 20, width: 30, height: 40))
        XCTAssertEqual(AgentPickService.screenBox(box, in: snapshot), CGRect(x: 110, y: 140, width: 30, height: 40))
        snapshot.webFrame["innerWidth"] = 700   // zoomed, or a side panel
        XCTAssertNil(AgentPickService.screenBox(box, in: snapshot))
        snapshot.webFrame = [:]
        XCTAssertNil(AgentPickService.screenBox(box, in: snapshot))
    }

    // MARK: Through the service

    private final class Strip: PickPresenceDisplay {
        var last: PickPresenceHeader?
        /// Every different set of rows shown.
        var seen: [[PickStepRow]] = []
        func showEdge(_ header: PickPresenceHeader?, level: PickControlLevel, color: String) {
            last = header
            if let header, seen.last != header.steps { seen.append(header.steps) }
        }
        func showTarget(_ pid: ProcessID?, color: String) {}
        func pulseTarget(_ pid: ProcessID, color: String) {}
    }

    private func make(_ tier: AgentTier = .direct) throws -> (AgentPickHarness, Strip) {
        let h = try AgentPickHarness(), strip = Strip()
        h.setConfirmed(Configuration.Agent(tier: tier))
        h.service.attachPresence(display: strip)
        // It follows the live configuration, which other tests change after the harness is gone.
        addTeardownBlock { h.service.presence = nil }
        h.service.timing.directLead = 0
        h.service.pickList(refresh: false) { _ in }
        return (h, strip)
    }

    /// AIDA: who works the computer is told when the strip shows its act, not for a mere look; its turn over, the strip goes
    /// at once, and another Agent's stays.
    func testTheStripSaysWhoseActItShowsAndGoesWithThatTurn() throws {
        let (h, strip) = try make()
        var told: [String?] = []
        h.service.onWorking = { told.append($0) }
        h.service.pickList(refresh: false, h.service.agentCall { _ in })
        XCTAssertTrue(told.isEmpty); XCTAssertNotNil(strip.last)
        h.service.agentActs("codex-aida")
        act(h, "1")
        XCTAssertEqual(told.last, "codex-aida")
        h.service.agentFinished("claude"); XCTAssertNotNil(strip.last)
        h.service.agentFinished("codex-aida")
        XCTAssertNil(strip.last); XCTAssertEqual(told.last, .some(nil))
    }

    private func drain(_ h: AgentPickHarness) {
        for _ in 0..<200 where h.timers.contains(where: { $0.0 < PickPresence.idleTimeout }) { h.runTimers(maxDelay: PickPresence.idleTimeout - 0.001) }
    }

    @discardableResult
    private func go(_ h: AgentPickHarness, _ text: String) -> CLIPickOutcome? {
        let (_, steps, plan) = CLIGo.prepare(lines: text.components(separatedBy: "\n"))
        let request = CLIPickRunRequest(steps: steps, go: plan)
        var out: CLIPickOutcome?
        h.service.pickRun(request, h.service.agentStep(why: request.why) { out = $0 })
        drain(h)
        return out
    }

    private func act(_ h: AgentPickHarness, _ id: String, action: String = "press", text: String? = nil, why: String? = nil) {
        let request = CLIPickActRequest(ids: [id], action: action, text: text, why: why)
        h.service.pickAct(request, h.service.agentStep(why: why) { _ in })
        drain(h)
    }

    func testASingleActAndAScriptsStepLeaveTheSameRowsAndWhy() throws {
        let (one, single) = try make(), (two, script) = try make()
        act(one, "1:0", why: "Tidy up")
        go(two, "why Tidy up\np 0")
        let row = PickStepLine.of(try XCTUnwrap(one.announcements.last?.step))
        XCTAssertEqual(single.last?.steps, [PickStepRow(.done, row)])
        XCTAssertEqual(single.seen, script.seen)
        XCTAssertEqual(single.last?.why, "Tidy up")
        XCTAssertEqual(script.last?.why, "Tidy up")
        act(one, "1:1")
        XCTAssertNil(single.last?.why, "the call before does not lend its why")
    }

    func testAScriptTellsEachStepAsItEndsAndItsReplyAddsNothing() throws {
        let (h, strip) = try make()
        go(h, "why First\np 0\n~ p \"Export\"\nwhy Second\nw \"Session B\"\np \"Session B\"\np \"Import\"\np 2")
        let steps = try XCTUnwrap(strip.last?.steps)
        XCTAssertEqual(steps.map(\.mark), [.skipped, .done, .done, .failed])
        XCTAssertEqual(steps[0].text, L10n.t("pick.presence.miss.notFound.status", ["name": "Export"]))
        XCTAssertEqual(steps[1].text, PickStepLine.of(.wait(name: "Session B")))
        XCTAssertEqual(steps[3].text, L10n.t("pick.presence.miss.notFound.status", ["name": "Import"]))
        XCTAssertEqual(strip.last?.why, "Second")
    }

    func testPausesLooksAndConditionsShowNothing() throws {
        let (h, strip) = try make()
        go(h, "z 10\n?\nif \"Session A\"\np 0\nend")
        XCTAssertEqual(strip.last?.steps.map(\.mark), [.done])
    }

    func testARefusalInTheMiddleOfAnotherCallsStepLeavesItsRow() throws {
        let (h, strip) = try make(.confirm)
        h.service.pickAct(.init(ids: ["1:0"], action: "press"), h.service.agentStep { _ in })
        XCTAssertEqual(strip.last?.steps.map(\.mark), [.asking])
        let before = strip.last
        h.service.agentStep { _ in }(.refused(code: "NOT_FOUND", reason: "", otherElement: nil))
        XCTAssertEqual(strip.last, before)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertEqual(strip.last?.steps.map(\.mark), [.failed])
    }

    // MARK: Bubbles by tier

    func testDirectShowsNoBubbleExceptWhatIsAboutToBeEntered() throws {
        let (h, strip) = try make()
        act(h, "1:0", why: "Tidy up")
        XCTAssertTrue(h.canvas.bubbles.allSatisfy { $0 == nil }, "the strip says it")
        h.service.sendKeys = { _, _ in }
        h.service.typeKeys = { _, _ in }
        h.service.pickInput(.init(input: .type("hunter2"), why: "Sign in"), h.service.agentStep { _ in })
        let bubble = try XCTUnwrap(h.canvas.bubbles.compactMap { $0 }.last)
        drain(h)
        XCTAssertEqual([bubble.title, bubble.text], ["", ""])
        XCTAssertEqual(bubble.payload, "hunter2", "in full, before it goes")
        XCTAssertFalse(strip.seen.joined().contains { $0.text.contains("hunter2") })
        XCTAssertFalse(h.logs.contains { $0.contains("hunter2") })
    }

    func testConfirmAsksAndGuideSuggestsInBubbleAndBarAlike() throws {
        for (tier, key) in [(AgentTier.confirm, "app.agentPick.bar.confirm.title"), (.guide, "app.agentPick.bar.guide.title")] {
            let (h, _) = try make(tier)
            h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "Tidy up")) { _ in }
            let bubble = try XCTUnwrap(h.canvas.bubbles.compactMap { $0 }.last)
            XCTAssertEqual(bubble.title, L10n.t(key))
            XCTAssertEqual(bubble.text, "Tidy up")
        }
    }
}
