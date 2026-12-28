import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

/// PICK-KEYS: keys, typed text and clipboard text go the way every Agent step goes: announced with its cue, decided by
/// the tier on the controller, only to the target app, and reported as what really went out.
final class PickKeysTests: XCTestCase {
    typealias Harness = AgentPickHarness

    final class Sink {
        var keys: [[Int]] = []
        var typed: [String] = []
        var clipboard: [String] = []
        var takesClipboard = true
    }

    func make(_ tier: AgentTier, why needsNoLead: Bool = true) throws -> (Harness, Sink) {
        let h = try Harness()
        let sink = Sink()
        h.setConfirmed(Configuration.Agent(tier: tier))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.timing.postActSettleDelay = 0
        h.service.timing.postActRetryDelay = 0
        h.service.sendKeys = { _, codes in sink.keys.append(codes) }
        h.service.typeKeys = { _, text in sink.typed.append(text) }
        h.service.clipboardWrite = { _, text in sink.clipboard.append(text); return sink.takesClipboard }
        h.service.pickList(refresh: false) { _ in }
        return (h, sink)
    }

    func send(_ h: Harness, _ input: CLIPickInput, why: String? = nil) -> () -> CLIPickOutcome? {
        var out: CLIPickOutcome?
        h.service.pickInput(.init(input: input, why: why)) { out = $0 }
        return { out }
    }

    func settle(_ h: Harness) { for _ in 0..<8 { h.runTimers() } }

    // MARK: direct

    func testDirectAnnouncesThenSendsEveryCombinationInOrder() throws {
        let (h, sink) = try make(.direct)
        let out = send(h, .keys([[55, 0], [55, 8]]), why: "copy all")
        settle(h)
        XCTAssertEqual(sink.keys, [[55, 0], [55, 8]])
        guard case let .sent(tier, input, sent, _) = out() else { return XCTFail("expected sent, got \(String(describing: out()))") }
        XCTAssertEqual(tier, .direct)
        XCTAssertEqual(input.combos, ["cmd+a", "cmd+c"])
        XCTAssertEqual(sent, 2)
        XCTAssertEqual(h.announcements.last?.kind, .input, "shown before it went")
        XCTAssertEqual(h.announcements.last?.step, .keys(["cmd+a", "cmd+c"]))
        XCTAssertEqual(h.cues.first?.0, .act, "felt before it went")
        XCTAssertTrue(h.logs.contains { $0.contains("keys cmd+a cmd+c") }, "logged")
        XCTAssertEqual(h.service.callLog.last?.call, .input)
        XCTAssertEqual(h.service.callLog.last?.result, "sent")
        XCTAssertNil(h.service.active)
    }

    func testACueThatDoesNotPlaySendsNothing() throws {
        let (h, sink) = try make(.direct)
        h.cueWorks = false
        let out = send(h, .keys([[36]]))
        settle(h)
        XCTAssertTrue(sink.keys.isEmpty)
        guard case .refused = out() else { return XCTFail("expected a refusal, got \(String(describing: out()))") }
    }

    func testKeysStopWhenTheTargetIsNoLongerInFront() throws {
        let (h, sink) = try make(.direct)
        h.service.sendKeys = { [unowned h] _, codes in
            sink.keys.append(codes)
            h.front = (77, "com.apple.finder", "Finder") // the first combination took the keyboard elsewhere
        }
        let out = send(h, .keys([[55, 0], [55, 8], [53]]))
        settle(h)
        XCTAssertEqual(sink.keys, [[55, 0]], "nothing more goes to another app")
        guard case let .sent(_, _, sent, delta) = out() else { return XCTFail("expected sent, got \(String(describing: out()))") }
        XCTAssertEqual(sent, 1)
        XCTAssertNotNil(delta?.readBackFailure, "says why it stopped")
        XCTAssertEqual(h.service.callLog.last?.result, "sent-stopped")
    }

    func testTypedTextGoesAsItIsAndIsNeverLoggedOrShownInTheHeader() throws {
        let (h, sink) = try make(.direct)
        let out = send(h, .type("export TOKEN=hunter2"))
        settle(h)
        XCTAssertEqual(sink.typed, ["export TOKEN=hunter2"])
        guard case .sent(_, .type, 1, _) = out() else { return XCTFail("expected sent, got \(String(describing: out()))") }
        XCTAssertFalse(h.logs.contains { $0.contains("hunter2") })
        XCTAssertEqual(h.announcements.last?.step, .type)
        XCTAssertFalse(PickStepLine.of(.type).contains("hunter2"))
        XCTAssertEqual(h.service.callLog.last?.asked, "type 20 chars")
    }

    // MARK: confirm and guide

    func testConfirmSendsOnlyAfterThePersonApproves() throws {
        let (h, sink) = try make(.confirm)
        let out = send(h, .keys([[55, 9]]))
        h.runTimers(maxDelay: 0)
        XCTAssertTrue(sink.keys.isEmpty, "asked first")
        XCTAssertNil(out())
        XCTAssertEqual(h.announcements.last?.asks, true)
        XCTAssertEqual(h.cues.first?.0, .ask)
        guard case .confirmInput = h.service.active?.kind else { return XCTFail("expected a confirm session") }
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        h.runTimers(maxDelay: 1)
        XCTAssertEqual(sink.keys, [[55, 9]])
        XCTAssertTrue(h.cues.contains { $0.0 == .approve })
        guard case .sent(.confirm, _, 1, _) = out() else { return XCTFail("expected sent, got \(String(describing: out()))") }
    }

    /// Select all, copy and moving the view change nothing: never asked, whatever the tier, and `guide` wants no why.
    func testReadOnlyKeysAreNeverAsked() throws {
        for tier in [AgentTier.confirm, .guide] {
            let (h, sink) = try make(tier)
            let out = send(h, .keys([[55, 0], [55, 8], [121]]))
            settle(h)
            XCTAssertEqual(sink.keys, [[55, 0], [55, 8], [121]], "\(tier)")
            XCTAssertEqual(h.cues.first?.0, .act, "announced and felt all the same")
            XCTAssertFalse(h.cues.contains { $0.0 == .ask })
            XCTAssertEqual(h.announcements.last?.asks, false)
            guard case .sent(.direct, _, 3, _) = out() else { return XCTFail("expected sent, got \(String(describing: out()))") }
        }
    }

    /// One changing combination among them and the whole step is asked.
    func testACopyThenPasteIsAsked() throws {
        let (h, sink) = try make(.confirm)
        let out = send(h, .keys([[55, 8], [55, 9]]))
        h.runTimers(maxDelay: 0)
        XCTAssertTrue(sink.keys.isEmpty)
        XCTAssertNil(out())
        guard case .confirmInput = h.service.active?.kind else { return XCTFail("expected a confirm session") }
    }


    func testDenySendsNothing() throws {
        let (h, sink) = try make(.confirm)
        let out = send(h, .clipboard("rm -rf /"))
        h.runTimers(maxDelay: 0)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        h.runTimers(maxDelay: 1)
        XCTAssertTrue(sink.clipboard.isEmpty)
        guard case .refused("DECLINED", _, _, _) = out() else { return XCTFail("expected DECLINED, got \(String(describing: out()))") }
        XCTAssertTrue(h.cues.contains { $0.0 == .deny })
    }

    func testGuideNeedsWhyBeforeAnythingShows() throws {
        let (h, sink) = try make(.guide)
        let out = send(h, .keys([[36]]))
        settle(h)
        guard case .refused("NEEDS_WHY", _, _, _) = out() else { return XCTFail("expected NEEDS_WHY, got \(String(describing: out()))") }
        XCTAssertTrue(sink.keys.isEmpty)
        XCTAssertTrue(h.announcements.isEmpty)
    }

    func testTakeoverWhileAskedSendsNothing() throws {
        let (h, sink) = try make(.confirm)
        let out = send(h, .keys([[36]]))
        h.runTimers(maxDelay: 0)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        h.runTimers(maxDelay: 1)
        XCTAssertTrue(sink.keys.isEmpty)
        guard case .refused("TAKEOVER", _, _, _) = out() else { return XCTFail("expected TAKEOVER, got \(String(describing: out()))") }
    }

    // MARK: the clipboard

    func testClipboardSetWritesAndAFailedWriteIsARefusal() throws {
        let (h, sink) = try make(.direct)
        let ok = send(h, .clipboard("line 1\nline 2"))
        settle(h)
        XCTAssertEqual(sink.clipboard, ["line 1\nline 2"])
        guard case .sent(_, .clipboard, 1, _) = ok() else { return XCTFail("expected sent, got \(String(describing: ok()))") }
        sink.takesClipboard = false
        let failed = send(h, .clipboard("x"))
        settle(h)
        guard case .refused("CLIPBOARD_FAILED", _, _, _) = failed() else { return XCTFail("expected CLIPBOARD_FAILED, got \(String(describing: failed()))") }
    }



    // MARK: words and keys

    func testTheHeaderShowsKeysAsAMacKeyboardDoes() {
        XCTAssertEqual(PickKeyWords.shown("cmd+shift+z", on: .mac), "⌘⇧Z")
        XCTAssertEqual(PickKeyWords.shown("return", on: .mac), "↩")
        XCTAssertEqual(PickKeyWords.shown("cmd++", on: .mac), "⌘+")
        XCTAssertEqual(PickKeyWords.shown("cmd+a", on: .mac), "⌘A")
        XCTAssertTrue(PickStepLine.of(.keys(["cmd+a", "cmd+c"])).contains(PickKeyWords.shown("cmd+a")), "as on this system")
    }

    func testWhatCountsAsReadOnly() {
        XCTAssertTrue(CLIPickInput.keys([[54, 0]]).readOnly, "either ⌘")
        XCTAssertTrue(CLIPickInput.keys([[116], [115], [119]]).readOnly)
        XCTAssertFalse(CLIPickInput.keys([[55, 7]]).readOnly, "cut")
        XCTAssertFalse(CLIPickInput.keys([[55, 56, 8]]).readOnly, "another shortcut")
        XCTAssertFalse(CLIPickInput.keys([[36]]).readOnly)
        XCTAssertFalse(CLIPickInput.keys([[125]]).readOnly, "an arrow chooses in a list")
        XCTAssertFalse(CLIPickInput.type("a").readOnly)
        XCTAssertFalse(CLIPickInput.clipboard("a").readOnly)
    }
    func testReadingTheClipboardAsksNothingAndIsLogged() throws {
        let (h, _) = try make(.confirm)
        h.service.clipboardRead = { CLIPickClipboard(text: "copied text") }
        var got: CLIPickClipboard?
        h.service.pickClipboard { if case .success(let board) = $0 { got = board } }
        XCTAssertEqual(got?.text, "copied text")
        XCTAssertNil(h.service.active)
        XCTAssertTrue(h.announcements.isEmpty)
        XCTAssertTrue(h.logs.contains(L10n.t("app.agentPick.log.clipboardRead", ["count": 11])))
        XCTAssertFalse(h.logs.contains { $0.contains("copied text") })
    }
}
