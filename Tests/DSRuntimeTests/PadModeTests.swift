import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// TSK-PAD-NATIVE (PADUI-DESIGN spec §4, §7.3): the controller as the interface's navigation keys — the swap,
/// the L1 / R1 hold test, repeats, thresholds, and letting go of whatever is held when the mode switches.
final class PadModeTests: XCTestCase {
    private var pad = PadTranslator()

    @discardableResult
    private func feed(_ buttons: Set<DesktopInput.Button> = [], l2: Float = 0, r2: Float = 0, left: (Float, Float) = (0, 0),
                      right: (Float, Float) = (0, 0), r3: Bool = false, at t: Double, handedOver: Bool = false) -> [PadTranslator.Event] {
        pad.receive(.init(buttons: buttons, l2: l2, r2: r2, leftX: left.0, leftY: left.1, rightX: right.0, rightY: right.1, actualR3: r3),
                    at: t, handedOver: handedOver).events
    }
    private func keys(_ events: [PadTranslator.Event]) -> [PadKey] { events.map(\.key) }
    private func e(_ key: PadKey, _ repeats: Bool = false) -> PadTranslator.Event { .init(key: key, repeats: repeats) }

    // MARK: swap (§4.5)

    func testCrossConfirmsAndCircleGoesBackUnlessSwapped() {
        XCTAssertEqual(feed([.cross], at: 0), [e(.confirm)])
        feed([], at: 0.1)
        XCTAssertEqual(feed([.circle], at: 0.2), [e(.back)])
        pad = PadTranslator(); pad.swapConfirm = true
        XCTAssertEqual(feed([.cross], at: 0), [e(.back)])
        feed([], at: 0.1)
        XCTAssertEqual(feed([.circle], at: 0.2), [e(.confirm)])
    }

    func testTheOtherKeysMapOnTheirPress() {
        XCTAssertEqual(keys(feed([.triangle], at: 0)), [.primary])
        XCTAssertEqual(feed([.triangle], at: 0.5), [], "a hold does not repeat")
        feed([], at: 0.6)
        XCTAssertEqual(keys(feed([.options], at: 0.7)), [.options])
        feed([], at: 0.8)
        XCTAssertEqual(keys(feed([.home], at: 0.9)), [.home], "PS's short press, as TriggerStage hands it back")
        feed([], at: 1)
        XCTAssertEqual(feed([.square], at: 1.1) + feed([.create], at: 1.2) + feed([.l3], at: 1.3), [], "□, Create and L3 do nothing")
    }

    // MARK: L1 / R1 (§4.2): on release, only when short

    func testShouldersChangeTabsOnReleaseOnly() {
        XCTAssertEqual(feed([.l1], at: 0), [])
        XCTAssertEqual(feed([.l1], at: 0.2), [])
        XCTAssertEqual(feed([], at: 0.24), [e(.prevTab)])
        XCTAssertEqual(feed([.r1], at: 1), [])
        XCTAssertEqual(feed([], at: 1.1), [e(.nextTab)])
    }

    func testALongShoulderBelongsToTheGlobalGestures() {
        feed([.r1], at: 0)
        XCTAssertEqual(feed([.r1, .right], at: 0.3) + feed([.r1], at: 0.4), [], "the app switcher has the d-pad")
        XCTAssertEqual(feed([], at: 0.5), [], "no tab after a long press")
        feed([.l1], at: 1)
        XCTAssertEqual(feed([], at: 1.25), [], "exactly 0.25 s is already a hold")
    }

    func testAShoulderWithAnotherKeyIsItsChordAndNotATab() {
        feed([.l1], at: 0)
        XCTAssertEqual(feed([.l1, .cross], at: 0.1), [], "L1+✕ is the L1 layer's, not confirm")
        XCTAssertEqual(feed([.cross], at: 0.15), [], "letting go of L1 changes no tab")
        XCTAssertEqual(feed([.cross], at: 0.2), [], "✕ still held stays silent")
        feed([], at: 0.3)
        XCTAssertEqual(feed([.cross], at: 0.4), [e(.confirm)])
    }

    // MARK: repeats (§4.4)

    func testDpadRepeatsAfterADelay() {
        XCTAssertEqual(feed([.down], at: 0), [e(.down)])
        XCTAssertEqual(feed([.down], at: 0.3), [])
        XCTAssertEqual(feed([.down], at: 0.35), [e(.down, true)])
        XCTAssertEqual(feed([.down], at: 0.4), [])
        XCTAssertEqual(feed([.down], at: 0.46), [e(.down, true)])
        feed([], at: 0.5)
        XCTAssertEqual(feed([.left], at: 0.6), [e(.left)])
    }

    func testLeftStickStepsWithHysteresis() {
        XCTAssertEqual(feed(left: (0.5, 0), at: 0), [], "under 0.6 is not a push")
        XCTAssertEqual(feed(left: (0.7, 0), at: 0.1), [e(.right)])
        XCTAssertEqual(feed(left: (0.5, 0), at: 0.2), [], "still out past 0.35: the same push")
        XCTAssertEqual(feed(left: (0.7, 0), at: 0.3), [])
        XCTAssertEqual(feed(left: (0.7, 0), at: 0.45), [e(.right, true)])
        XCTAssertEqual(feed(left: (0.7, 0), at: 0.55), [])
        XCTAssertEqual(feed(left: (0.7, 0), at: 0.61), [e(.right, true)])
        feed(left: (0.2, 0), at: 0.7)
        XCTAssertEqual(feed(left: (0, 0.8), at: 0.8), [e(.up)], "stick up is up")
        feed(at: 0.9)
        XCTAssertEqual(feed(left: (0.6, 0.6), at: 1), [], "a diagonal is neither")
    }

    func testTheDpadAndTheStickDoNotCountTwice() {
        XCTAssertEqual(feed([.right], left: (0.9, 0), at: 0), [e(.right)])
    }

    // MARK: L2 / R2 sections (spec v2) and the right stick

    func testAQuickTriggerPullSwitchesSectionOnLetGo() {
        pad.begin(.init(), at: 0)
        XCTAssertEqual(feed(r2: 0.8, at: 0), [], "nothing on the pull")
        XCTAssertEqual(feed(r2: 1, at: 0.1), [])
        XCTAssertEqual(feed(r2: 0.1, at: 0.2), [e(.nextSection)], "sent on the let-go")
        feed(l2: 0.9, at: 0.3)
        XCTAssertEqual(feed(l2: 0, at: 0.4), [e(.prevSection)])
        XCTAssertEqual(feed(r2: 0.4, at: 0.5) + feed(at: 0.6), [], "a light touch is no pull")
    }

    /// M2: on a head R2 opens (the memo form's 去向), R2 pulls like a drawer: only a full pull opens it, at once, however
    /// slowly it was pulled; let go halfway and nothing opens. L2 keeps its quick pull.
    func testTheDrawerOnR2OpensOnAFullPullOnly() {
        pad.begin(.init(), at: 0)
        pad.r2Drawer = true
        XCTAssertEqual(feed(r2: 0.6, at: 0), [])
        XCTAssertEqual(feed(r2: 0.8, at: 0.5), [], "held long into the resistance: not yet, and not spent")
        XCTAssertEqual(feed(r2: 0.95, at: 0.9), [e(.nextSection)], "the bottom opens it, before the let-go")
        XCTAssertEqual(feed(r2: 1, at: 1) + feed(at: 1.1), [], "once per pull")
        XCTAssertEqual(feed(r2: 0.7, at: 1.2) + feed(at: 1.25), [], "a quick pull that stops short opens nothing")
        feed(l2: 0.9, at: 1.4)
        XCTAssertEqual(feed(l2: 0, at: 1.5), [e(.prevSection)], "L2 is untouched")
        pad.r2Drawer = false
        feed(r2: 0.8, at: 1.6)
        XCTAssertEqual(feed(r2: 0, at: 1.7), [e(.nextSection)], "without the drawer, the quick pull is back")
    }

    func testThePageAsksForTheDrawerOnly() {
        var asked: [Bool] = []
        let requests = PadRequests(cue: { _, _ in }, dictation: { false }, trigger: { asked.append($0) })
        XCTAssertNil(requests.handle("padTrigger", ["r2": "drawer"]))
        XCTAssertNil(requests.handle("padTrigger", ["r2": "none"]))
        XCTAssertNotNil(requests.handle("padTrigger", ["r2": "bow"]))
        XCTAssertNotNil(requests.handle("padTrigger", ["r2": true]))
        XCTAssertEqual(asked, [true, false])
        XCTAssertEqual(PadRequests.types["padTrigger"], ["r2"])
    }

    func testALongOrCombinedTriggerPullBelongsToTheGlobalGestures() {
        pad.begin(.init(), at: 0)
        feed(r2: 1, at: 0)
        XCTAssertEqual(feed(r2: 1, at: 0.3) + feed(at: 0.4), [], "held: a long press goes to the global gestures")
        feed(r2: 1, r3: true, at: 0.5)
        XCTAssertEqual(feed(at: 0.6), [], "R3+R2 is the desktop switch")
        feed(l2: 1, at: 0.7); feed(l2: 1, r2: 1, at: 0.75)
        XCTAssertEqual(feed(at: 0.8), [], "L2+R2 is the skill wheel")
        feed([.l3], l2: 1, at: 0.9)
        XCTAssertEqual(feed(at: 1.0), [], "L3+L2 is the stick lock")
        XCTAssertEqual(feed(r2: 1, at: 1.1), [])
        XCTAssertEqual(feed([.cross], r2: 1, at: 1.15), [e(.confirm)], "other keys still work meanwhile")
        XCTAssertEqual(feed(at: 1.2), [], "but the pull is spent")
    }

    /// B7 (issue #23): the Lab's zero gravity holds L2 + R2; letting them go one after the other must not turn a page.
    func testTriggersLetGoOneAfterTheOtherAfterAChordTurnNoPage() {
        pad.begin(.init(), at: 0)
        // L2 first, then R2: a chord. L2 let go first, R2 a moment later.
        feed(l2: 1, at: 0); feed(l2: 1, r2: 1, at: 0.05); feed(l2: 1, r2: 1, at: 1)
        XCTAssertEqual(feed(r2: 1, at: 1.02), [], "L2 let go: R2 still held is not a new pull")
        XCTAssertEqual(feed(at: 1.1), [], "nor is its let-go")
        // R2 first let go, and it dips back over the pull while L2 is still held, then both go.
        feed(l2: 1, at: 2); feed(l2: 1, r2: 1, at: 2.05); feed(l2: 1, r2: 1, at: 3)
        feed(l2: 1, at: 3.02); feed(l2: 1, r2: 0.6, at: 3.04)
        XCTAssertEqual(feed(r2: 0.6, at: 3.06) + feed(at: 3.1), [], "a bounce of the late trigger is no press either")
        // Let go together but a few frames apart, within the grace: nothing.
        feed(l2: 1, r2: 1, at: 4); feed(l2: 0.1, r2: 1, at: 4.5)
        XCTAssertEqual(feed(l2: 0.1, r2: 0.6, at: 4.55) + feed(at: 4.6), [])
        // After the grace and back at rest, a quick pull is a page again.
        feed(r2: 1, at: 5); XCTAssertEqual(feed(at: 5.1), [e(.nextSection)])
        feed(l2: 1, at: 5.2); XCTAssertEqual(feed(at: 5.3), [e(.prevSection)])
    }

    /// The maintainer, 2026-11-23: DS Control is a profile like any other app — the translator does only what it maps.
    func testTheTranslatorFollowsTheProfileMap() throws {
        let config = try Configuration.validated(Data(#"{"schemaVersion":1,"apps":{"com.lunar13737.ds-control":{"base":{"l2":"none","triangle":"pad_home"}}}}"#.utf8))
        pad.map = .init(config.effective(for: Configuration.selfApp))
        pad.begin(.init(), at: 0)
        feed(l2: 1, at: 0)
        XCTAssertEqual(feed(at: 0.1), [], "L2 no longer changes section")
        feed(r2: 1, at: 0.2)
        XCTAssertEqual(feed(at: 0.3), [e(.nextSection)], "R2 still does")
        XCTAssertEqual(keys(feed([.triangle], at: 0.4)), [.home])
        feed(at: 0.5)
        pad.map = .init(Configuration.builtIn)
        XCTAssertEqual(feed([.cross], at: 0.6) + feed(at: 0.7) + feed(r2: 1, at: 0.8) + feed(at: 0.9), [], "Global maps no interface keys")
    }

    func testATriggerAlreadyPulledWhenTheModeBeginsCountsOnlyAfterRest() {
        pad.begin(.init(r2: 1), at: 0)
        XCTAssertEqual(feed(r2: 1, at: 0.05) + feed(at: 0.1), [])
        feed(r2: 1, at: 0.2)
        XCTAssertEqual(feed(at: 0.3), [e(.nextSection)])
    }

    func testRightStickScrollsInPixelsAtMostSixtyTimesASecond() {
        pad.begin(.init(), at: 0)
        var total = 0.0, sends = 0
        for i in 1...60 {
            let out = pad.receive(.init(rightY: 1), at: Double(i) / 60, handedOver: false)
            if let scroll = out.scroll { total += scroll.dy; sends += 1; XCTAssertEqual(scroll.dx, 0) }
        }
        XCTAssertLessThanOrEqual(sends, 60)
        XCTAssertEqual(total, -2400, accuracy: 2, "full push: 2400 px a second, stick up scrolls up")
        XCTAssertNil(pad.receive(.init(rightY: 0.1), at: 1.1, handedOver: false).scroll, "inside the dead zone nothing is sent")
    }

    func testClaimedSticksNeitherStepNorScrollButTheDpadStillSteps() {
        pad.sticksClaimed = true
        XCTAssertEqual(feed(left: (0.9, 0), right: (0, 1), at: 0), [])
        XCTAssertNil(pad.receive(.init(rightY: 1), at: 0.5, handedOver: false).scroll)
        XCTAssertEqual(feed([.down], at: 0.6), [e(.down)])
    }

    // MARK: switching (§4.1)

    func testWhatIsHeldWhenTheModeBeginsIsAlreadyLetGo() {
        pad.begin(.init(buttons: [.cross, .down], leftX: 0.9), at: 0)
        XCTAssertEqual(feed([.cross, .down], left: (0.9, 0), at: 0.5), [], "no confirm, no step, no repeat")
        XCTAssertEqual(feed([.down], left: (0.4, 0), at: 0.6), [])
        feed(at: 0.7)
        XCTAssertEqual(feed([.cross], at: 0.8), [e(.confirm)])
        XCTAssertEqual(feed([.cross], left: (0.9, 0), at: 0.9), [e(.right)])
    }

    func testHandedOverSendsNothingAndKeepsHeldKeysSilent() {
        XCTAssertEqual(feed([.down], at: 0, handedOver: true), [])
        XCTAssertEqual(feed([.down], at: 0.5), [], "the d-pad pressed during the switcher stays silent")
        feed(at: 0.6)
        XCTAssertEqual(feed([.down], at: 0.7), [e(.down)])
    }

    // MARK: the page's requests (§7.2)

    func testRequestsAreCheckedAndUndoneWhenTheModeEnds() {
        var cues: [(WebCue, Double)] = [], taps = 0
        let requests = PadRequests(cue: { cues.append(($0, $1)) }, dictation: { taps += 1; return true })
        XCTAssertNil(requests.handle("padCue", ["cue": "wall", "pan": 3]))
        XCTAssertEqual(cues.first?.0, .wall); XCTAssertEqual(cues.first?.1, 1, "pan is clamped")
        XCTAssertNotNil(requests.handle("padCue", ["cue": "snap", "pan": 0]), "not one of the spec's cues")
        XCTAssertNotNil(requests.handle("padCue", ["cue": "select", "pan": true]))
        XCTAssertNil(requests.handle("padFocus", ["kind": "select"]))
        XCTAssertNil(requests.handle("padFocus", ["kind": "select"]))
        XCTAssertNil(requests.handle("padFocus", ["kind": "number"]))
        XCTAssertNotNil(requests.handle("padFocus", ["kind": "button"]))
        XCTAssertNil(requests.handle("padText", ["action": "begin"]))
        XCTAssertNil(requests.handle("padText", ["action": "begin"]))
        XCTAssertEqual(taps, 1, "a second begin does not stop it again")
        XCTAssertNil(requests.handle("padFocus", ["kind": "select"]))
        requests.modeEnded()
        XCTAssertEqual(taps, 2, "voice input stops with the mode")
    }

    func testMessagesMatchTheSpecFieldForField() {
        XCTAssertEqual(PadMessage.mode(active: true, surface: .window, swapConfirm: false).object as NSDictionary,
                       ["version": 1, "type": "padMode", "payload": ["active": true, "surface": "window", "swapConfirm": false]])
        XCTAssertEqual(PadMessage.key(.init(key: .nextTab, repeats: false)).object as NSDictionary,
                       ["version": 1, "type": "pad", "payload": ["key": "nextTab", "repeat": false]])
        XCTAssertEqual(PadMessage.scroll(dx: 0, dy: -40).object as NSDictionary,
                       ["version": 1, "type": "padScroll", "payload": ["dx": 0, "dy": -40]])
        XCTAssertEqual(PadMessage.button(.square).object as NSDictionary,
                       ["version": 1, "type": "padButton", "payload": ["button": "square"]])
    }

    func testAPageClaimsOnlyTheButtonsItMayTake() {
        var claims: [Set<PadClaim>] = []
        let requests = PadRequests(cue: { _, _ in }, dictation: { false }, claim: { claims.append($0) })
        XCTAssertNil(requests.handle("padClaim", ["buttons": ["square"]]))
        XCTAssertNil(requests.handle("padClaim", ["buttons": [String]()]))
        XCTAssertNotNil(requests.handle("padClaim", ["buttons": ["cross"]]), "✕ is the page's confirm already, not a claim")
        XCTAssertNotNil(requests.handle("padClaim", ["buttons": "square"]))
        XCTAssertEqual(claims, [[.square], []])
        XCTAssertEqual(PadRequests.types["padClaim"], ["buttons"])
    }
}

/// The interface mode inside the real input path: what the engine and the OS still see.
final class PadModeCoordinatorTests: XCTestCase {
    private var posted: [SentEvent] = [], keys: [SentEvent] = [], messages: [PadMessage] = []
    private var surface: PadSurface? = .window
    private var oldPost: ((SentEvent) throws -> Void)!, oldDry = false

    override func setUp() {
        oldPost = Desk.post; oldDry = Desk.dryRun
        Desk.dryRun = false
        Desk.post = { [unowned self] in posted.append($0) }
    }
    override func tearDown() {
        Desk.post = { _ in }; Desk.control.releaseMouseButtons()
        Desk.post = oldPost; Desk.dryRun = oldDry
    }
    /// The lifecycle hands the coordinator DS Control's Profile while a page can be driven, and Global (the window is
    /// the only app here) otherwise, once the controller is at rest. These tests start in DS Control's Profile.
    private func coordinator(_ global: Configuration = .builtIn) -> InputCoordinator {
        let configuration = global.effective(for: Configuration.selfApp)
        let keyboard = Desk.keyboard(create: { code, down in true },
                                      post: { [unowned self] in keys.append($0) })
        let c = Desk.coordinator(configuration: configuration, keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
                                         sessionAvailable: { true })
        c.padSurface = { [unowned self] in surface }
        c.onPad = { [unowned self] message, _ in messages.append(message) }
        var own = true
        let follow = { [unowned c] in
            let wanted = c.pad != nil
            guard wanted != own, c.atRest else { return }
            own = wanted
            c.replaceSession(configuration: global.effective(for: wanted ? Configuration.selfApp : nil), at: c.lastNow)
        }
        c.onPadChanged = follow; c.onSettled = follow
        c.begin(.init(), at: 0)
        return c
    }
    private var mouse: [SentEvent.Kind] { posted.map(\.type).filter { $0 != .mouseMoved && $0 != .scrollWheel } }
    private var moves: Int { posted.filter { $0.type == .mouseMoved }.count }
    private var keyDowns: [Int64] { keys.filter { $0.type == .keyDown }.map(KeyboardEventObservation.code) }
    private var padKeys: [PadKey] { messages.compactMap { if case .key(let e) = $0 { return e.key }; return nil } }

    func testInTheModeTheSticksAndButtonsOnlyNavigate() {
        let c = coordinator()
        c.receive(.init(), cause: .tick, at: 0.01)
        XCTAssertEqual(messages.first, .mode(active: true, surface: .window, swapConfirm: false))
        for i in 1...10 { c.receive(.init(leftX: 1, rightY: 1), cause: .tick, at: 0.02 + Double(i) / 60) }
        XCTAssertEqual(moves, 0, "the left stick does not move the mouse")
        XCTAssertFalse(posted.contains { $0.type == .scrollWheel }, "the right stick does not scroll the system")
        XCTAssertEqual(padKeys, [.right])
        XCTAssertTrue(messages.contains { if case .scroll = $0 { return true }; return false })
        c.receive(.init(), cause: .input, at: 0.5)
        c.receive(.init(buttons: [.cross]), cause: .input, at: 0.6)
        c.receive(.init(), cause: .input, at: 0.7)
        c.receive(.init(buttons: [.down]), cause: .input, at: 0.8)
        c.receive(.init(), cause: .input, at: 0.9)
        XCTAssertEqual(mouse, [], "✕ does not click")
        XCTAssertEqual(keyDowns, [], "the d-pad sends no arrow key")
        XCTAssertEqual(padKeys, [.right, .confirm, .down])
    }

    /// The maintainer, 2026-11-23: a key DS Control's Profile leaves alone does what Global says, as in any app.
    func testAKeyTheProfileLeavesAloneFollowsGlobal() {
        let c = coordinator()
        c.receive(.init(), cause: .tick, at: 0.01)
        c.receive(.init(buttons: [.square]), cause: .input, at: 0.1)
        c.receive(.init(), cause: .input, at: 0.2)
        XCTAssertEqual(keyDowns, [36], "□ is Shift-Return, as in Global")
        XCTAssertEqual(padKeys, [])
    }

    /// The keys page claims □ to switch its layer: the press goes to the page once, and is no Shift-Return.
    /// Given back, or pressed with L1 (the layer combos), □ is the engine's again.
    func testAClaimedSquareGoesToThePageInsteadOfShiftReturn() {
        let c = coordinator()
        c.receive(.init(), cause: .tick, at: 0.01)
        c.padClaim([.square]); messages = []
        c.receive(.init(buttons: [.square]), cause: .input, at: 0.1)
        c.receive(.init(buttons: [.square]), cause: .tick, at: 0.6)
        c.receive(.init(), cause: .input, at: 0.7)
        XCTAssertEqual(messages, [.button(.square)], "once per press, never repeated")
        XCTAssertEqual(keyDowns, [], "no Shift-Return")
        XCTAssertEqual(padKeys, [])

        messages = []
        c.receive(.init(buttons: [.down]), cause: .input, at: 0.8)
        c.receive(.init(buttons: [.down, .square]), cause: .input, at: 0.85)
        c.receive(.init(), cause: .input, at: 0.9)
        XCTAssertEqual(messages, [.key(.init(key: .down, repeats: false))], "with another button held it is not the page's")

        c.padClaim([]); messages = []; keys = []
        c.receive(.init(buttons: [.square]), cause: .input, at: 1.0)
        c.receive(.init(), cause: .input, at: 1.1)
        XCTAssertEqual(messages, [])
        XCTAssertEqual(keyDowns, [36], "given back, □ is Shift-Return as in Global")
    }

    /// M2: the page's drawer reaches the translator and the trigger, and goes with the surface that asked for it.
    func testTheDrawerFollowsThePageAndEndsWithTheSurface() {
        let c = coordinator()
        var felt: [Bool] = []
        c.onPadDrawer = { felt.append($0) }
        c.receive(.init(), cause: .tick, at: 0.01)
        c.padTrigger(true); c.padTrigger(true); messages = []
        c.receive(.init(r2: 0.6), cause: .input, at: 0.1)
        c.receive(.init(r2: 0.8), cause: .input, at: 0.6)
        XCTAssertEqual(padKeys, [], "a slow pull into the resistance is not spent")
        c.receive(.init(r2: 0.95), cause: .input, at: 0.9)
        XCTAssertEqual(padKeys, [.nextSection], "the full pull opens")
        c.receive(.init(), cause: .input, at: 1.0)
        surface = nil
        c.receive(.init(), cause: .tick, at: 1.5)
        XCTAssertEqual(felt, [true, false], "asked once, and let go when the interface mode ends")
        XCTAssertFalse(c.padDrawer)
    }

    func testAClaimDoesNothingOutsideTheInterfaceMode() {
        let c = coordinator()
        c.receive(.init(), cause: .tick, at: 0.01)
        c.padClaim([.square])
        c.padEditing(true); c.padNative(true, at: 0.05)
        messages = []
        c.receive(.init(buttons: [.square]), cause: .input, at: 0.1)
        c.receive(.init(), cause: .input, at: 0.2)
        XCTAssertFalse(messages.contains(.button(.square)), "a field being edited keeps □ for typing")
    }

    /// The maintainer, 2026-11-23: R1 did not change tab (L1 did). Real samples carry the physical buttons, and
    /// R1 also has the recording double tap, so the trigger stage holds its press back and replays it later.
    func testAQuickR1ChangesTabWithADoubleTapOnR1() throws {
        let config = try Configuration.validated(Data(#"{"schemaVersion":1,"triggers":{"double:r1":"memo_record","chord:r1+circle":"copy"}}"#.utf8))
        let c = coordinator(config)
        func send(_ b: Set<DesktopInput.Button>, _ cause: DesktopInput.Cause = .input, at t: Double) {
            c.receive(.init(buttons: b, physicalButtons: b), cause: cause, at: t)
        }
        send([], .tick, at: 0.01)
        send([.r1], at: 0.1); send([], at: 0.18)
        for i in 1...40 { send([], .tick, at: 0.18 + Double(i) / 60) }
        send([.l1], at: 1.1); send([], at: 1.18)
        for i in 1...40 { send([], .tick, at: 1.18 + Double(i) / 60) }
        XCTAssertEqual(padKeys, [.nextTab, .prevTab])
        send([.r1], at: 2); send([], at: 2.08); send([.r1], at: 2.16); send([], at: 2.24)
        for i in 1...40 { send([], .tick, at: 2.24 + Double(i) / 60) }
        XCTAssertEqual(padKeys, [.nextTab, .prevTab], "the double tap is the recording, not two tabs")
    }

    func testLeavingTheFrontLetsGoOfWhatIsHeldOnBothSides() {
        let c = coordinator()
        c.receive(.init(buttons: [.cross], leftX: 1), cause: .input, at: 0.1)
        surface = nil
        c.receive(.init(buttons: [.cross], leftX: 1), cause: .tick, at: 0.2)
        XCTAssertEqual(messages.last, .mode(active: false, surface: .window, swapConfirm: false))
        for i in 1...5 { c.receive(.init(buttons: [.cross], leftX: 1), cause: .tick, at: 0.2 + Double(i) / 60) }
        XCTAssertEqual(mouse, [], "the held ✕ never clicks on the ordinary side")
        XCTAssertEqual(moves, 0, "the pushed stick waits to come back")
        c.receive(.init(), cause: .input, at: 0.5)
        c.receive(.init(buttons: [.cross]), cause: .input, at: 0.6)
        c.receive(.init(), cause: .input, at: 0.7)
        XCTAssertEqual(mouse, [.leftMouseDown, .leftMouseUp], "everything as before once let go")
        for i in 1...5 { c.receive(.init(leftX: 1), cause: .tick, at: 0.8 + Double(i) / 60) }
        XCTAssertGreaterThan(moves, 0)
        let count = messages.count
        c.receive(.init(buttons: [.down]), cause: .input, at: 1)
        XCTAssertEqual(messages.count, count, "nothing goes to the page any more")
    }

    func testAPracticeAreaGetsTheOrdinaryMappingsUntilTheFocusMovesOn() {
        var native: [Bool] = []
        let requests = PadRequests(cue: { _, _ in }, dictation: { false }, native: { native.append($0) })
        XCTAssertFalse(requests.windowReady, "the main window waits for its page")
        XCTAssertNotNil(requests.handle("padReady", ["ready": 1]))
        XCTAssertNil(requests.handle("padReady", ["ready": true]))
        XCTAssertTrue(requests.windowReady)
        XCTAssertNil(requests.handle("padFocus", ["kind": "native"]))
        XCTAssertNil(requests.handle("padFocus", ["kind": "other"]))
        XCTAssertEqual(native, [true, false])

        let c = coordinator()
        c.receive(.init(), cause: .tick, at: 0.01)
        c.padNative(true, at: 0.05)
        XCTAssertEqual(messages.last, .mode(active: false, surface: .window, swapConfirm: false), "the page hears the mode end")
        c.receive(.init(buttons: [.cross]), cause: .input, at: 0.1)
        c.receive(.init(), cause: .input, at: 0.2)
        XCTAssertEqual(mouse, [.leftMouseDown, .leftMouseUp], "✕ clicks as usual, the window still in front")
        for i in 1...5 { c.receive(.init(leftX: 1), cause: .tick, at: 0.3 + Double(i) / 60) }
        XCTAssertGreaterThan(moves, 0, "the left stick moves the cursor")
        c.receive(.init(), cause: .tick, at: 0.5)
        c.padNative(false, at: 0.6)
        XCTAssertEqual(messages.last, .mode(active: true, surface: .window, swapConfirm: false), "back to the interface mode")

        c.padNative(true, at: 0.7)
        surface = nil
        c.receive(.init(), cause: .tick, at: 0.8)
        surface = .window
        c.receive(.init(), cause: .tick, at: 0.9)
        XCTAssertEqual(messages.last, .mode(active: true, surface: .window, swapConfirm: false), "leaving the front forgets the practice area")
    }

    /// UNIFY: editing a field — typing and deleting with the ordinary mappings, but ✕ / ○ still reach the page.
    func testEditingAFieldKeepsConfirmAndBackForThePage() {
        var native: [Bool] = [], edit: [Bool] = []
        let requests = PadRequests(cue: { _, _ in }, dictation: { false }, native: { native.append($0) }, edit: { edit.append($0) })
        XCTAssertNil(requests.handle("padFocus", ["kind": "edit"]))
        XCTAssertNil(requests.handle("padFocus", ["kind": "other"]))
        XCTAssertEqual(native, [true, false]); XCTAssertEqual(edit, [true, false])

        for (swap, confirm, back) in [(false, DesktopInput.Button.cross, DesktopInput.Button.circle), (true, .circle, .cross)] {
            let c = swap ? coordinator(ConfigFixture.value("\"parameters\":{\"swapConfirm\":true}")) : coordinator()
            c.receive(.init(), cause: .tick, at: 0.01)
            c.padEditing(true); c.padNative(true, at: 0.05)
            posted = []; messages = []
            c.receive(.init(buttons: [confirm]), cause: .input, at: 0.1)
            c.receive(.init(buttons: [confirm]), cause: .input, at: 0.15)
            c.receive(.init(), cause: .input, at: 0.2)
            XCTAssertEqual(messages, [.key(.init(key: .confirm, repeats: false))], "swap \(swap): confirm goes to the page once per press")
            c.receive(.init(buttons: [back]), cause: .input, at: 0.3)
            c.receive(.init(), cause: .input, at: 0.4)
            XCTAssertEqual(messages.last, .key(.init(key: .back, repeats: false)), "swap \(swap)")
            XCTAssertEqual(mouse, [], "swap \(swap): neither clicks")
            messages = []
            c.receive(.init(buttons: [.triangle]), cause: .input, at: 0.5)
            c.receive(.init(), cause: .input, at: 0.6)
            XCTAssertEqual(messages, [], "the other buttons keep their ordinary mappings")
            c.padEditing(false); c.padNative(false, at: 0.7)
            XCTAssertEqual(messages.last, .mode(active: true, surface: .window, swapConfirm: swap), "back to the interface mode")
        }
    }

    /// UI-0.6.1: AIDA's window has the keyboard. ✕ ○, the directions, Options and both sticks move around in it; every
    /// other key, and any of these with another held, is the user's own as before.
    func testAidaTakesOnlyWhatMovesAroundInIt() {
        let c = coordinator()
        surface = nil
        var reach = AidaKeys.Reach.away
        c.aidaReach = { reach }
        c.receive(.init(), cause: .tick, at: 0.01); c.receive(.init(), cause: .tick, at: 0.02)
        messages = []; keys = []; posted = []
        // L1 + R1 opened it: what is held then stays the engine's until it is let go.
        reach = .page
        c.receive(.init(buttons: [.l1, .r1]), cause: .input, at: 0.1)
        XCTAssertEqual(messages, [.mode(active: true, surface: .aida, swapConfirm: false)])
        c.receive(.init(), cause: .input, at: 0.2)
        messages = []; keys = []; posted = []
        var now = 0.3
        func press(_ buttons: Set<DesktopInput.Button>, cause: DesktopInput.Cause = .input) { c.receive(.init(buttons: buttons), cause: cause, at: now); c.receive(.init(), cause: .input, at: now + 0.05); now += 0.4 }
        for button in [DesktopInput.Button.cross, .down, .options, .circle] { press([button]) }
        XCTAssertEqual(padKeys, [.confirm, .down, .options, .back])
        XCTAssertEqual(mouse, []); XCTAssertEqual(keyDowns, [])
        press([.triangle]); XCTAssertEqual(keyDowns, [51], "△ deletes in it as anywhere")
        press([.square]); XCTAssertEqual(keyDowns, [51, 36], "□ breaks the line")
        messages = []
        c.receive(.init(buttons: [.l1]), cause: .input, at: now); c.receive(.init(buttons: [.l1, .cross]), cause: .input, at: now + 0.05); c.receive(.init(), cause: .input, at: now + 0.1); now += 0.5
        XCTAssertEqual(messages, [], "with L1 held it is a shortcut of the user's")

        // Both sticks, without a pointer or a wheel behind the window.
        posted = []
        for i in 1...10 { c.receive(.init(leftX: 0.1 * Float(i), rightY: 0.1 * Float(i)), cause: .tick, at: now + Double(i) / 60) }
        XCTAssertEqual(padKeys, [.right]); XCTAssertTrue(messages.contains { if case .scroll = $0 { return true }; return false })
        XCTAssertEqual(moves, 0); XCTAssertFalse(posted.contains { $0.type == .scrollWheel })
        now += 0.5; c.receive(.init(), cause: .tick, at: now); now += 0.1

        // A name is being written: only ✕ and ○ are the page's.
        reach = .edit; messages = []; keys = []
        press([.cross]); press([.left], cause: .tick)   // the engine sends an arrow on its tick
        XCTAssertEqual(padKeys, [.confirm]); XCTAssertEqual(keyDowns, [123])

        // ○ puts it away, and is no right click in the app behind it, however long it is held.
        reach = .page; messages = []; posted = []
        c.receive(.init(buttons: [.circle]), cause: .input, at: now)
        reach = .away
        c.receive(.init(buttons: [.circle]), cause: .tick, at: now + 0.1)
        XCTAssertEqual(messages, [.key(.init(key: .back, repeats: false)), .mode(active: false, surface: .aida, swapConfirm: false)])
        c.receive(.init(), cause: .input, at: now + 0.2); XCTAssertEqual(mouse, [])
        now += 0.5
        press([.cross]); XCTAssertEqual(mouse, [.leftMouseDown, .leftMouseUp], "away: ✕ clicks again")
        for i in 1...5 { c.receive(.init(leftX: 1), cause: .tick, at: now + Double(i) / 60) }
        XCTAssertGreaterThan(moves, 0)
    }

    /// ONBOARD: the guide asks for one key after another. None of them does anything else, a trigger and a shoulder included.
    func testTheGuidesPracticeTakesEveryKey() {
        let c = coordinator()
        surface = nil
        c.aidaReach = { .all }
        c.receive(.init(), cause: .tick, at: 0.01); c.receive(.init(), cause: .tick, at: 0.02)
        messages = []; keys = []; posted = []
        var now = 0.1
        func press(_ input: DesktopInput.Snapshot) { c.receive(input, cause: .input, at: now); c.receive(.init(), cause: .input, at: now + 0.1); now += 1 }
        for button in [DesktopInput.Button.cross, .circle, .l1, .r1, .triangle, .square, .options, .create] { press(.init(buttons: [button])) }
        press(.init(l2: 1)); press(.init(r2: 1))
        c.receive(.init(), cause: .tick, at: now)
        XCTAssertEqual(padKeys, [.confirm, .back, .options])
        XCTAssertEqual(mouse, []); XCTAssertEqual(keyDowns, [])
    }

    func testGlobalGesturesKeepWorking() {
        let c = coordinator()
        c.receive(.init(), cause: .tick, at: 0.01)
        // R3+R2: the desktop switch.
        c.receive(.init(), cause: .r3(true), at: 0.1)
        c.receive(.init(r2: 1), cause: .tick, at: 0.11)
        c.receive(.init(), cause: .r3(false), at: 0.12)
        c.receive(.init(), cause: .tick, at: 0.13)
        XCTAssertFalse(c.session.state.enabled)
        XCTAssertEqual(messages.last, .mode(active: false, surface: .window, swapConfirm: false), "locked: no interface mode")
        c.receive(.init(), cause: .r3(true), at: 0.2)
        c.receive(.init(r2: 1), cause: .tick, at: 0.21)
        c.receive(.init(), cause: .r3(false), at: 0.22)
        c.receive(.init(), cause: .tick, at: 0.23)
        XCTAssertTrue(c.session.state.enabled)
        XCTAssertEqual(messages.last, .mode(active: true, surface: .window, swapConfirm: false))
        // Long R1: the app switcher (Cmd held, Tab), and no tab change for the page.
        keys = []
        c.receive(.init(buttons: [.r1]), cause: .input, at: 1)
        c.receive(.init(buttons: [.r1]), cause: .tick, at: 1.3)
        XCTAssertTrue(c.session.switching)
        XCTAssertTrue(keyDowns.contains(48), "Tab with Cmd held")
        c.receive(.init(), cause: .input, at: 1.4)
        XCTAssertFalse(padKeys.contains(.nextTab))
        // Short R1: the page's next tab, and no Cmd-Tab.
        keys = []
        c.receive(.init(buttons: [.r1]), cause: .input, at: 2)
        c.receive(.init(), cause: .input, at: 2.1)
        XCTAssertEqual(padKeys.last, .nextTab)
        XCTAssertEqual(keyDowns, [])
    }

    func testTheSwapAlsoTurnsTheModeAround() {
        let c = coordinator(ConfigFixture.value("\"parameters\":{\"swapConfirm\":true}"))
        c.receive(.init(), cause: .tick, at: 0.01)
        XCTAssertEqual(messages.first, .mode(active: true, surface: .window, swapConfirm: true))
        c.receive(.init(buttons: [.circle]), cause: .input, at: 0.1)
        XCTAssertEqual(padKeys, [.confirm])
    }
}
