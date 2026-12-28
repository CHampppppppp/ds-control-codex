import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-INPUT (design 4.1): system gestures can be bound, held groups fire after their time, and nothing can lock the
/// maintainer out of the desktop switch or the stick lock.
final class SystemGestureTests: XCTestCase {
    private func diagnostics(_ body: String) -> String {
        ConfigFixture.resolve("{\"schemaVersion\":1," + body + "}").diagnostics.joined()
    }
    private let lockBySticks = #""input":{"gestures":{"hold:leftStickDown+rightStickDown@1.0":"system_sticks"}}"#
    private let down = DesktopInput.Snapshot(leftY: -1, rightY: -1)

    private func fixture(_ body: String, events: @escaping (String) -> Void) -> OptionsCoordinatorFixture {
        let f = OptionsCoordinatorFixture(), config = ConfigFixture.value(body)
        f.coordinator.useConfiguration { config }
        f.coordinator.emitEvent = events
        f.coordinator.webRefusal = { nil }
        f.coordinator.onWeb = { _, _ in }
        f.coordinator.onWheel = { _, _, _ in }
        return f
    }
    /// Ticks at 120 Hz from `start` to `end` with `sample` held.
    private func hold(_ f: OptionsCoordinatorFixture, _ sample: DesktopInput.Snapshot, from start: Double, to end: Double) {
        f.receive(sample, at: start)
        var t = start
        while t + 1.0 / 120 <= end + 1e-9 { t += 1.0 / 120; f.receive(sample, at: t, cause: .tick) }
        f.receive(sample, at: end, cause: .tick)
    }

    // MARK: parsing

    func testHoldOfAGroupParsesWithItsSecondsAndWritesOneSpelling() {
        let t = Bindings.Trigger("hold:rsDown+lsDown@1")
        XCTAssertEqual(t?.key, "hold:lsDown+rsDown@1.0")
        XCTAssertEqual(t?.seconds, 1.0)
        XCTAssertEqual(t?.group, true)
        XCTAssertEqual(t?.label, "按住 左摇杆推到底↓+右摇杆推到底↓ 1.0 秒")
        // The half-way names written in a hold mean the push to the edge: one spelling is written back.
        XCTAssertEqual(Bindings.Trigger("hold:rightStickDown+leftStickDown@1")?.key, "hold:lsDown+rsDown@1.0")
        XCTAssertEqual(Bindings.Trigger("hold:lsLeft+cross@0.5")?.key, "hold:cross+lsLeft@0.5")
        XCTAssertNil(Bindings.Trigger("seq:l1>lsDown"), "edges are for holds only")
        XCTAssertNil(Bindings.Trigger("hold:lsDown+leftStickDown@1.0"), "the same push twice")
        XCTAssertEqual(Bindings.Trigger("hold:r3+r2Full@0.5")?.key, "hold:r3+r2Full@0.5")
        for bad in ["hold:cross+circle@0.2", "hold:cross+circle@3.1", "hold:cross+circle@1.25", "hold:l2+cross@1.0",
                    "hold:leftStickDown", "hold:a+b+c+d+e@1.0", "hold:cross+cross@1.0"] {
            XCTAssertNil(Bindings.Trigger(bad), bad)
        }
        // A single key without seconds is the old long-press.
        XCTAssertEqual(Bindings.Trigger("hold:cross")?.group, false)
        XCTAssertEqual(Bindings.Trigger("hold:cross@1.5")?.group, false)
    }

    func testAGroupInsideAnotherIsAConflict() {
        XCTAssertFalse(diagnostics(#""triggers":{"hold:cross+circle@1.0":"copy","hold:circle+cross+square@0.5":"cut"}"#).isEmpty)
        XCTAssertTrue(diagnostics(#""triggers":{"hold:cross+circle@1.0":"copy","hold:square+triangle@0.5":"cut"}"#).isEmpty)
        XCTAssertFalse(diagnostics(#""triggers":{"hold:cross+circle@1.0":"copy","hold:circle+cross@2.0":"cut"}"#).isEmpty)
    }

    // MARK: anti-lockout

    func testTheLastDesktopOrStickBindingCannotBeRemoved() {
        XCTAssertTrue(diagnostics(#""input":{"gestures":{"seq:r3>r2Full":"none"}}"#).contains(L10n.t("app.config.input.gestures.desktopRequired.error")))
        XCTAssertTrue(diagnostics(#""input":{"gestures":{"seq:l3>l2Full":"none"}}"#).contains(L10n.t("app.config.input.gestures.sticksRequired.error")))
        // Moved, not removed: fine.
        XCTAssertEqual(diagnostics(#""input":{"gestures":{"seq:l3>l2Full":"none","hold:leftStickDown+rightStickDown@1.0":"system_sticks"}}"#), "")
    }

    func testAnAppCannotOverrideTheDesktopSwitch() {
        let app = diagnostics(#""apps":{"com.x":{"triggers":{"chord:cross+circle":"system_desktop"}}}"#)
        XCTAssertTrue(app.contains(L10n.t("app.config.bindings.system.globalOnly.error")), app)
        XCTAssertFalse(diagnostics(#""triggers":{"chord:cross+circle":"system_sticks"}"#).isEmpty)
        XCTAssertFalse(diagnostics(#""base":{"cross":"system_desktop"}"#).isEmpty)
        XCTAssertFalse(diagnostics(#""apps":{"com.x":{"input":{"gestures":{"hold:cross+circle@1.0":"system_desktop"}}}}"#).isEmpty)
    }

    func testOnlyAllowedShapesPerSystemAction() {
        XCTAssertFalse(diagnostics(#""input":{"gestures":{"hold:cross+circle@1.0":"copy"}}"#).isEmpty)               // system only
        XCTAssertFalse(diagnostics(#""input":{"gestures":{"hold:cross+circle@1.0":"system_returnArm"}}"#).isEmpty)   // L1 + a key
        XCTAssertEqual(diagnostics(#""macro":{"up":"none"},"input":{"gestures":{"seq:l1>down":"none","seq:l1>up":"system_returnArm"}}"#), "")
        XCTAssertFalse(diagnostics(#""input":{"gestures":{"seq:l1>down":"none","seq:l1>up":"system_returnArm"}}"#).isEmpty, "L1 + ↑ is macro.up")
        XCTAssertFalse(diagnostics(#""input":{"gestures":{"hold:touchpadLeft+cross@1.0":"system_desktop"}}"#).isEmpty)
    }

    // MARK: firing

    /// The card's evidence: two sticks down 1 s toggles the stick lock; 0.9 s does nothing; the hold is felt.
    func testTwoSticksDownForOneSecondLocksTheSticks() {
        var events: [String] = []
        let f = fixture(lockBySticks) { events.append($0) }
        XCTAssertTrue(f.coordinator.session.state.sticksEnabled)
        hold(f, down, from: 1, to: 1.9)
        XCTAssertTrue(f.coordinator.session.state.sticksEnabled, "0.9 s: not yet")
        XCTAssertEqual(events, [])
        hold(f, down, from: 1.9 + 1.0 / 120, to: 2.0)
        XCTAssertFalse(f.coordinator.session.state.sticksEnabled, "1.0 s: locked")
        XCTAssertEqual(events, ["gesture-confirmed"])
        hold(f, down, from: 2.0 + 1.0 / 120, to: 4)
        XCTAssertEqual(events, ["gesture-confirmed"], "once per hold")
        f.receive(.init(), at: 4.1)
        hold(f, down, from: 5, to: 6)
        XCTAssertTrue(f.coordinator.session.state.sticksEnabled, "held again: unlocked")
        XCTAssertEqual(events.count, 2)
    }

    func testTheDesktopSwitchWorksWhileDesktopControlIsOff() {
        var events: [String] = []
        let f = fixture(#""input":{"gestures":{"hold:create+triangle@0.5":"system_desktop"}}"#) { events.append($0) }
        let both = DesktopInput.Snapshot(buttons: [.create, .triangle])   // .options is Create
        hold(f, both, from: 1, to: 1.5)
        XCTAssertFalse(f.coordinator.session.state.enabled)
        f.receive(.init(), at: 1.6)
        hold(f, both, from: 2, to: 2.5)
        XCTAssertTrue(f.coordinator.session.state.enabled)
        XCTAssertEqual(events, ["gesture-confirmed", "gesture-confirmed"])
    }

    func testSystemGesturesWorkWhileTheWebLayerIsOpen() {
        var events: [String] = []
        let f = fixture(lockBySticks) { events.append($0) }
        for (t, s) in [(1.0, DesktopInput.Snapshot(buttons: [.l1])), (1.05, .init()), (1.1, .init(buttons: [.l1])), (1.15, .init())] { f.receive(s, at: t) }
        XCTAssertEqual(f.coordinator.owner, .web)
        hold(f, down, from: 2, to: 3)
        XCTAssertFalse(f.coordinator.session.state.sticksEnabled)
        XCTAssertEqual(events, ["gesture-confirmed"])
    }

    func testSystemGesturesWorkWhileTheWheelIsOpen() {
        var events: [String] = []
        let f = fixture(#""input":{"gestures":{"hold:create+triangle@0.5":"system_sticks"}},"wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}"#) { events.append($0) }
        f.receive(.init(l2: 1, r2: 1), at: 1)
        XCTAssertEqual(f.coordinator.owner, .wheel)
        hold(f, .init(buttons: [.create, .triangle], l2: 1, r2: 1), from: 2, to: 3)
        XCTAssertFalse(f.coordinator.session.state.sticksEnabled)
        XCTAssertEqual(events, ["gesture-confirmed"])
    }

    /// While the wheel is open the sticks pick its cells: a stick gesture is not matched.
    func testStickGesturesWaitWhileTheWheelIsOpen() {
        var events: [String] = []
        let f = fixture(lockBySticks + #","wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}"#) { events.append($0) }
        f.receive(.init(l2: 1, r2: 1), at: 1)
        XCTAssertEqual(f.coordinator.owner, .wheel)
        hold(f, .init(l2: 1, r2: 1, leftY: -1, rightY: -1), from: 2, to: 3.5)
        XCTAssertTrue(f.coordinator.session.state.sticksEnabled)
        XCTAssertEqual(events, [])
    }

    // MARK: sticks pushed to the edge

    /// The maintainer's gesture: both sticks pushed all the way down, no key. Short of the edge it is not held.
    func testBothSticksToTheEdgeWithNoKeyIsAGesture() {
        var events: [String] = []
        let f = fixture(lockBySticks) { events.append($0) }
        hold(f, .init(leftY: -0.8, rightY: -0.8), from: 1, to: 2.5)
        XCTAssertTrue(f.coordinator.session.state.sticksEnabled, "0.8: short of the 0.85 edge")
        f.receive(.init(), at: 2.6)
        hold(f, .init(leftX: 0.2, leftY: -0.9, rightY: -0.95), from: 3, to: 4)
        XCTAssertFalse(f.coordinator.session.state.sticksEnabled)
        XCTAssertEqual(events, ["gesture-confirmed"])
        // The edge is a parameter.
        let g = fixture(lockBySticks + #","parameters":{"stickEdge":0.75}"#) { _ in }
        hold(g, .init(leftY: -0.8, rightY: -0.8), from: 1, to: 2)
        XCTAssertFalse(g.coordinator.session.state.sticksEnabled)
    }

    func testAStickAtTheEdgeOfABoundGroupStopsMovingTheCursorUntilItIsBackInTheMiddle() {
        func moves(_ body: String, _ frames: (OptionsCoordinatorFixture) -> Void) -> Int {
            let savedPost = Desk.post, savedDry = Desk.dryRun
            defer { Desk.post = savedPost; Desk.dryRun = savedDry }
            var count = 0
            let me = Thread.current
            Desk.post = { if Thread.current == me, $0.type == .mouseMoved { count += 1 } }
            Desk.dryRun = false
            let f = fixture(body) { _ in }
            frames(f)
            return count
        }
        // Both sticks of 两个摇杆推到底, for less than the gesture's second.
        let push: (OptionsCoordinatorFixture) -> Void = { self.hold($0, .init(leftY: -1, rightY: -1), from: 1, to: 1.5) }
        XCTAssertGreaterThan(moves(#""parameters":{"cursorSpeed":1600}"#, push), 0, "unbound: the stick moves the cursor")
        XCTAssertEqual(moves(lockBySticks, push), 0, "bound: the push to the edge moves nothing")
        // Still hidden on the way back, until it is near the centre; then it moves the cursor again.
        XCTAssertEqual(moves(lockBySticks) { f in push(f); self.hold(f, .init(leftY: -0.5), from: 1.6, to: 2) }, 0)
        XCTAssertGreaterThan(moves(lockBySticks) { f in push(f); f.receive(.init(), at: 1.6); self.hold(f, .init(leftY: -0.5), from: 1.7, to: 2) }, 0)
        // Only one of the two at the edge: the gesture is not all there, the stick moves the cursor as ever.
        XCTAssertGreaterThan(moves(lockBySticks) { self.hold($0, .init(leftY: -1), from: 1, to: 1.5) }, 0)
        // A stick the gesture does not name keeps moving things.
        XCTAssertGreaterThan(moves(#""input":{"gestures":{"hold:rsDown+cross@1.0":"system_sticks"}}"#, push), 0)
    }

    func testAWheelCannotBeOpenedByASticksGesture() {
        XCTAssertTrue(diagnostics(#""input":{"gestures":{"hold:lsDown+rsDown@1.0":"system_wheel:main"}}"#).contains("装备栏"))
        XCTAssertEqual(diagnostics(#""input":{"gestures":{"seq:r3>r2Full":"none","hold:lsUp+rsUp@1.0":"system_desktop"}}"#), "", "sticks alone keep the desktop switch bound")
    }

    /// A gesture that pulls a trigger to the end keeps the safety wall while the rest is held, and is not doubled by
    /// `gesture-confirmed` (the wall is what the hand feels).
    func testATriggerGroupWallsAndIsNotDoubledByTheConfirmation() {
        var events: [String] = []
        let f = fixture(#""input":{"gestures":{"hold:cross+r2Full@0.5":"system_sticks"}}"#) { events.append($0) }
        var walls: [Bool] = []
        f.coordinator.observe = { _, out, _ in for case .wall(.right, let on) in out { walls.append(on) } }
        hold(f, .init(buttons: [.cross]), from: 1, to: 1.2)
        XCTAssertEqual(walls.last, true)
        hold(f, .init(buttons: [.cross], r2: 1), from: 1.3, to: 1.8)
        XCTAssertFalse(f.coordinator.session.state.sticksEnabled)
        XCTAssertEqual(events, [])
        f.receive(.init(), at: 2)
        XCTAssertEqual(walls.last, false)
    }

    // MARK: recording

    func testRecordingAGroupKeepsTheLongestCommonHold() {
        let presses: [(name: String, start: Double, end: Double)] = [("lsDown", 0, 1.48), ("rsDown", 0.1, 1.9)]
        XCTAssertEqual(InputRecorder.group(presses), .trigger("hold:lsDown+rsDown@1.3"))
        XCTAssertNotNil(InputRecorder.group([("cross", 0, 0.2), ("circle", 0, 0.2)]).failureText, "under 0.3 s")
        XCTAssertEqual(InputRecorder.group([("cross", 0, 9), ("circle", 0, 9)]), .trigger("hold:cross+circle@3.0"))
        if case .failure(let why) = InputRecorder.group([("l2", 0, 1), ("cross", 0, 1)]) { XCTAssertTrue(why.contains("扣到底")) }
        else { XCTFail("plain L2 accepted") }
    }

    /// Both sticks pushed down to the edge and held, nothing else: the recorder hears the half-way names on the way
    /// and keeps only the pushes. A stick that never reached the edge is refused.
    func testRecordingSticksPushedToTheEdge() {
        var r = InputRecorder(at: 0, resume: false, kind: .hold)
        let frames: [(DesktopInput.Snapshot, Double)] = [(.init(leftY: -0.6, rightY: -0.6), 0.05), (.init(leftY: -1, rightY: -1), 0.1),
                                                          (.init(leftY: -1, rightY: -1), 1.3), (.init(leftY: -0.6, rightY: -0.6), 1.35), (.init(), 1.4)]
        for (s, t) in frames { r.receive(InputRecorder.names(s), at: t) }
        r.receive([], at: 2.5)
        XCTAssertEqual(r.outcome, .trigger("hold:lsDown+rsDown@1.2"))
        var half = InputRecorder(at: 0, resume: false, kind: .hold)
        for (s, t) in [(DesktopInput.Snapshot(leftY: -1, rightY: -0.6), 0.1), (.init(leftY: -1, rightY: -0.6), 1.3), (.init(), 1.4)] { half.receive(InputRecorder.names(s), at: t) }
        half.receive([], at: 2.5)
        XCTAssertTrue(half.outcome?.failureText?.contains("推到底") == true, "\(String(describing: half.outcome))")
        // Mixed with a key.
        XCTAssertEqual(InputRecorder.group([("cross", 0, 1), ("lsLeft", 0, 1)]), .trigger("hold:cross+lsLeft@1.0"))
        // Not a hold: the pushes are dropped, the half-way names stay what they were.
        XCTAssertEqual(InputRecorder.classify([("l1", 0, 1), ("rightStickUp", 0.2, 0.4), ("rsUp", 0.25, 0.35)]), .trigger("seq:l1>rightStickUp"))
    }
}

private extension InputRecorder.Outcome {
    var failureText: String? { if case .failure(let s) = self { return s }; return nil }
}

/// CFG-INPUT: the status menu's 「开启桌面映射」 turns desktop control back on, and only on.
final class EnableDesktopFallbackTests: XCTestCase {
    func testTheFallbackOnlyTurnsDesktopControlOn() {
        let f = OptionsCoordinatorFixture()
        f.coordinator.enableDesktop(at: 0.5)
        XCTAssertTrue(f.coordinator.session.state.enabled, "already on: unchanged")
        // Switch it off with the built-in R3 + R2.
        f.receive(.init(actualR3: true), at: 1, cause: .r3(true)); f.receive(.init(r2: 1, actualR3: true), at: 1.05)
        f.receive(.init(r2: 1, actualR3: true), at: 1.1, cause: .tick); f.receive(.init(), at: 1.2); f.receive(.init(), at: 1.25, cause: .r3(false))
        XCTAssertFalse(f.coordinator.session.state.enabled)
        f.coordinator.enableDesktop(at: 2)
        XCTAssertTrue(f.coordinator.session.state.enabled)
    }
}
