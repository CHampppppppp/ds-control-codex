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

/// PICK-EGO (refactor-design §四 C, spec 03): the AX adapter reads without changing the app, `prepare` is its only
/// writer and says what it did, every fallback and refusal is in the result, and the D1 hit test decides once.
final class AXAdapterTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var ax: AXFake!, executor: StepExecutor!, source: AXSource<AXFake>!
    var clicks: [(CGPoint, Bool)] = []

    override func setUp() {
        ax = AXFake(); executor = StepExecutor()
        ax.apps[42] = 100
        ax.add(100, "AXApplication", nil, children: []) { $0.links["AXFocusedWindow"] = 1 }
        ax.add(1, "AXWindow", CGRect(x: 100, y: 100, width: 800, height: 600), children: [2, 3])
        ax.add(2, "AXButton", CGRect(x: 120, y: 120, width: 60, height: 24), title: "A", actions: ["AXPress", "AXShowMenu"])
        ax.add(3, "AXTextField", CGRect(x: 120, y: 200, width: 300, height: 24))
        source = AXSource(transport: ax, executor: executor, reader: AXReader(transport: ax, clock: { [ax] in ax!.now }))
        source.click = { [weak self] point, right in self?.clicks.append((point, right)) }
    }

    private func open(pid: ProcessID = 42) -> PickSnapshot? {
        var got: PickSnapshot??
        source.open(pid: pid, bundle: "app", screens: [screen]) { got = .some($0) }
        executor.advance(1)
        return got ?? nil
    }
    private func refresh() -> PickSnapshot? {
        var got: PickSnapshot?
        source.refresh { got = $0 }
        return got
    }

    // MARK: reading never writes

    func testReadingNeverWritesAndPrepareIsTheOnlyWriter() {
        source.chromium = { $0 == 42 }
        var text: AXSource<AXFake>.TextRead?
        source.readTextReport(pid: 42, screens: [screen]) { text = $0 }
        XCTAssertEqual(text?.needsPrepare, true, "the read says the tree is not switched on")
        XCTAssertTrue(ax.setCalls.isEmpty, "readText writes nothing")

        var prepared: PickPrepareResult?
        source.prepare(pid: 42) { prepared = $0 }
        XCTAssertEqual(prepared, .switched(accepted: true))
        XCTAssertEqual(ax.setCalls.map(\.1), ["AXManualAccessibility", "AXEnhancedUserInterface"])
        source.prepare(pid: 42) { prepared = $0 }
        XCTAssertEqual(prepared, .alreadyDone)

        let snapshot = open()!
        XCTAssertEqual(snapshot.stats.switched, false, "already prepared: open does not write again")
        _ = refresh()
        var probe: PickProbe?
        source.probeResult(snapshot.identities[0]) { probe = $0 }
        XCTAssertEqual(probe, .live(PickRect(CGRect(x: 120, y: 120, width: 60, height: 24))))
        XCTAssertEqual(ax.setCalls.count, 2, "refresh and probe write nothing")
        source.readTextReport(pid: 42, screens: [screen]) { text = $0 }
        XCTAssertEqual(text?.needsPrepare, false)
    }

    func testANativeAppNeedsNoPrepareAndARefreshNeverSwitches() {
        var prepared: PickPrepareResult?
        source.prepare(pid: 42) { prepared = $0 }
        XCTAssertEqual(prepared, .notNeeded)
        _ = open()
        source.chromium = { _ in true }   // detected later: a refresh still does not write
        _ = refresh()
        XCTAssertTrue(ax.setCalls.isEmpty)
    }

    func testTheWebEngineIsDetectedByCapabilityNotByName() {
        ax.items[100]!.settable = ["AXManualAccessibility"]
        let snapshot = open()
        XCTAssertEqual(snapshot?.stats.switched, true)
        XCTAssertEqual(ax.setCalls.first?.1, "AXManualAccessibility")
        // F5: the write is never silent: the reply carries a read note (and the service logs it).
        let notes = AgentPickService.axReadNotes(snapshot!.stats)
        XCTAssertTrue(notes.contains(AgentPickService.cliMsg("cli.pick.read.axSwitched.status")), "\(notes)")
        // A later read of the same app writes nothing.
        let writes = ax.setCalls.count
        source.refresh { _ in }
        executor.advance(1)
        XCTAssertEqual(ax.setCalls.count, writes, "a refresh never writes")
    }

    func testARefusedSwitchIsReported() {
        source.chromium = { _ in true }
        ax.setWorks = { _, _ in false }
        let snapshot = open()
        XCTAssertEqual(snapshot?.stats.switched, false)
        XCTAssertEqual(snapshot?.stats.switchRefused, true)
    }

    // MARK: no silent fallback in reads

    func testTheWindowUsedIsReportedWhenNotTheFocusedOne() {
        ax.items[100]!.links = ["AXMainWindow": 1]
        XCTAssertEqual(open()?.stats.windowSource, "main")
        ax.items[100]!.links = [:]
        ax.items[100]!.lists["AXWindows"] = [1]
        XCTAssertEqual(open()?.stats.windowSource, "other")
        ax.items[100]!.links = ["AXFocusedWindow": 1]
        XCTAssertNil(open()?.stats.windowSource)
    }

    func testAMenuOpenedByAPressIsReadAndReported() {
        let snapshot = open()!
        ax.add(50, "AXMenu", CGRect(x: 150, y: 140, width: 200, height: 44), children: [51], title: "Actions")
        ax.add(51, "AXMenuItem", CGRect(x: 150, y: 144, width: 200, height: 22), title: "Copy", actions: ["AXPress"])
        ax.items[100]!.children = [1, 50]
        var outcome: PickOutcome?
        source.activate(snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.done, .pressed)
        let menu = refresh()
        XCTAssertEqual(menu?.menu, true)
        XCTAssertEqual(menu?.stats.rootedAtMenu, true)
        XCTAssertEqual(menu?.stats.menuTitle, "Actions")
        ax.items[100]!.children = [1]   // the menu closed
        let back = refresh()
        XCTAssertEqual(back?.menu, false)
        XCTAssertEqual(back?.stats.leftMenu, true)
        XCTAssertEqual(back?.stats.rootedAtMenu, false)
    }

    func testUnreadableNodesAndActionsAreCounted() {
        ax.add(4, "AXGroup", CGRect(x: 200, y: 300, width: 100, height: 100)) { $0.timeout = true }
        ax.items[1]!.children = [2, 3, 4]
        XCTAssertEqual(open()?.stats.droppedSubtrees, 1)
    }

    func testTheLastReReadIsAcceptedOpenlyWhenStillEmpty() {
        ax.items[1]!.children = []
        let snapshot = open()
        XCTAssertEqual(snapshot?.elements.count, 0)
        XCTAssertEqual(snapshot?.stats.retried, true)
        XCTAssertEqual(snapshot?.stats.acceptedPending, true)
        ax.items[1]!.children = [2]
        XCTAssertEqual(open()?.stats.acceptedPending, false)
    }

    func testProbeSaysWhyAnElementCannotBeUsed() {
        let snapshot = open()!
        var probe: PickProbe?
        source.probeResult(999) { probe = $0 }
        XCTAssertEqual(probe, .unknownIdentity)
        ax.items[2]!.enabled = false
        source.probeResult(snapshot.identities[0]) { probe = $0 }
        XCTAssertEqual(probe, .disabled)
        ax.items[2] = nil
        source.probeResult(snapshot.identities[0]) { probe = $0 }
        XCTAssertEqual(probe, .gone)
        ax.add(20, "AXWindow", CGRect(x: 0, y: 0, width: 400, height: 400))
        ax.items[100]!.links["AXFocusedWindow"] = 20
        source.probeResult(snapshot.identities[1]) { probe = $0 }
        XCTAssertEqual(probe, .windowChanged)
    }

    // MARK: actions say what they did

    func testAFillWithoutAReadBackIsUnverifiedNotExact() {
        ax.items[3]!.valueSettable = true
        let snapshot = open()!
        var typed = 0
        source.enterText = { _, _, _ in typed += 1 }
        ax.setStringBehavior = { _, _, _, item in item.value = nil; return true }   // accepted, but unreadable
        var outcome: PickOutcome?
        source.enterText(.forAdapterTests(), "hello", mode: .fill, identity: snapshot.identities[1]) { outcome = $0 }
        XCTAssertEqual(outcome?.fillStatus, "unverified")
        XCTAssertNil(outcome?.valuePreview, "no value is claimed that was not read")
        XCTAssertEqual(typed, 0, "an accepted write is not typed a second time")
    }

    func testAnAgentMenuRefusalSaysWhy() {
        let snapshot = open()!
        var outcome: PickOutcome?
        source.performAction(.forAdapterTests(), .menu, identity: snapshot.identities[1]) { outcome = $0 }
        XCTAssertEqual(outcome?.noneReason, .showMenuMissing)
        source.performAction(.forAdapterTests(), .menu, identity: snapshot.identities[0]) { outcome = $0 }
        executor.advance(0.4)
        XCTAssertEqual(outcome?.noneReason, .menuNotSeen)
        ax.items[2]!.pressWorks = false
        source.performAction(.forAdapterTests(), .menu, identity: snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.noneReason, .showMenuFailed)
        source.chromium = { _ in true }
        source.performAction(.forAdapterTests(), .menu, identity: snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.noneReason, .webContentMenu)
        source.performAction(.forAdapterTests(), .increment, identity: snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.noneReason, .stepFailed)
        source.enterText(.forAdapterTests(), "x", mode: .fill, identity: snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.noneReason, .notAnInput)
        XCTAssertTrue(clicks.isEmpty)
    }

    // MARK: D1 hit test

    private func hit(_ identity: Int) -> AXHitResult? {
        var result: AXHitResult?
        source.hitTest(identity) { result = $0 }
        return result
    }

    func testTheHitTestAcceptsTheElementWhatIsInsideItAndASameSizedWrapper() {
        let snapshot = open()!
        let button = snapshot.identities[0]
        ax.hitAt = { _ in 2 }
        XCTAssertEqual(hit(button), .ok(CGPoint(x: 150, y: 132)))
        ax.add(7, "AXImage", CGRect(x: 130, y: 124, width: 16, height: 16)) { $0.links["AXParent"] = 2 }
        ax.hitAt = { _ in 7 }
        XCTAssertEqual(hit(button), .ok(CGPoint(x: 150, y: 132)), "inside the element")
        ax.add(8, "AXGroup", CGRect(x: 119, y: 119, width: 62, height: 26))
        ax.items[2]!.links["AXParent"] = 8
        ax.hitAt = { _ in 8 }
        XCTAssertEqual(hit(button), .ok(CGPoint(x: 150, y: 132)), "a wrapper that is the same stop")
    }

    func testTheHitTestSaysWhatIsOnTop() {
        let snapshot = open()!
        ax.add(9, "AXSheet", CGRect(x: 100, y: 100, width: 800, height: 400), title: "Save changes?")
        ax.items[2]!.links["AXParent"] = 1
        ax.items[1]!.links["AXParent"] = 100
        ax.hitAt = { _ in 9 }
        XCTAssertEqual(hit(snapshot.identities[0]), .obscured(by: "Sheet \"Save changes?\""))
        ax.hitAt = { _ in 1 }
        XCTAssertEqual(hit(snapshot.identities[0]), .obscured(by: "Window"), "the window around it is not the element")
    }

    func testTheHitTestReportsOffscreenAndFailures() {
        let snapshot = open()!
        XCTAssertEqual(hit(999), .failed(reason: "unknown-identity"))
        XCTAssertEqual(hit(snapshot.identities[0]), .failed(reason: "no-element-at-point"))
        ax.hitFails = true
        XCTAssertEqual(hit(snapshot.identities[0]), .failed(reason: "hit-test-failed"))
        let found = source.session!.found[snapshot.identities[0]]!
        XCTAssertEqual(source.hitTestNow(found, screens: [CGRect(x: 2000, y: 0, width: 100, height: 100)]), .offscreen)
    }

    func testTheHitDecisionIsPure() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 20)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 1, hitAncestors: [], targetAncestors: [], hitFrame: nil, targetRect: rect), .target)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 5, hitAncestors: [4, 1], targetAncestors: [], hitFrame: nil, targetRect: rect), .inside)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 9, hitAncestors: [], targetAncestors: [9],
                                            hitFrame: CGRect(x: 0, y: 0, width: 102, height: 21), targetRect: rect), .sameStopWrapper)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 9, hitAncestors: [], targetAncestors: [9],
                                            hitFrame: CGRect(x: 0, y: 0, width: 800, height: 600), targetRect: rect), .other)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 3, hitAncestors: [2], targetAncestors: [2], hitFrame: rect, targetRect: rect), .other)
        XCTAssertEqual(AXHitDecision.describe(role: "AXButton", name: nil), "Button")
        XCTAssertEqual(AXHitDecision.describe(role: nil, name: "  Hi \n there "), "Unknown \"Hi there\"")
    }
}
