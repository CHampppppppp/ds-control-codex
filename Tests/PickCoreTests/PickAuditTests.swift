import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

/// The 2026-12-03 audit's findings in the Agent pick service, one guard per finding (F1, F2, F4, F5, F7, F10, F12, F13).
final class PickAuditTests: XCTestCase {
    typealias Harness = AgentPickHarness

    // MARK: F10 — app matching: no alias table, exact then unique substring, the reply names the app

    func testAppMatchingIsExactThenUniqueSubstringWithoutAliases() throws {
        let h = try Harness()
        let oneNote: AgentPickService.AppRef = (51, "com.microsoft.onenote.mac", "Microsoft OneNote")
        let notes: AgentPickService.AppRef = (52, "com.apple.Notes", "Notes")
        let chrome: AgentPickService.AppRef = (53, "com.google.Chrome", "Google Chrome")
        h.service.runningApps = { [oneNote, chrome] }

        // Only OneNote runs: "note" is a unique substring, so it binds, and the binding names the app.
        guard case let .success(bound) = h.service.matchApp(query: "note") else { return XCTFail("expected a match") }
        XCTAssertEqual(bound.pid, oneNote.pid)
        XCTAssertEqual(h.service.appMatchNote(query: "note", bound: bound),
                       AgentPickService.cliMsg("cli.pick.appMatched.status", ["query": "note", "app": "Microsoft OneNote"]))
        XCTAssertNil(h.service.appMatchNote(query: "microsoft onenote", bound: bound), "the app's own name needs no note")

        // No alias table: "safari" is not running, so it is not found (no built-in mapping to a bundle).
        guard case let .failure(missing) = h.service.matchApp(query: "safari") else { return XCTFail("expected NOT_FOUND") }
        XCTAssertEqual(missing.code, "NOT_FOUND")
        // The browser is still found by the words of its own name.
        guard case let .success(found) = h.service.matchApp(query: "chrome") else { return XCTFail("expected Chrome") }
        XCTAssertEqual(found.pid, chrome.pid)

        // Both run: the exact name wins; a substring both contain refuses and lists the candidates.
        h.service.runningApps = { [oneNote, notes, chrome] }
        guard case let .success(exact) = h.service.matchApp(query: "NOTES") else { return XCTFail("expected Notes") }
        XCTAssertEqual(exact.pid, notes.pid)
        guard case let .failure(ambiguous) = h.service.matchApp(query: "note") else { return XCTFail("expected AMBIGUOUS_TARGET") }
        XCTAssertEqual(ambiguous.code, "AMBIGUOUS_TARGET")
        XCTAssertTrue(ambiguous.reason.contains("Microsoft OneNote") && ambiguous.reason.contains("Notes"), ambiguous.reason)
    }

    func testAnActOnASubstringMatchedAppNamesTheApp() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.runningApps = { [(42, "com.anthropic.claudefordesktop", "Claude")] }
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", app: "clau")) { out = $0 }
        h.runTimers()
        guard case let .acted(_, el, _, _, _, _, _, _) = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertTrue(el.actionNotes.contains { $0.contains("Claude") }, "\(el.actionNotes)")
    }

    // MARK: helpers

    func direct(_ h: Harness, lead: Double = 0) {
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = lead
        h.service.timing.directLinger = 0
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
    }

    func takeover(_ h: Harness) {
        _ = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        _ = h.feed(DesktopInput.Snapshot())
    }

    // MARK: F1 / F13 — a stop while performing or scrolling says what really happened

    func testTakeoverWhileAnActIsPerformingSaysItWasDone() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        h.ax.holdActivate = true
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.runTimers()
        XCTAssertEqual(h.ax.activated, [1], "the press is under way")
        takeover(h)
        XCTAssertNil(out, "the press in flight answers first")
        XCTAssertTrue(h.cues.map(\.0).contains(.takeover))
        h.ax.heldActivations.forEach { $0() }
        guard case let .acted(_, _, _, _, _, _, _, delta) = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertNotNil(delta?.readBackFailure, "done, then stopped: not read back because of the stop")
        XCTAssertNil(h.service.active)
    }

    func testTakeoverMidScrollReportsThePagesScrolled() throws {
        let h = try Harness()
        direct(h)
        h.front = (88, "com.google.Chrome", "Google Chrome")
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 3)) { out = $0 }
        XCTAssertEqual(h.web.sentCommands.filter { $0.0 == "page.scroll" }.count, 5, "page one scrolled; page two waits its gap")
        takeover(h)
        h.runTimers()
        guard case let .scrolledInterrupted(report) = out else { return XCTFail("expected scrolledInterrupted, got \(String(describing: out))") }
        XCTAssertEqual(report.pagesDone, 1)
        XCTAssertEqual(report.pagesAsked, 3)
        XCTAssertEqual(report.stopCode, "TAKEOVER")
        XCTAssertEqual(report.dy, 600)
        XCTAssertEqual(h.web.sentCommands.filter { $0.0 == "page.scroll" }.count, 5, "no step after the stop")
    }

    func testAWebScrollStepFailingAfterEarlierStepsSaysHowFar() throws {
        let h = try Harness()
        direct(h)
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.web.scrollFailAfter = 7
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 2)) { out = $0 }
        h.runTimers()
        guard case let .scrolledInterrupted(report) = out else { return XCTFail("expected scrolledInterrupted, got \(String(describing: out))") }
        XCTAssertEqual(report.pagesDone, 1)
        XCTAssertEqual(report.dy, 7 * 120)
        XCTAssertNotNil(report.stopCode)

        // The first step failing moved nothing: that stays a refusal.
        h.web.scrollFailAfter = 0
        h.web.scrollsAnswered = 0
        var first: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { first = $0 }
        h.runTimers()
        guard case .refused = first else { return XCTFail("expected refused, got \(String(describing: first))") }
    }

    // MARK: F2 — native scroll: measured, or said to be not read back

    func testANativeScrollWhoseReadBackFailsIsNotAtTheEdge() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        // The read before the scroll works; the one after it does not.
        h.ax.refreshAnswer = h.ax.openAnswer
        h.ax.onRefreshCall = { [unowned h] in if h.ax.refreshes >= 2 { h.ax.refreshAnswer = nil; h.ax.openAnswer = nil } }
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { out = $0 }
        h.runTimers()
        guard case let .scrolledInterrupted(report) = out else { return XCTFail("expected scrolledInterrupted, got \(String(describing: out))") }
        XCTAssertNotNil(report.readBackFailure)
        XCTAssertNil(report.dy, "native movement is not guessed")
        XCTAssertFalse(h.webCues.contains { $0.0 == .edge }, "no edge cue without a read back")
        XCTAssertFalse(h.nativeScrolls.isEmpty)
        let logged = L10n.t("pick.log.scrollReadBackFailed.status", ["error": report.readBackFailure ?? ""])
        XCTAssertTrue(h.logs.contains(logged), "\(h.logs)")
    }

    func testANativeScrollIsMeasuredFromTheElementsItMoved() throws {
        let h = try Harness()
        direct(h)
        let rects = [CGRect(x: 80, y: 320, width: 140, height: 32), CGRect(x: 320, y: 520, width: 140, height: 32)]
        h.ax.openAnswer = pickSnapshot(rects)
        h.service.pickList(refresh: false) { _ in }
        let shifted = pickSnapshot(rects.map { $0.offsetBy(dx: 0, dy: -200) }, generation: 2)
        h.ax.refreshAnswer = h.ax.openAnswer
        h.ax.onRefreshCall = { [unowned h] in if h.ax.refreshes >= 2 { h.ax.refreshAnswer = shifted } }
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { out = $0 }
        h.runTimers()
        guard case let .scrolled(_, _, _, _, dy, atEdge, _) = out else { return XCTFail("expected scrolled, got \(String(describing: out))") }
        XCTAssertEqual(dy, 200, "what moved, not what was asked")
        XCTAssertFalse(atEdge)

        h.ax.onRefreshCall = nil
        h.ax.openAnswer = shifted
        h.ax.refreshAnswer = shifted
        h.service.pickList(refresh: false) { _ in }
        var edge: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { edge = $0 }
        h.runTimers()
        guard case let .scrolled(_, _, _, _, _, atEdgeNow, _) = edge else { return XCTFail("expected scrolled, got \(String(describing: edge))") }
        XCTAssertTrue(atEdgeNow, "nothing moved on a real read back: the edge")
    }

    // MARK: F4 — a direct scroll goes the acts' way

    func testADirectScrollIsCuedWaitsTheLeadAndWaitsForThePerson() throws {
        let h = try Harness()
        direct(h, lead: 0.12)
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { out = $0 }
        XCTAssertTrue(h.cues.map(\.0).contains(.act), "the announce cue plays with the highlight")
        XCTAssertTrue(h.nativeScrolls.isEmpty, "nothing scrolls before the reaction delay")
        XCTAssertTrue(h.timers.contains { abs($0.0 - 0.12) < 1e-9 })
        h.service.personInput()
        h.runTimers(maxDelay: 1.0)
        XCTAssertNil(out, "held while the person works, not refused")
        XCTAssertTrue(h.nativeScrolls.isEmpty)
        XCTAssertTrue(h.cues.map(\.0).contains(.hold))
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        h.runTimers(maxDelay: 2.0)
        XCTAssertTrue(h.cues.map(\.0).contains(.release))
        XCTAssertFalse(h.nativeScrolls.isEmpty, "scrolled once the person was still")
        h.runTimers()
        XCTAssertNotNil(out)
    }

    func testARunScrollStepWaitsTheStepDelay() throws {
        let h = try Harness()
        direct(h, lead: 0)
        h.front = (88, "com.google.Chrome", "Google Chrome")
        var out: CLIPickOutcome?
        h.service.pickRun(.init(steps: [CLIPickRunStep(index: 1, raw: "scroll down", kind: .scroll(direction: "down", pages: 1))],
                                stepDelay: 0.7)) { out = $0 }
        h.runTimers(maxDelay: 0.5)
        XCTAssertTrue(h.web.sentCommands.filter { $0.0 == "page.scroll" }.isEmpty, "the run's step delay holds the scroll too")
        for _ in 0..<6 { h.runTimers(maxDelay: 1.0) }
        guard case let .ran(report) = out else { return XCTFail("expected ran, got \(String(describing: out))") }
        XCTAssertNil(report.failure)
        XCTAssertEqual(h.web.sentCommands.filter { $0.0 == "page.scroll" }.count, 5)
    }

    func testTakeoverDuringARunStepInFlightEndsTheRunAfterThatStep() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        h.ax.holdActivate = true
        var out: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button Session A", kind: .find(kind: "button", label: "Session A", action: "press", text: nil)),
            CLIPickRunStep(index: 2, raw: "find button Session B", kind: .find(kind: "button", label: "Session B", action: "press", text: nil)),
        ])) { out = $0 }
        h.runTimers(maxDelay: 1.0)
        XCTAssertEqual(h.ax.activated.count, 1)
        takeover(h)
        XCTAssertNil(out, "the step in flight answers first")
        h.ax.holdActivate = false
        h.ax.heldActivations.forEach { $0() }
        for _ in 0..<4 { h.runTimers(maxDelay: 1.0) }
        guard case let .ran(report) = out else { return XCTFail("expected ran, got \(String(describing: out))") }
        XCTAssertEqual(report.completed.map(\.step), [1], "step 1 was done and is reported")
        XCTAssertNotNil(report.failure)
        XCTAssertEqual(h.ax.activated.count, 1, "no step after the stop")
    }

    // MARK: F7 — a cue no one felt is no announcement

    func testAnActWhoseCueDidNotPlayIsRefused() throws {
        let h = try Harness()
        direct(h)
        h.service.pickList(refresh: false) { _ in }
        h.cueWorks = false
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.runTimers()
        guard case let .refused(code, reason, _, _) = out else { return XCTFail("expected refused, got \(String(describing: out))") }
        XCTAssertEqual(code, "NOT_PICKABLE")
        // The controller is here, so it is a playback failure, with its reason (not "the controller is away").
        let why = AgentPickService.cliMsg("cli.pick.cueReason.player.label")
        XCTAssertEqual(reason, AgentPickService.cliMsg("cli.pick.err.cuePlayback.error", ["reason": why]))
        XCTAssertTrue(h.ax.activated.isEmpty)
    }

    // MARK: F14 — a takeover while the ring lingers is felt

    func testTakeoverWhileLingeringPlaysTheCue() throws {
        let h = try Harness()
        direct(h)
        h.service.timing.directLinger = 1.0
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.runTimers(maxDelay: 0.5)
        XCTAssertNotNil(out)
        h.cues.removeAll()
        takeover(h)
        XCTAssertEqual(h.cues.map(\.0), [.takeover])
    }

    // MARK: F12 — a page write that did not take is pasted for real, the clipboard restored, and said

    func testAPageValueThatDidNotTakeIsPastedAndSaidSo() throws {
        let h = try Harness()
        direct(h)
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.web.items = [["id": "1:0", "kind": "input", "label": "Name", "rect": ["left": 100.0, "top": 80.0, "width": 200.0, "height": 28.0]]]
        h.service.pickList(refresh: false) { _ in }
        h.web.remoteFailures["element.input"] = .remote("VALUE_NOT_SET", reply: WebLink.RemoteReply(
            ["code": "VALUE_NOT_SET", "readBack": "old", "why": "reverted"]))
        h.web.commandReplies["element.locate"] = ["id": "1:0", "realClick": ["x": 300.0, "y": 200.0]]
        var pasted: [(String, PickTextMode)] = []
        h.service.pasteText = { _, text, mode, done in pasted.append((text, mode)); done() }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "fill", text: "hello", noRefresh: true)) { out = $0 }
        h.runTimers()
        XCTAssertEqual(h.realClicks, [CGPoint(x: 300, y: 200)], "focused by a real click")
        XCTAssertEqual(pasted.map(\.0), ["hello"])
        XCTAssertEqual(pasted.map(\.1), [.fill])
        guard case let .acted(_, _, _, _, fallback, reason, _, _) = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertTrue(fallback, "Fallback used:")
        XCTAssertEqual(reason, AgentPickService.cliMsg("cli.pick.act.pastedInstead.status",
                                                       ["reason": PickFacts.pageReason("reverted")]))
        XCTAssertTrue(h.webCues.contains { $0.0 == .fallback }, "the fallback is felt")
    }

    func testTheRefusalCarriesTheOptionsTheExtensionSent() {
        let el = CLIPickElement(id: "1:0", kind: "select", label: "Size", position: "", rect: [0, 0, 1, 1], actions: ["fill"])
        let err = PickWebError.element(WebLink.Failure.remote("option-not-found", reply: WebLink.RemoteReply(["options": ["S", "M"]])),
                                       element: el, appName: "Chrome", fallbackKey: "cli.pick.err.webInputFailed.error")
        XCTAssertEqual(err.code, "NO_SUCH_OPTION")
        XCTAssertTrue(err.reason.contains("S, M"), err.reason)
    }


    /// F32: another app's window over the real-click point refuses OBSCURED and clicks nothing; the browser's own
    /// window there clicks.
    func testAnotherAppsWindowOverThePageRefusesTheRealClick() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.pickList(refresh: false) { _ in }
        h.service.windowOwnerAt = { _ in (pid: 501, name: "Notes") }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", noRefresh: true)) { out = $0 }
        h.runTimers()
        guard case let .refused(code, reason, _, _) = out else { return XCTFail("expected refusal, got \(String(describing: out))") }
        XCTAssertEqual(code, "OBSCURED")
        XCTAssertTrue(reason.contains("Notes"), reason)
        XCTAssertTrue(h.realClicks.isEmpty, "nothing clicked")

        h.service.windowOwnerAt = { _ in (pid: 88, name: "Google Chrome") }
        h.service.pickList(refresh: false) { _ in }
        var again: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(h.web.generation):0"], action: "press", noRefresh: true)) { again = $0 }
        h.runTimers()
        guard case .acted = again else { return XCTFail("expected acted, got \(String(describing: again))") }
        XCTAssertEqual(h.realClicks, [CGPoint(x: 250, y: 214)])
    }
}
