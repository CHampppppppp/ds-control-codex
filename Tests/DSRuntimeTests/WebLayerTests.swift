import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// TSK-VIMIUM R3/R4/R7: a double L1 tap opens the web selection layer, only with Chrome in front; inside it the controller picks.
final class WebLayerTests: XCTestCase {
    private var layer = WebLayer()
    private var refusal: WebLayer.Refusal? = nil

    @discardableResult
    private func feed(_ buttons: Set<DesktopInput.Button> = [], l2: Float = 0, r2: Float = 0, left: (Float, Float) = (0, 0),
                      right: (Float, Float) = (0, 0), r3: Bool = false, at t: Double) -> WebLayer.Result {
        let input = DesktopInput.Snapshot(buttons: buttons, l2: l2, r2: r2, leftX: left.0, leftY: left.1, rightX: right.0, rightY: right.1,
                                          actualR3: r3)
        return layer.receive(input, at: t, availability: { self.refusal })
    }

    // MARK: opening

    /// Tap, let go, tap again: the second press opens.
    @discardableResult
    private func doubleTap(at t: Double = 0) -> [WebLayer.Result] {
        [feed([.l1], at: t), feed([], at: t + 0.08), feed([.l1], at: t + 0.16)]
    }

    func testADoubleTapOpensAndNeitherTapIsSeen() {
        let r = doubleTap()
        XCTAssertEqual(r.last?.commands, [.open]); XCTAssertTrue(layer.isOpen)
        XCTAssertTrue(r.allSatisfy { $0.input.buttons.isEmpty })
    }

    func testASingleTapIsReplayedLateAsAPressThenARelease() {
        XCTAssertTrue(feed([.l1], at: 0).input.buttons.isEmpty)
        XCTAssertTrue(feed([], at: 0.1).input.buttons.isEmpty)
        XCTAssertTrue(feed([], at: 0.3).input.buttons.isEmpty, "still inside the double-tap window")
        XCTAssertEqual(feed([], at: 0.36).input.buttons, [.l1], "window over: the tap, shown down")
        XCTAssertFalse(layer.atRest)
        XCTAssertEqual(feed([], at: 0.37).input.buttons, [])
        XCTAssertTrue(layer.atRest)
    }

    func testAnotherPressAfterTheTapReplaysTheTapFirst() {
        feed([.l1], at: 0); feed([], at: 0.1)
        XCTAssertEqual(feed([.cross], at: 0.15).input.buttons, [.l1])
        XCTAssertEqual(feed([.cross], at: 0.16).input.buttons, [])
        XCTAssertEqual(feed([.cross], at: 0.17).input.buttons, [.cross], "then the other press, as a fresh one")
    }

    func testAHoldOrL1WithAnotherButtonGoesThrough() {
        feed([.l1], at: 0)
        XCTAssertTrue(feed([.l1], at: 0.2).input.buttons.isEmpty)
        XCTAssertEqual(feed([.l1], at: 0.26).input.buttons, [.l1], "past the tap time: a hold, behind sees it")
        XCTAssertTrue(layer.atRest)
        layer = WebLayer()
        feed([.l1], at: 1)
        XCTAssertEqual(feed([.l1, .down], at: 1.05).input.buttons, [.l1, .down], "the L1 layer still works")
        layer = WebLayer()
        feed([.l1], at: 2)
        XCTAssertEqual(feed([.l1, .r1], at: 2.03).input.buttons, [.l1, .r1], "REMIND's L1+R1 still reaches its chord")
    }

    func testTheSecondTapTooLateIsTwoTaps() {
        feed([.l1], at: 0); feed([], at: 0.1)
        XCTAssertEqual(feed([.l1], at: 0.4).input.buttons, [.l1])
        XCTAssertFalse(layer.isOpen)
    }

    func testOutsideABrowserNothingIsHeldBackOrOpened() {
        refusal = .notPickable
        XCTAssertEqual(feed([.l1], at: 0).input.buttons, [.l1])
        XCTAssertEqual(feed([], at: 0.05).input.buttons, [])
        let r = feed([.l1], at: 0.1)
        XCTAssertEqual(r.commands, []); XCTAssertNil(r.refused); XCTAssertEqual(r.input.buttons, [.l1])
        XCTAssertTrue(layer.atRest)
    }

    func testInABrowserWithoutTheExtensionTheDoubleTapIsRefusedAndSwallowed() {
        refusal = .notConnected
        let r = doubleTap().last!
        XCTAssertEqual(r.refused, .notConnected); XCTAssertEqual(r.commands, []); XCTAssertFalse(layer.isOpen)
        XCTAssertTrue(r.input.buttons.isEmpty, "the refused tap does not reach the desktop either")
        XCTAssertTrue(feed([.l1], at: 0.5).input.buttons.isEmpty, "hidden until let go")
        feed([], at: 0.6)
        XCTAssertEqual(feed([.cross], at: 0.7).input.buttons, [.cross])
    }

    func testTheTapNeedsQuietTriggersAndNoR3() {
        XCTAssertEqual(feed([.l1], l2: 0.5, at: 0).input.buttons, [.l1])
        layer = WebLayer()
        XCTAssertEqual(feed([.l1], r3: true, at: 1).input.buttons, [.l1])
    }

    // MARK: inside

    private func open(at t: Double = -1) { doubleTap(at: t); feed([], at: t + 0.2) }

    func testWhileOpenNothingReachesBehind() {
        open()
        let r = feed([.up, .cross, .l1], l2: 1, r2: 1, left: (1, 0), right: (0, 1), at: 0.1)
        XCTAssertTrue(r.input.buttons.isEmpty); XCTAssertEqual(r.input.l2, 0); XCTAssertEqual(r.input.r2, 0)
        XCTAssertEqual(r.input.leftX, 0); XCTAssertEqual(r.input.rightY, 0)
    }

    func testLettingGoOfTheOpeningTapSwitchesNoTab() {
        doubleTap()
        XCTAssertEqual(feed([.l1], at: 0.3).commands, [])
        XCTAssertEqual(feed([], at: 0.4).commands, [])
        XCTAssertTrue(layer.isOpen)
    }

    func testDpadMovesOnceThenRepeats() {
        open()
        XCTAssertEqual(feed([.right], at: 0.1).commands, [.move(.right)])
        XCTAssertEqual(feed([.right], at: 0.3).commands, [])
        XCTAssertEqual(feed([.right], at: 0.46).commands, [.move(.right)])
        XCTAssertEqual(feed([.right], at: 0.5).commands, [])
        XCTAssertEqual(feed([.right], at: 0.58).commands, [.move(.right)])
        XCTAssertEqual(feed([], at: 0.6).commands, [])
        XCTAssertEqual(feed([.down], at: 0.7).commands, [.move(.down)])
    }

    func testLeftStickMovesPastThePushAndCountsAgainAfterRecentring() {
        open()
        XCTAssertEqual(feed(left: (0, 0.5), at: 0.1).commands, [])
        XCTAssertEqual(feed(left: (0, 0.8), at: 0.12).commands, [.move(.up)])
        XCTAssertEqual(feed(left: (0, 0.8), at: 0.2).commands, [])
        XCTAssertEqual(feed(left: (0, 0.1), at: 0.25).commands, [])
        XCTAssertEqual(feed(left: (-0.9, 0.1), at: 0.3).commands, [.move(.left)])
        XCTAssertEqual(feed(left: (0.7, 0.65), at: 0.4).commands, [], "near a diagonal: neither wins")
    }

    func testAStickAlreadyPushedWhenOpeningMustRecentreFirst() {
        feed([.l1], at: 0); feed([], at: 0.08)
        feed([.l1], left: (0.9, 0), at: 0.16)
        XCTAssertEqual(feed(left: (0.9, 0), at: 0.2).commands, [])
        feed(at: 0.3)
        XCTAssertEqual(feed(left: (0.9, 0), at: 0.4).commands, [.move(.right)])
    }

    func testRightStickScrollsWithTheSquareOfThePush() {
        open()
        var dy = 0.0
        var t = 0.1
        feed(right: (0, -1), at: t)
        for _ in 0..<60 { t += 1.0 / 60; for c in feed(right: (0, -1), at: t).commands { if case .scroll(_, let y) = c { dy += y } } }
        XCTAssertEqual(dy, WebLayer.scrollSpeed, accuracy: 60, "a full push down scrolls about 2400 px a second")
        XCTAssertEqual(WebLayer.speed(0.1), 0)
        XCTAssertEqual(WebLayer.speed(-1), -WebLayer.scrollSpeed)
        XCTAssertLessThan(WebLayer.speed(0.575), WebLayer.scrollSpeed / 3)
    }

    func testButtons() {
        open(); XCTAssertEqual(feed([.square], at: 0.1).commands, [.activate(newTab: true)]); XCTAssertTrue(layer.isOpen)
        XCTAssertEqual(feed([.cross], at: 0.2).commands, [.activate(newTab: false), .close]); XCTAssertFalse(layer.isOpen)
        layer = WebLayer(); open()
        XCTAssertEqual(feed([.circle], at: 0.1).commands, [.close])
        layer = WebLayer(); open()
        XCTAssertEqual(feed([.triangle], at: 0.1).commands, [.back, .close])
    }

    func testShouldersInsideSwitchTabsOnReleaseAndBothTogetherClose() {
        open()
        XCTAssertEqual(feed([.l1], at: 0.3).commands, [])
        XCTAssertEqual(feed([], at: 0.4).commands, [.tab(-1)])
        XCTAssertEqual(feed([.r1], at: 0.5).commands, [])
        XCTAssertEqual(feed([], at: 0.6).commands, [.tab(1)])
        XCTAssertEqual(feed([.r1], at: 0.7).commands, [])
        XCTAssertEqual(feed([.l1, .r1], at: 0.75).commands, [.close]); XCTAssertFalse(layer.isOpen)
        XCTAssertTrue(feed([.l1, .r1], at: 0.8).input.buttons.isEmpty, "the closing chord stays hidden")
        XCTAssertTrue(feed([], at: 0.9).input.buttons.isEmpty)
        XCTAssertTrue(layer.atRest)
    }

    func testWhatIsHeldWhenClosingStaysHiddenUntilLetGo() {
        open()
        let r = feed([.cross], r2: 0.8, left: (0.9, 0), at: 0.1)
        XCTAssertEqual(r.commands, [.activate(newTab: false), .close])
        let after = feed([.cross], r2: 0.8, left: (0.9, 0), at: 0.2)
        XCTAssertTrue(after.input.buttons.isEmpty); XCTAssertEqual(after.input.r2, 0); XCTAssertEqual(after.input.leftX, 0)
        feed([], at: 0.3)
        let again = feed([.cross], r2: 0.8, left: (0.9, 0), at: 0.4)
        XCTAssertEqual(again.input.buttons, [.cross]); XCTAssertEqual(again.input.r2, 0.8); XCTAssertEqual(again.input.leftX, 0.9)
    }

    func testR3AndPSLeaveTheLayerAndKeepTheirPress() {
        open()
        let r = feed(r3: true, at: 0.1)
        XCTAssertEqual(r.commands, [.close]); XCTAssertEqual(r.input.actualR3, true)
        layer = WebLayer(); open()
        let ps = feed([.home], at: 0.1)
        XCTAssertEqual(ps.commands, [.close]); XCTAssertEqual(ps.input.buttons, [.home], "the PS long-press still summons the app")
    }

    func testCancelClosesOrForgetsTheWait() {
        open()
        XCTAssertEqual(layer.cancel(.init()), [.close]); XCTAssertFalse(layer.isOpen)
        layer = WebLayer()
        feed([.l1], at: 0)
        XCTAssertEqual(layer.cancel(.init(buttons: [.l1])), []); XCTAssertTrue(layer.atRest)
    }

    func testDirectionPicksTheDominantAxis() {
        XCTAssertEqual(WebLayer.direction(x: 1, y: 0.2), .right)
        XCTAssertEqual(WebLayer.direction(x: -0.2, y: -1), .down)
        XCTAssertNil(WebLayer.direction(x: 0.7, y: 0.7))
        XCTAssertNil(WebLayer.direction(x: 0, y: 0))
    }
}

/// The layer inside `InputCoordinator`: commands go out, the desktop behind sees nothing of it.
final class WebLayerCoordinatorTests: XCTestCase {
    func testTheChordReachesTheHookAndNoKeyIsTyped() {
        let f = OptionsCoordinatorFixture()
        var got: [([WebLayer.Command], WebLayer.Refusal?)] = []
        f.coordinator.webRefusal = { nil }
        f.coordinator.onWeb = { got.append(($0, $1)) }
        f.receive(.init(buttons: [.l1]), at: 1); f.receive(.init(), at: 1.08)
        f.receive(.init(buttons: [.l1]), at: 1.16)
        XCTAssertEqual(got.map(\.0), [[.open]]); XCTAssertTrue(f.coordinator.webOpen)
        XCTAssertFalse(f.coordinator.atRest); XCTAssertTrue(f.coordinator.agentBusy)
        f.receive(.init(), at: 1.1)
        f.receive(.init(buttons: [.down]), at: 1.2)
        f.receive(.init(buttons: [.cross]), at: 1.3)
        f.receive(.init(), at: 1.4)
        XCTAssertEqual(got.map(\.0), [[.open], [.move(.down)], [.activate(newTab: false), .close]])
        XCTAssertTrue(f.events.isEmpty, "no key or shortcut leaked to the app in front: \(f.codes)")
        XCTAssertTrue(f.coordinator.atRest)
    }

    func testWithoutTheHooksNothingChanges() {
        let a = OptionsCoordinatorFixture(), b = OptionsCoordinatorFixture()
        b.coordinator.webRefusal = { .notPickable }
        for f in [a, b] {
            f.receive(.init(buttons: [.l1]), at: 1); f.receive(.init(), at: 1.08); f.receive(.init(buttons: [.l1]), at: 1.16)
            f.receive(.init(), at: 1.5); f.receive(.init(buttons: [.l1, .down]), at: 2); f.receive(.init(), at: 2.1)
        }
        XCTAssertEqual(a.codes, b.codes)
        XCTAssertFalse(b.coordinator.webOpen)
    }

    func testInChromeASingleL1TapStillDoesWhatItDidJustLater() {
        let plain = OptionsCoordinatorFixture(), chrome = OptionsCoordinatorFixture()
        chrome.coordinator.webRefusal = { nil }
        for f in [plain, chrome] {
            f.receive(.init(buttons: [.l1]), at: 1); f.receive(.init(), at: 1.1)
            for t in stride(from: 1.15, through: 1.6, by: 0.01) { f.receive(.init(), at: t) }
        }
        XCTAssertEqual(plain.codes, chrome.codes)
        XCTAssertFalse(chrome.coordinator.webOpen); XCTAssertTrue(chrome.coordinator.atRest)
    }

    func testEndingTheSessionClosesTheLayerAndTellsThePage() {
        let f = OptionsCoordinatorFixture()
        var got: [[WebLayer.Command]] = []
        f.coordinator.webRefusal = { nil }
        f.coordinator.onWeb = { commands, _ in got.append(commands) }
        f.receive(.init(buttons: [.l1]), at: 0.9); f.receive(.init(), at: 0.95); f.receive(.init(buttons: [.l1]), at: 1)
        f.coordinator.end(at: 2)
        XCTAssertEqual(got, [[.open], [.close]]); XCTAssertFalse(f.coordinator.webOpen)
    }

    func testDropWebClosesWithoutTellingThePage() {
        let f = OptionsCoordinatorFixture()
        var got: [[WebLayer.Command]] = []
        f.coordinator.webRefusal = { nil }
        f.coordinator.onWeb = { commands, _ in got.append(commands) }
        f.receive(.init(buttons: [.l1]), at: 0.9); f.receive(.init(), at: 0.95); f.receive(.init(buttons: [.l1]), at: 1)
        f.coordinator.dropWeb()
        XCTAssertEqual(got, [[.open]]); XCTAssertFalse(f.coordinator.webOpen)
    }

    func testTheBrowserLeavingTheFrontClosesTheLayer() {
        let f = OptionsCoordinatorFixture()
        var refusal: WebLayer.Refusal? = nil, got: [[WebLayer.Command]] = []
        f.coordinator.webRefusal = { refusal }
        f.coordinator.onWeb = { commands, _ in got.append(commands) }
        f.receive(.init(buttons: [.l1]), at: 0.9); f.receive(.init(), at: 0.95); f.receive(.init(buttons: [.l1]), at: 1)
        refusal = .notPickable
        f.coordinator.environmentChanged(at: 1.5)
        XCTAssertEqual(got, [[.open], [.close]])
    }
}

/// PICK-PAD: the same layer outside the browser. The page's mapping (`web`) is what every test above checks.
final class WebLayerSurfaceTests: XCTestCase {
    private var layer = WebLayer()

    @discardableResult
    private func feed(_ buttons: Set<DesktopInput.Button> = [], at t: Double) -> WebLayer.Result {
        layer.receive(DesktopInput.Snapshot(buttons: buttons), at: t, availability: { nil })
    }
    private func open(_ surface: WebLayer.Surface) {
        feed([.l1], at: 0); feed([], at: 0.08); feed([.l1], at: 0.16); feed([], at: 0.2)
        XCTAssertTrue(layer.isOpen)
        layer.surface = surface
    }

    func testInAnAppSquareOpensTheMenuAndTriangleSendsEsc() {
        open(.app)
        XCTAssertEqual(feed([.square], at: 1).commands, [.menu])
        feed([], at: 1.1)
        XCTAssertEqual(feed([.triangle], at: 1.2).commands, [.escape, .close])
        XCTAssertFalse(layer.isOpen)
    }

    func testInAnAppCrossActivatesAndCircleCloses() {
        open(.app)
        XCTAssertEqual(feed([.cross], at: 1).commands, [.activate(newTab: false), .close])
        open(.app)
        XCTAssertEqual(feed([.circle], at: 3).commands, [.close])
    }

    func testInAnAppTheShouldersSwitchNoTabsButBothStillClose() {
        open(.app)
        feed([.l1], at: 1)
        XCTAssertEqual(feed([], at: 1.1).commands, [], "no tabs outside the browser")
        feed([.r1], at: 1.2)
        XCTAssertEqual(feed([], at: 1.3).commands, [])
        XCTAssertTrue(layer.isOpen)
        XCTAssertEqual(feed([.l1, .r1], at: 1.4).commands, [.close])
    }

    func testInAMenuCircleAndTriangleCloseOnlyTheMenu() {
        open(.menu)
        XCTAssertEqual(feed([.circle], at: 1).commands, [.escape])
        feed([], at: 1.1)
        XCTAssertEqual(feed([.triangle], at: 1.2).commands, [.escape])
        XCTAssertTrue(layer.isOpen, "the layer stays: back on the window's elements")
        feed([], at: 1.3)
        XCTAssertEqual(feed([.cross], at: 1.4).commands, [.activate(newTab: false), .close])
    }

    func testSwapConfirmAppliesInAMenuToo() {
        layer.swapConfirm = true
        open(.menu)
        XCTAssertEqual(feed([.cross], at: 1).commands, [.escape])
        feed([], at: 1.1)
        XCTAssertEqual(feed([.circle], at: 1.2).commands, [.activate(newTab: false), .close])
    }

    func testTheWebSurfaceIsAsBefore() {
        open(.web)
        XCTAssertEqual(feed([.square], at: 1).commands, [.activate(newTab: true)])
        feed([], at: 1.1)
        feed([.l1], at: 1.2)
        XCTAssertEqual(feed([], at: 1.3).commands, [.tab(-1)])
        XCTAssertEqual(feed([.triangle], at: 1.4).commands, [.back, .close])
    }
}
