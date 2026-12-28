import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// CFG-WHEEL: both sticks pick, click confirm, several wheels, per-app droplets, 4 / 6 / 8 places, the events.
final class SkillWheelConfigurableTests: XCTestCase {
    private typealias Slot = SkillWheel.Slot
    private typealias Spec = Configuration.Wheels.Spec
    private var wheel = SkillWheel()
    private let cells: [Slot: SkillWheel.Cell] = [
        .up: .init(symbol: "clipboard", name: "复制", content: .action(.copy)),
        .down: .init(symbol: "pin", name: "粘贴", content: .action(.paste)),
        .downLeft: .init(symbol: "folder", name: "常用", content: .folder([.upRight: .init(symbol: "circle-check", name: "剪切", content: .action(.cut))])),
    ]
    private func wheels(_ change: (inout Spec) -> Void = { _ in }) -> Configuration.Wheels {
        var w = Configuration.Wheels(main: cells); change(&w.specs["main"]!); return w
    }
    private static func point(_ degrees: Double?, _ length: Float) -> (Float, Float) {
        guard let degrees else { return (0, 0) }
        return (Float(cos(degrees * .pi / 180)) * length, Float(sin(degrees * .pi / 180)) * length)
    }
    @discardableResult
    private func feed(l2: Float = 1, r2: Float = 1, left: Double? = nil, leftLength: Float = 1, right: Double? = nil, rightLength: Float = 1,
                      buttons: Set<DesktopInput.Button> = [], r3: Bool = false, at t: Double, _ w: Configuration.Wheels? = nil) -> SkillWheel.Result {
        let (lx, ly) = Self.point(left, leftLength), (rx, ry) = Self.point(right, rightLength)
        let input = DesktopInput.Snapshot(buttons: buttons, l2: l2, r2: r2, leftX: lx, leftY: ly, rightX: rx, rightY: ry, l2IsVoice: false, actualR3: r3)
        return wheel.receive(input, wheels: w ?? wheels(), at: t)
    }

    // MARK: The computers (HOP-WHEEL)

    private static let eight: HopWheel = {
        var w = HopWheel(); w.slots = 8
        w.cells = [.up: .init(symbol: "house", name: "MacBook", content: .action(.none)), .right: .init(symbol: "server", name: "Tower", content: .action(.none))]
        w.ids = [.up: ""]; w.off = [.right]
        return w
    }()

    func testTheComputersOpenLikeAFolderWithTheirOwnPlaces() {
        wheel.computers = Self.eight
        let mine = wheels { $0.cells[.downRight] = .init(symbol: "monitor", name: "多机切换", content: .action(.computers)) }
        feed(at: 0, mine)
        feed(left: -30, at: 0.1, mine)
        XCTAssertEqual(feed(left: -30, at: 0.5, mine).events, [.entered(.downRight)]); XCTAssertEqual(wheel.slots, 8)
        XCTAssertEqual(feed(left: 0, at: 0.6, mine).events, [.picked(.right)], "straight right is a place of the eight only")
        feed(at: 0.7, mine); XCTAssertEqual(feed(at: 1, mine).events, [.left]); XCTAssertEqual(wheel.slots, 6)
        XCTAssertEqual(feed(left: -30, at: 1.1, mine).events, [.picked(.downRight)])
        XCTAssertEqual(feed(l2: 0.3, left: -30, at: 1.2, mine).events, [.closed], "let go before it opened: nothing runs")
        for (angle, id) in [(90.0, ""), (0, nil)] as [(Double, String?)] {
            wheel = SkillWheel(); wheel.computers = Self.eight
            feed(at: 2, mine); feed(left: -30, at: 2.1, mine); feed(left: -30, at: 2.5, mine); feed(left: angle, at: 2.6, mine)
            XCTAssertEqual(feed(l2: 0.3, left: angle, at: 2.7, mine).events, [.hopped(id), .closed])
        }
    }

    func testTheDrivenComputersWheelIsLentTheWayToTheComputers() {
        var lent = Self.eight; lent.lent = (.down, .init(symbol: "monitor", name: "多机切换", content: .action(.computers)))
        XCTAssertEqual(lent.adding(to: cells, places: WheelSlot.layout(6))[.upRight]?.name, "多机切换", "down is taken here: the first free place")
        XCTAssertEqual(lent.adding(to: [:], places: WheelSlot.layout(6)).keys.first, .down)
        let full = Dictionary(uniqueKeysWithValues: WheelSlot.layout(4).map { ($0, cells[.up]!) })
        XCTAssertEqual(lent.adding(to: full, places: WheelSlot.layout(4)), full, "a full wheel stays as it is")
        let own: [Slot: SkillWheel.Cell] = [.up: .init(symbol: "monitor", name: "我的", content: .action(.computers))]
        XCTAssertEqual(lent.adding(to: own, places: WheelSlot.layout(6)), own, "its own way is used")
        // An empty wheel opens for it.
        wheel.computers = lent
        XCTAssertEqual(feed(at: 0, .init()).events, [.opened])
    }

    // MARK: Sticks

    func testTheLeftStickPicksToo() {
        feed(at: 0)
        XCTAssertEqual(feed(left: 90, at: 0.1).events, [.picked(.up)]); XCTAssertEqual(wheel.steering, .left)
        XCTAssertEqual(feed(l2: 0.3, left: 90, at: 0.2).events, [.fired(.copy), .closed])     // released: runs, as shipped
    }

    func testTheRightStickStillPicks() {
        feed(at: 0)
        XCTAssertEqual(feed(right: -90, at: 0.1).events, [.picked(.down)]); XCTAssertEqual(wheel.steering, .right)
    }

    func testBothPushedTheFurtherOneWinsWithoutFlickering() {
        feed(at: 0)
        XCTAssertEqual(feed(left: 90, leftLength: 0.6, right: -90, rightLength: 0.9, at: 0.1).events, [.picked(.down)])
        // The left one is a little further now, but not by the margin: the right keeps it.
        XCTAssertEqual(feed(left: 90, leftLength: 0.95, right: -90, rightLength: 0.85, at: 0.2).events, [])
        XCTAssertEqual(wheel.steering, .right)
        // Clearly further: the left takes over.
        XCTAssertEqual(feed(left: 90, leftLength: 1, right: -90, rightLength: 0.6, at: 0.3).events, [.picked(.up)])
        XCTAssertEqual(wheel.steering, .left)
        // The left one back in the centre: the right one picks again.
        XCTAssertEqual(feed(left: 90, leftLength: 0.1, right: -90, rightLength: 0.6, at: 0.4).events, [.picked(.down)])
    }

    func testOneStickOnlyWhenSetSo() {
        let w = wheels { $0.sticks = .right }
        feed(at: 0, w)
        XCTAssertEqual(feed(left: 90, at: 0.1, w).events, [])
        XCTAssertEqual(feed(left: 90, right: -90, at: 0.2, w).events, [.picked(.down)])
    }

    func testNeitherStickMovesTheCursorWhileOpen() {
        let open = feed(left: 0, right: 0, at: 0)
        XCTAssertEqual([open.input.leftX, open.input.leftY, open.input.rightX, open.input.rightY], [0, 0, 0, 0])
        let steering = feed(left: 45, right: 200, at: 0.1)
        XCTAssertEqual([steering.input.leftX, steering.input.leftY, steering.input.rightX, steering.input.rightY], [0, 0, 0, 0])
        XCTAssertEqual(wheel.sticksHidden.left, true); XCTAssertEqual(wheel.sticksHidden.right, true)
    }

    // MARK: Click

    func testClickModeStaysOpenAfterTheTriggersAndRunsOnCross() {
        let w = wheels { $0.confirm = .click }
        feed(at: 0, w); feed(right: 90, at: 0.1, w)
        XCTAssertEqual(feed(l2: 0, r2: 0, right: 90, at: 0.2, w).events, []); XCTAssertTrue(wheel.isOpen)
        // ✕ is the wheel's while it is open, and stays hidden until let go.
        let fired = feed(l2: 0, r2: 0, right: 90, buttons: [.cross], at: 0.3, w)
        XCTAssertEqual(fired.events, [.fired(.copy), .closed]); XCTAssertFalse(fired.input.buttons.contains(.cross))
        XCTAssertFalse(feed(l2: 0, r2: 0, buttons: [.cross], at: 0.4, w).input.buttons.contains(.cross))
        feed(l2: 0, r2: 0, at: 0.5, w)
        XCTAssertTrue(feed(l2: 0, r2: 0, buttons: [.cross], at: 0.6, w).input.buttons.contains(.cross))   // closed: ✕ is ✕ again
    }

    func testClickModeRunsOnTheStickInUse() {
        let w = wheels { $0.confirm = .click }
        feed(at: 0, w); feed(l2: 0, r2: 0, left: 90, at: 0.1, w)
        XCTAssertEqual(feed(l2: 0, r2: 0, left: 90, r3: true, at: 0.2, w).events, [])                  // R3: not the stick in use
        XCTAssertEqual(feed(l2: 0, r2: 0, left: 90, buttons: [.l3], at: 0.3, w).events, [.fired(.copy), .closed])
        wheel = SkillWheel()
        feed(at: 1, w); feed(l2: 0, r2: 0, right: -90, at: 1.1, w)
        XCTAssertEqual(feed(l2: 0, r2: 0, right: -90, r3: true, at: 1.2, w).events, [.fired(.paste), .closed])
    }

    func testClickModeCircleCancelsAndFoldersOpenByClick() {
        let w = wheels { $0.confirm = .click }
        feed(at: 0, w); feed(l2: 0, r2: 0, right: -150, at: 0.1, w)
        XCTAssertEqual(feed(l2: 0, r2: 0, right: -150, at: 1.0, w).events, [])                         // no dwell in click mode
        XCTAssertEqual(feed(l2: 0, r2: 0, right: -150, buttons: [.cross], at: 1.1, w).events, [.entered(.downLeft)])
        XCTAssertEqual(feed(l2: 0, r2: 0, right: 30, at: 1.2, w).events, [.picked(.upRight)])
        XCTAssertEqual(feed(l2: 0, r2: 0, right: 30, buttons: [.circle], at: 1.3, w).events, [.closed])
        XCTAssertFalse(wheel.isOpen)
    }

    func testClickModeTimesOutOnlyOnceLetGoAndIdle() {
        let w = wheels { $0.confirm = .click; $0.timing.clickTimeout = 2 }
        feed(at: 0, w)
        XCTAssertEqual(feed(at: 5, w).events, [])                                                       // triggers held: no timeout
        XCTAssertEqual(feed(l2: 0, r2: 0, at: 6, w).events, [])                                         // let go at 6, last touched at 5
        XCTAssertEqual(feed(l2: 0, r2: 0, right: 90, at: 6.5, w).events, [.picked(.up)])                // moving counts as touching
        XCTAssertEqual(feed(l2: 0, r2: 0, at: 8.4, w).events, [.picked(nil)])
        XCTAssertEqual(feed(l2: 0, r2: 0, at: 8.6, w).events, [.closed])
    }

    // MARK: Confirm key (maintainer 2026-11-25: ✕ ran nothing in release mode and reached the mouse instead)

    func testReleaseModeConfirmKeyRunsTheHighlightAndNeverLeaks() {
        feed(at: 0); feed(right: 90, at: 0.1)
        let fired = feed(right: 90, buttons: [.cross], at: 0.2)                                         // triggers still held
        XCTAssertEqual(fired.events, [.fired(.copy), .closed]); XCTAssertFalse(fired.input.buttons.contains(.cross))
        XCTAssertEqual(SkillWheel.cue(for: fired.events[0], after: nil), "wheel-fire")
        XCTAssertFalse(feed(l2: 0, r2: 0, buttons: [.cross], at: 0.3).input.buttons.contains(.cross)) // closed, still held: hidden
        feed(l2: 0, r2: 0, at: 0.4)                                                                     // let go: nothing to send
        XCTAssertTrue(feed(l2: 0, r2: 0, buttons: [.cross], at: 0.5).input.buttons.contains(.cross))   // a new press is ✕ again
    }

    func testConfirmKeyWithNothingHighlightedDoesNothing() {
        feed(at: 0)
        let press = feed(buttons: [.cross], at: 0.1)
        XCTAssertEqual(press.events, []); XCTAssertTrue(wheel.isOpen); XCTAssertFalse(press.input.buttons.contains(.cross))
        XCTAssertEqual(feed(right: 90, buttons: [.cross], at: 0.2).events, [.picked(.up)])             // held, not a new press
        XCTAssertEqual(feed(l2: 0.3, right: 90, at: 0.3).events, [.fired(.copy), .closed])             // the trigger still runs it
    }

    func testReleaseModeCancelKeyClosesAndOtherButtonsPass() {
        feed(at: 0); feed(right: 90, at: 0.1)
        let other = feed(right: 90, buttons: [.square], at: 0.2)
        XCTAssertTrue(other.input.buttons.contains(.square)); XCTAssertEqual(other.events, [])
        let cancel = feed(right: 90, buttons: [.square, .circle], at: 0.3)
        XCTAssertEqual(cancel.events, [.closed]); XCTAssertFalse(cancel.input.buttons.contains(.circle))
        XCTAssertEqual(SkillWheel.cue(for: .closed, after: nil), "wheel-cancel")
        XCTAssertFalse(feed(l2: 0, r2: 0, buttons: [.circle], at: 0.4).input.buttons.contains(.circle))
    }

    func testReleaseModeConfirmKeyOpensAFolderLikeClickMode() {
        feed(at: 0); feed(right: -150, at: 0.1)
        XCTAssertEqual(feed(right: -150, buttons: [.cross], at: 0.15).events, [.entered(.downLeft)])  // before the dwell
        XCTAssertEqual(feed(right: 30, at: 0.2).events, [.picked(.upRight)])
        XCTAssertEqual(feed(right: 30, buttons: [.cross], at: 0.3).events, [.fired(.cut), .closed])
    }

    func testTheConfirmKeyIsTheWheels() {
        let square = wheels { $0.confirmKey = .square }
        feed(at: 0, square); feed(right: 90, at: 0.1, square)
        let cross = feed(right: 90, buttons: [.cross], at: 0.2, square)
        XCTAssertEqual(cross.events, []); XCTAssertTrue(cross.input.buttons.contains(.cross))          // ✕ is just ✕ now
        XCTAssertEqual(feed(right: 90, buttons: [.square], at: 0.3, square).events, [.fired(.copy), .closed])

        // ○ confirms: ✕ cancels instead.
        wheel = SkillWheel()
        let circle = wheels { $0.confirmKey = .circle; $0.confirm = .click }
        feed(at: 1, circle); feed(l2: 0, r2: 0, right: 90, at: 1.1, circle)
        XCTAssertEqual(feed(l2: 0, r2: 0, right: 90, buttons: [.circle], at: 1.2, circle).events, [.fired(.copy), .closed])
        wheel = SkillWheel()
        feed(at: 2, circle); feed(l2: 0, r2: 0, right: 90, at: 2.1, circle)
        XCTAssertEqual(feed(l2: 0, r2: 0, right: 90, buttons: [.cross], at: 2.2, circle).events, [.closed])
    }

    // MARK: Places and timing

    func testFourSixAndEightPlacesSplitTheCircleEvenly() {
        XCTAssertEqual(Slot.layout(4).map { $0.angle(in: 4) }, [90, 0, -90, 180])
        XCTAssertEqual(Slot.layout(6).map { $0.angle(in: 6) }, [90, 30, -30, -90, -150, 150])
        XCTAssertEqual(Slot.layout(8).map { $0.angle(in: 8) }, [90, 45, 0, -45, -90, -135, 180, 135])
        let eight: [Slot: SkillWheel.Cell] = Dictionary(uniqueKeysWithValues: Slot.layout(8).map { ($0, .init(symbol: "star", name: $0.rawValue, content: .action(.copy))) })
        var w = Configuration.Wheels(main: eight); w.specs["main"]!.slots = 8
        feed(at: 0, w)
        XCTAssertEqual(feed(right: 50, at: 0.1, w).events, [.picked(.upRight)])
        XCTAssertEqual(feed(right: 10, at: 0.2, w).events, [.picked(.right)])
        XCTAssertEqual(feed(right: -170, at: 0.3, w).events, [.picked(.left)])
        var four = Configuration.Wheels(main: [.right: .init(symbol: "star", name: "r", content: .action(.copy))]); four.specs["main"]!.slots = 4
        wheel = SkillWheel(); feed(at: 1, four)
        XCTAssertEqual(feed(right: 40, at: 1.1, four).events, [.picked(.right)])
    }

    /// B5 (issue #14): the frame that opens the wheel already carries its own number of places. The panel draws from
    /// that `.opened`; it showed 6 of 8 until the stick moved, because the settings were only read on the next frame.
    func testTheWheelHasItsPlacesTheMomentItOpens() {
        let eight: [Slot: SkillWheel.Cell] = Dictionary(uniqueKeysWithValues: Slot.layout(8).map { ($0, .init(symbol: "star", name: $0.rawValue, content: .action(.copy))) })
        var w = Configuration.Wheels(main: eight); w.specs["main"]!.slots = 8
        w.specs["media"] = Spec(cells: [.down: .init(symbol: "play", name: "播放", content: .action(.media_play))])
        // By the triggers: the very frame that opens it.
        XCTAssertEqual(feed(at: 0, w).events, [.opened]); XCTAssertEqual(wheel.spec.slots, 8)
        feed(l2: 0, at: 0.1, w)
        // By name: a six-place wheel after it, then the eight-place one again, each right at `.opened`.
        XCTAssertEqual(wheel.open("media", wheels: w, at: 1), [.opened]); XCTAssertEqual(wheel.spec.slots, 6)
        _ = wheel.cancel()
        XCTAssertEqual(wheel.open("main", wheels: w, at: 2), [.opened]); XCTAssertEqual(wheel.spec.slots, 8)
    }

    func testTimingComesFromTheWheel() {
        let w = wheels { $0.timing.pickAt = 0.8; $0.timing.folderAfter = 1 }
        feed(at: 0, w)
        XCTAssertEqual(feed(right: 90, rightLength: 0.7, at: 0.1, w).events, [])
        XCTAssertEqual(feed(right: -150, at: 0.2, w).events, [.picked(.downLeft)])
        XCTAssertEqual(feed(right: -150, at: 1.1, w).events, [])
        XCTAssertEqual(feed(right: -150, at: 1.25, w).events, [.entered(.downLeft)])
    }

    func testThreeLevels() {
        let inner: [Slot: SkillWheel.Cell] = [.up: .init(symbol: "folder", name: "内", content: .folder([.down: .init(symbol: "circle-check", name: "剪切", content: .action(.cut))]))]
        var w = Configuration.Wheels(main: [.up: .init(symbol: "folder", name: "外", content: .folder(inner))]); w.specs["main"]!.depth = 3
        feed(at: 0, w); feed(right: 90, at: 0.1, w); feed(right: 90, at: 0.5, w)
        XCTAssertEqual(wheel.folders, [.up])
        feed(right: 90, at: 0.6, w)
        XCTAssertEqual(feed(right: 90, at: 1.0, w).events, [.entered(.up)]); XCTAssertEqual(wheel.folders, [.up, .up])
        feed(right: -90, at: 1.1, w)
        XCTAssertEqual(feed(l2: 0, right: -90, at: 1.2, w).events, [.fired(.cut), .closed])
    }

    // MARK: Several wheels

    func testTheTriggersOpenTheWheelSetToThemAndAnyOtherOpensByName() {
        var w = wheels { $0.open = .gesture }
        w.specs["edit"] = Spec(open: .triggers, cells: [.up: .init(symbol: "scissors", name: "剪切", content: .action(.cut))])
        w.specs["media"] = Spec(cells: [.down: .init(symbol: "play", name: "播放", content: .action(.media_play))])
        XCTAssertEqual(w.opener, "edit")
        XCTAssertEqual(feed(at: 0, w).events, [.opened]); XCTAssertEqual(wheel.wheel, "edit")
        feed(right: 90, at: 0.1, w)
        XCTAssertEqual(feed(l2: 0, right: 90, at: 0.2, w).events, [.fired(.cut), .closed])
        // By name (CFG-INPUT's `system_wheel:media`), with its own droplets.
        wheel = SkillWheel()
        XCTAssertEqual(wheel.open("media", wheels: w, at: 1), [.opened])
        feed(l2: 1, r2: 1, right: -90, at: 1.1, w)
        XCTAssertEqual(feed(l2: 0, right: -90, at: 1.2, w).events, [.fired(.media_play), .closed])
    }

    // MARK: Events

    func testEveryMomentHasItsEvent() {
        let cue = SkillWheel.cue
        XCTAssertEqual(cue(.opened, nil), "wheel-open")
        XCTAssertEqual(cue(.picked(.up), .opened), "wheel-pick")
        XCTAssertNil(cue(.picked(nil), .opened))
        XCTAssertEqual(cue(.entered(.up), nil), "wheel-folder")
        XCTAssertEqual(cue(.left, nil), "wheel-back")
        XCTAssertEqual(cue(.fired(.copy), nil), "wheel-fire")
        XCTAssertNil(cue(.closed, .fired(.copy)))
        XCTAssertEqual(cue(.closed, .picked(.up)), "wheel-cancel")
        for name in ["wheel-open", "wheel-pick", "wheel-folder", "wheel-back", "wheel-fire", "wheel-cancel"] {
            let event = Names.table.events[name]
            XCTAssertNotNil(event, name)
            XCTAssertNotNil(event.flatMap { Names.table.cues[$0.cue] }, name)
        }
        // Pick and folder keep the shipped tick.
        XCTAssertEqual(Names.table.events["wheel-pick"]?.cue, "tick"); XCTAssertEqual(Names.table.events["wheel-folder"]?.cue, "tick")
        XCTAssertTrue(Names.table.triggerUses.contains { $0.name == "wheel-approach" })
    }

    // MARK: Defaults

    func testDefaultsAreTheShippedWheel() {
        let main = Configuration.builtIn.wheels.spec("main")!
        XCTAssertEqual(main.open, .triggers); XCTAssertEqual(main.confirm, .release); XCTAssertEqual(main.sticks, .both)
        XCTAssertEqual(main.slots, 6); XCTAssertEqual(main.depth, 2)
        XCTAssertEqual([main.timing.pickAt, main.timing.noneUnder, main.timing.folderAfter, main.timing.backAfter],
                       [SkillWheel.pickAt, SkillWheel.noneUnder, SkillWheel.folderAfter, SkillWheel.backAfter])
        XCTAssertEqual(main.look, .init())
        XCTAssertEqual(Array(Configuration.builtIn.wheels.specs.keys), ["main"])
        XCTAssertNil(Configuration.builtIn.object(differencesOnly: true)["wheels"])   // untouched: no new bytes
    }
}
