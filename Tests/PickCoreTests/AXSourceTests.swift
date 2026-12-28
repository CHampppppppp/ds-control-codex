import DSConfig
import DSRuntime
import PAL
import PALTesting
import WebWire
import XCTest
@testable import PickCore
@testable import DSTesting

/// PICK-PAD 证据 2: the source over a fake AX — the Electron switches once per app, a second read when the first finds
/// nothing, notifications debounced, the AX action first and a synthesized click when it fails, the menu that opened.
final class AXSourceTests: XCTestCase {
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

    func testTheElectronSwitchesAreSetOncePerAppAndOnlyForChromiumApps() {
        source.chromium = { $0 == 42 }
        let first = open()
        XCTAssertEqual(first?.stats.switched, true)
        let second = open()
        XCTAssertEqual(second?.stats.switched, false)
        XCTAssertEqual(ax.setCalls.map(\.1), ["AXManualAccessibility", "AXEnhancedUserInterface"], "once, for the app element")
        XCTAssertTrue(ax.setCalls.allSatisfy { $0.0 == 100 && $0.2 })

        ax.apps[43] = 100
        source.chromium = { _ in false }
        _ = open(pid: 43)
        XCTAssertEqual(ax.setCalls.count, 2, "a native app gets no switch")
    }

    func testNothingOnTheFirstReadReadsOnceMoreAfterAPause() {
        ax.items[1]!.children = []
        var got: PickSnapshot?
        source.open(pid: 42, bundle: nil, screens: [screen]) { got = $0 }
        XCTAssertNil(got)
        ax.items[1]!.children = [2]   // the tree grew meanwhile
        executor.advance(0.29)
        XCTAssertNil(got)
        executor.advance(0.02)
        XCTAssertEqual(got?.elements.count, 1)
        XCTAssertEqual(got?.stats.retried, true)
    }

    func testNoWindowMeansNothingToOpen() {
        ax.items[100]!.links = [:]
        var called = false, got: PickSnapshot?
        source.open(pid: 42, bundle: nil, screens: [screen]) { called = true; got = $0 }
        XCTAssertTrue(called); XCTAssertNil(got)
        var pickable: Bool?
        source.checkPickable(42) { pickable = $0 }
        XCTAssertEqual(pickable, false)
        ax.items[100]!.links["AXMainWindow"] = 1
        source.checkPickable(42) { pickable = $0 }
        XCTAssertEqual(pickable, true)
    }

    /// Supervisor change 6: an app launched without a window becomes pickable when its window opens.
    func testTheFrontAppsWindowNotificationsAskForAnotherCheck() {
        var asked: [ProcessID] = []
        source.onFrontChanged = { asked.append($0) }
        source.watchFront(42)
        XCTAssertEqual(ax.watches.count, 1)
        XCTAssertTrue(ax.watches[0].notifications.contains("AXWindowCreated"))
        XCTAssertTrue(ax.watches[0].notifications.contains("AXFocusedWindowChanged"))
        ax.fire("AXWindowCreated")
        XCTAssertEqual(asked, [42])
        source.watchFront(nil)
        XCTAssertTrue(ax.watches.isEmpty)
    }

    func testNotificationsAreDebouncedIntoOneRead() {
        XCTAssertNotNil(open())
        var refreshed = 0
        source.onRefresh = { _ in refreshed += 1 }
        let calls = ax.infoCalls
        ax.fire("AXCreated"); executor.advance(0.05)
        ax.fire("AXLayoutChanged"); executor.advance(0.05)
        ax.fire("AXUIElementDestroyed")
        executor.advance(0.14)
        XCTAssertEqual(refreshed, 0)
        executor.advance(0.02)
        XCTAssertEqual(refreshed, 1)
        XCTAssertEqual(ax.infoCalls - calls, 3, "one read of the window and its two elements")
        source.close()
        XCTAssertTrue(ax.watches.isEmpty)
    }

    func testTheSameAXObjectKeepsItsIdentityAcrossReads() {
        let first = open()!
        var second: PickSnapshot?
        source.refresh { second = $0 }
        XCTAssertEqual(first.identities, second?.identities)
        XCTAssertNotEqual(first.elements[0].id, second?.elements[0].id, "ids are per read, as on the web side")
    }

    func testCrossPressesThenFallsBackToAClick() {
        let snapshot = open()!
        var outcome: AXSource<AXFake>.Outcome?
        source.activate(snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome, .init(done: .pressed))
        XCTAssertTrue(clicks.isEmpty)

        ax.items[2]!.pressWorks = false
        source.activate(snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.done, .pressed)
        XCTAssertEqual(outcome?.fallback, true)
        XCTAssertEqual(outcome?.fallbacks.map(\.code), [.clickToPress])
        XCTAssertTrue(outcome?.fallbackReason?.contains("press-") == true, String(describing: outcome?.fallbackReason))
        XCTAssertEqual(clicks.count, 1)
        XCTAssertEqual(clicks[0].0, CGPoint(x: 150, y: 132))
        XCTAssertFalse(clicks[0].1)
    }

    func testAFallbackClickThatWouldLandOnSomethingElseIsRefused() {
        let snapshot = open()!
        ax.items[2]!.pressWorks = false
        ax.add(9, "AXSheet", CGRect(x: 100, y: 100, width: 800, height: 400), title: "Save changes?")
        ax.hitAt = { _ in 9 }
        var outcome: AXSource<AXFake>.Outcome?
        source.activate(snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.done, PickOutcome.Done.none)
        XCTAssertEqual(outcome?.noneReason, .obscured)
        XCTAssertEqual(outcome?.obscuredBy, "Sheet \"Save changes?\"")
        XCTAssertTrue(clicks.isEmpty, "no click when something else is on top")

        let error = AgentPickService.axRefusal(outcome!, entry: CLIPickElement(id: "e1", kind: "button", label: "A",
                                                                                         position: "", rect: [], actions: []))
        XCTAssertEqual(error?.code, "OBSCURED")
        XCTAssertTrue(error?.reason.contains("Save changes?") == true, String(describing: error?.reason))

        ax.hitAt = { _ in 2 }
        source.activate(snapshot.identities[0]) { outcome = $0 }
        XCTAssertEqual(outcome?.fallbacks.map(\.code), [.clickToPress])
        XCTAssertEqual(clicks.count, 1, "the element itself answers: the fallback click goes ahead")
        XCTAssertFalse(AgentPickService.axFallbackNote(outcome!.fallbacks[0]).isEmpty)
    }

    func testCrossFocusesAField() {
        let snapshot = open()!
        var outcome: AXSource<AXFake>.Outcome?
        source.activate(snapshot.identities[1]) { outcome = $0 }
        XCTAssertEqual(outcome, .init(done: .focused))
        XCTAssertEqual(ax.setCalls.last?.1, "AXFocused")
        ax.setWorks = { _, _ in false }
        source.activate(snapshot.identities[1]) { outcome = $0 }
        XCTAssertEqual(outcome?.done, .focused)
        XCTAssertEqual(outcome?.fallback, true)
        XCTAssertEqual(outcome?.fallbacks.map(\.code), [.clickToFocus])
        XCTAssertEqual(outcome?.fallbacks.first?.reason, .focusNotSettable)
        XCTAssertEqual(clicks.count, 1)
    }

    func testAGoneElementIsReported() {
        _ = open()
        var outcome: AXSource<AXFake>.Outcome?
        source.activate(999) { outcome = $0 }
        XCTAssertEqual(outcome?.gone, true)
    }

    private func addMenu() {
        ax.add(50, "AXMenu", CGRect(x: 150, y: 140, width: 200, height: 66), children: [51, 52, 53])
        ax.add(51, "AXMenuItem", CGRect(x: 150, y: 144, width: 200, height: 22), title: "Copy", actions: ["AXPress"])
        ax.add(52, "AXMenuItem", CGRect(x: 150, y: 166, width: 200, height: 22), title: "Paste", actions: ["AXPress"])
        ax.add(53, "AXMenuItem", CGRect(x: 150, y: 188, width: 200, height: 8)) { $0.enabled = false }   // a separator
    }

    func testSquareOpensTheMenuAndReadsItsItems() {
        let snapshot = open()!
        var result: (AXSource<AXFake>.Outcome, PickSnapshot?)?
        source.showMenu(snapshot.identities[0]) { result = ($0, $1) }
        XCTAssertNil(result, "the menu is not there yet")
        addMenu(); ax.items[100]!.children = [1, 50]
        executor.advance(0.06)
        XCTAssertEqual(result?.0, .init(done: .menu))
        XCTAssertEqual(result?.1?.menu, true)
        XCTAssertEqual(result?.1?.elements.map(\.label), ["Copy", "Paste"])
        XCTAssertEqual(ax.performed.last?.1, "AXShowMenu")
        var back: PickSnapshot?
        source.leaveMenu { back = $0 }
        XCTAssertEqual(back?.menu, false)
        XCTAssertEqual(back?.elements.count, 2)
    }

    /// Supervisor change 8: Chromium / Electron context menus are native menus found through the system-wide focus.
    func testAMenuUnderTheSystemWideFocusIsFound() {
        let snapshot = open()!
        addMenu()
        ax.items[51]!.links["AXParent"] = 50
        ax.systemFocus = 51
        ax.items[2]!.actions = ["AXPress"]   // no AXShowMenu: a right click instead
        var result: (AXSource<AXFake>.Outcome, PickSnapshot?)?
        source.showMenu(snapshot.identities[0]) { result = ($0, $1) }
        XCTAssertEqual(result?.0.done, .menu)
        XCTAssertEqual(result?.0.fallback, true)
        XCTAssertEqual(result?.0.fallbacks.map(\.code), [.rightClickForMenu])
        XCTAssertEqual(clicks.last?.1, true, "a right click")
        XCTAssertEqual(result?.1?.elements.count, 2)
    }

    func testAMenuUnderAnOpenMenuBarItemIsFound() {
        let snapshot = open()!
        addMenu()
        ax.items[100]!.links["AXMenuBar"] = 60
        ax.add(60, "AXMenuBar", CGRect(x: 0, y: 0, width: 1440, height: 24), children: [61, 62])
        ax.add(61, "AXMenuBarItem", CGRect(x: 0, y: 0, width: 40, height: 24))
        ax.add(62, "AXMenuBarItem", CGRect(x: 40, y: 0, width: 40, height: 24), children: [50]) { $0.number["AXSelected"] = 1 }
        var result: (AXSource<AXFake>.Outcome, PickSnapshot?)?
        source.showMenu(snapshot.identities[0]) { result = ($0, $1) }
        XCTAssertEqual(result?.1?.menu, true)
    }

    func testNoMenuWithinTheWaitLeavesTheWindowAsItWas() {
        let snapshot = open()!
        var result: (AXSource<AXFake>.Outcome, PickSnapshot?)?
        source.showMenu(snapshot.identities[0]) { result = ($0, $1) }
        executor.advance(0.25)
        XCTAssertNil(result)
        executor.advance(0.1)
        XCTAssertNotNil(result)
        XCTAssertNil(result?.1)
        var again: PickSnapshot?
        source.refresh { again = $0 }
        XCTAssertEqual(again?.menu, false)
    }

    func testTheScrollPositionComesFromTheEnclosingScrollBars() {
        ax.items[1]!.children = [5]
        ax.add(5, "AXScrollArea", CGRect(x: 100, y: 100, width: 800, height: 600), children: [2]) { $0.links["AXVerticalScrollBar"] = 6 }
        ax.add(6, "AXScrollBar", CGRect(x: 890, y: 100, width: 10, height: 600)) { $0.number["AXValue"] = 0.25 }
        let snapshot = open()!
        var position: PickScroll??
        source.scrollPosition(snapshot.identities[0]) { position = .some($0) }
        XCTAssertEqual(position, .some(PickScroll(vertical: 0.25, horizontal: nil)))
    }

    func testFocusedWindowChangeSwitchesToTheNewWindow() {
        _ = open()
        ax.add(20, "AXWindow", CGRect(x: 520, y: 289, width: 920, height: 464), children: [21])
        ax.add(21, "AXButton", CGRect(x: 1360, y: 300, width: 60, height: 24), title: "Search", actions: ["AXPress"])
        ax.items[100]!.links["AXFocusedWindow"] = 20

        var refreshed: PickSnapshot?
        source.onRefresh = { refreshed = $0 }
        ax.fire("AXFocusedWindowChanged")
        executor.advance(0.2)
        XCTAssertEqual(refreshed?.window, CGRect(x: 520, y: 289, width: 920, height: 464))
        XCTAssertEqual(refreshed?.elements.map(\.label), ["Search"])
    }

    func testEnterTextVerifiesReadbackAndFallsBackExplicitlyWhenAXValueIsIgnored() {
        ax.items[3]!.value = "initial"
        ax.items[3]!.valueSettable = true
        let snapshot = open()!
        let fieldIdentity = snapshot.identities[1]

        // 1. Direct AXValue write accepted and verified as `exact`
        var exactOut: AXSource<AXFake>.Outcome?
        source.enterText(.forAdapterTests(), "hello", mode: .fill, identity: fieldIdentity) { exactOut = $0 }
        XCTAssertEqual(exactOut?.done, .focused)
        XCTAssertEqual(exactOut?.fallback, false)
        XCTAssertEqual(exactOut?.fillStatus, "exact")
        XCTAssertEqual(exactOut?.valuePreview, "hello")

        // 2. Direct AXValue write formats input -> `transformed`
        ax.setStringBehavior = { _, _, val, item in
            item.value = val.uppercased()
            return true
        }
        var transformedOut: AXSource<AXFake>.Outcome?
        source.enterText(.forAdapterTests(), "abc", mode: .fill, identity: fieldIdentity) { transformedOut = $0 }
        XCTAssertEqual(transformedOut?.fillStatus, "transformed")
        XCTAssertEqual(transformedOut?.valuePreview, "ABC")

        // 3. Direct AXValue write returns true yet leaves `value` unchanged -> explicit non-silent fallback to keyboard typing!
        var typedCalls: [(String, PickTextMode)] = []
        source.enterText = { [weak self] text, mode, _ in
            typedCalls.append((text, mode))
            self?.ax.items[3]?.value = text
        }
        ax.items[3]!.value = "before"
        ax.setStringBehavior = { _, _, _, _ in true } // pretends success without changing item.value
        var fallbackOut: AXSource<AXFake>.Outcome?
        source.enterText(.forAdapterTests(), "after", mode: .fill, identity: fieldIdentity) { fallbackOut = $0 }
        XCTAssertEqual(typedCalls.count, 1)
        XCTAssertEqual(fallbackOut?.fallback, true)
        XCTAssertEqual(fallbackOut?.fallbacks, [PickFallback(code: .typedInsteadOfValue, reason: .valueWriteIgnored)])
        XCTAssertEqual(fallbackOut?.fillStatus, "exact")
        XCTAssertEqual(fallbackOut?.valuePreview, "after")

        // 4. Read-only / unresponsive field stays unchanged after keyboard typing -> `fillStatus == "unchanged"`
        source.enterText = { _, _, _ in } // keystrokes ignored by app
        ax.items[3]!.valueSettable = false
        ax.items[3]!.value = "frozen"
        var unchangedOut: AXSource<AXFake>.Outcome?
        source.enterText(.forAdapterTests(), "attempt", mode: .fill, identity: fieldIdentity) { unchangedOut = $0 }
        XCTAssertEqual(unchangedOut?.fillStatus, "unchanged")
        XCTAssertEqual(unchangedOut?.valuePreview, "frozen")
        XCTAssertEqual(unchangedOut?.fallbacks, [PickFallback(code: .typedInsteadOfValue, reason: .valueNotSettable)],
                       "a fill that cannot write AXValue says it typed instead")
    }
}
