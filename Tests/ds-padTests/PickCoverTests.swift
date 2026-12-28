import CoreGraphics
import DSConfig
import XCTest
@testable import DSTesting
@testable import ds_pad

/// F32 (device report 2026-12-03): only what would really receive a page's real click counts as covering it. The
/// Dock's transparent full-screen window refused almost every point in a window that was not maximised.
final class PickCoverTests: XCTestCase {
    typealias Harness = AgentPickHarness

    static func window(pid: pid_t, name: String, layer: Int, _ rect: CGRect, alpha: Double = 1) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowOwnerName as String: name,
         kCGWindowLayer as String: NSNumber(value: layer), kCGWindowAlpha as String: NSNumber(value: alpha),
         kCGWindowBounds as String: rect.dictionaryRepresentation as NSDictionary]
    }

    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let chrome = CGRect(x: 100, y: 40, width: 1000, height: 700)

    func testTheDocksTransparentFullScreenWindowDoesNotCoverThePage() {
        let list = [Self.window(pid: 70, name: "Dock", layer: 20, screen), Self.window(pid: 88, name: "Google Chrome", layer: 0, chrome)]
        let owner = PickCover.topNormalWindow(in: list, at: CGPoint(x: 250, y: 214), ownPid: 999)
        XCTAssertEqual(owner?.pid, 88, "the layer-20 Dock window is skipped; the browser's own window is on top")
        let verdict = PickCover.decide(PickPointAnswer(hit: .unanswered(reason: "no-element-at-point"), target: nil),
                                       targetPid: 88, ownPid: 999, window: { owner })
        XCTAssertEqual(verdict, .clear(fallback: "no-element-at-point"))
    }

    func testANormalWindowOfAnotherAppOverThePointCovers() {
        let notes = CGRect(x: 200, y: 150, width: 300, height: 200)
        let list = [Self.window(pid: 70, name: "Dock", layer: 20, screen), Self.window(pid: 501, name: "Notes", layer: 0, notes),
                    Self.window(pid: 88, name: "Google Chrome", layer: 0, chrome)]
        let owner = PickCover.topNormalWindow(in: list, at: CGPoint(x: 250, y: 214), ownPid: 999)
        XCTAssertEqual(owner?.pid, 501)
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .unanswered(reason: "hit-test-failed"), target: nil),
                                        targetPid: 88, ownPid: 999, window: { owner }),
                       .covered(by: "Notes", dock: false))
        // Our own glow windows and invisible windows never count.
        let ours = [Self.window(pid: 999, name: "DS Control", layer: 0, screen), Self.window(pid: 502, name: "Ghost", layer: 0, screen, alpha: 0),
                    Self.window(pid: 88, name: "Google Chrome", layer: 0, chrome)]
        XCTAssertEqual(PickCover.topNormalWindow(in: ours, at: CGPoint(x: 250, y: 214), ownPid: 999)?.pid, 88)
    }

    func testTheHitTestIsPrimaryAndHelperProcessesAreTheTarget() {
        let target = PickPointApp(pid: 88, name: "Google Chrome", bundle: "com.google.Chrome", bundlePath: "/Applications/Google Chrome.app")
        let helper = PickPointApp(pid: 91, name: "Google Chrome Helper", bundle: "com.google.Chrome.helper",
                                  bundlePath: "/Applications/Google Chrome.app/Contents/Frameworks/x/Helpers/Google Chrome Helper.app")
        var windowAsked = false
        let window: () -> (pid: pid_t, name: String?)? = { windowAsked = true; return (501, "Notes") }
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .app(target), target: target), targetPid: 88, ownPid: 999, window: window),
                       .clear(fallback: nil))
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .app(helper), target: target), targetPid: 88, ownPid: 999, window: window),
                       .clear(fallback: nil))
        XCTAssertFalse(windowAsked, "an answer from the hit test is not second-guessed by the window list")
        // A look-alike path beside the bundle is not inside it.
        let other = PickPointApp(pid: 92, name: "Imposter", bundlePath: "/Applications/Google Chrome.app2/x.app")
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .app(other), target: target), targetPid: 88, ownPid: 999, window: window),
                       .covered(by: "Imposter", dock: false))
        // The hit test answering with this App itself: the window list decides, and the reply says so.
        let own = PickPointApp(pid: 999, name: "DS Control")
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .app(own), target: target), targetPid: 88, ownPid: 999, window: { nil }),
                       .clear(fallback: "own-window"))
    }

    private func pressFirst(_ h: Harness) -> CLIPickOutcome? {
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(h.web.generation):0"], action: "press", noRefresh: true)) { out = $0 }
        h.runTimers()
        return out
    }

    func testAHitOnTheDockRefusesWithTheDockHint() throws {
        let h = try Harness()
        let dock = PickPointApp(pid: 70, name: "Dock", bundle: PickCover.dockBundle, bundlePath: "/System/Library/CoreServices/Dock.app")
        h.ax.pointAnswer = PickPointAnswer(hit: .app(dock), target: PickPointApp(pid: 88))
        h.service.windowOwnerAt = { _ in (pid: 88, name: "Google Chrome") }
        guard case let .refused(code, reason, _, _) = pressFirst(h) else { return XCTFail("expected a refusal") }
        XCTAssertEqual(code, "OBSCURED_BY_DOCK")
        XCTAssertTrue(reason.contains("Dock"), reason)
        XCTAssertTrue(h.realClicks.isEmpty, "nothing clicked")
        XCTAssertEqual(h.ax.pointsAsked, [CGPoint(x: 250, y: 214)])
        let reply = PickDescriber.outcome(.refused(code: code, reason: reason, otherElement: nil), requestedIds: ["1:0"])
        XCTAssertTrue(reply.lines.contains(L10n.t("cli.pick.obscuredByDock.hint")), "\(reply.lines)")
    }

    func testTheBrowserAnsweringTheHitTestClicksAndTheWindowListFallbackIsSaid() throws {
        let h = try Harness()
        h.ax.pointAnswer = PickPointAnswer(hit: .app(PickPointApp(pid: 88, name: "Google Chrome")), target: nil)
        guard case let .acted(_, el, _, _, _, _, _, _) = pressFirst(h) else { return XCTFail("expected acted") }
        XCTAssertEqual(h.realClicks, [CGPoint(x: 250, y: 214)])
        XCTAssertTrue(el.actionNotes.isEmpty, "\(el.actionNotes)")

        let again = try Harness()
        again.service.windowOwnerAt = { _ in nil }
        guard case let .acted(_, el2, _, _, _, _, _, _) = pressFirst(again) else { return XCTFail("expected acted") }
        XCTAssertEqual(el2.actionNotes, [AgentPickService.cliMsg("cli.pick.act.coverWindowList.status",
                                                                 ["reason": AgentPickService.cliMsg("cli.pick.cover.noElement.label")])])
    }
}
