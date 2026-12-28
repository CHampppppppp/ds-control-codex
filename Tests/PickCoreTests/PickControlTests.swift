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

/// PICK-PAD 证据: the main-thread side over a fake AX source — no redraw for an unchanged read, the fallback cue, □
/// moving the selection onto the menu's items, the scroll edge, what may be picked.
final class PickControlTests: XCTestCase {
    var source: PickFakeSource!, canvas: PickFakeCanvas!, control: PickControl!
    var cues: [WebCue] = [], logs: [String] = [], drops = 0, escapes = 0
    var scrolls: [(Double, Double, CGPoint)] = []
    var later: [(Double, () -> Void)] = []

    /// Three buttons in a row and one below the first.
    let row = [CGRect(x: 100, y: 100, width: 80, height: 30), CGRect(x: 300, y: 100, width: 80, height: 30),
               CGRect(x: 500, y: 100, width: 80, height: 30), CGRect(x: 100, y: 300, width: 80, height: 30)]

    override func setUp() {
        source = PickFakeSource(); canvas = PickFakeCanvas(); control = PickControl()
        control.source = source
        control.overlay = PickOverlay(canvas: canvas)
        control.onMain = { $0() }
        control.after = { [weak self] delay, work in self?.later.append((delay, work)) }
        control.play = { [weak self] cue, _ in self?.cues.append(cue) }
        control.log = { [weak self] in self?.logs.append($0) }
        control.highlight = { "#4b6bfb" }
        control.swapConfirm = { false }
        control.screens = { [CGRect(x: 0, y: 0, width: 1000, height: 800)] }
        control.scroll = { [weak self] in self?.scrolls.append(($0, $1, $2)) }
        control.escape = { [weak self] in self?.escapes += 1 }
        control.drop = { [weak self] in self?.drops += 1 }
        control.ownPid = 1
        control.isBrowser = { $0 == "com.google.Chrome" }
        source.pickable[42] = true
        control.frontChanged(pid: 42, bundle: "com.example.app")
    }

    private func runLater() { let due = later; later = []; for (_, work) in due { work() } }

    @discardableResult private func open(_ rects: [CGRect]? = nil) -> PickSnapshot {
        let snapshot = pickSnapshot(rects ?? row)
        source.openAnswer = snapshot
        control.perform([.open])
        return snapshot
    }

    func testOpeningSelectsTheElementNearestTheTopLeftThirdAndShowsTheHighlight() {
        open()
        XCTAssertTrue(control.isOpen)
        XCTAssertEqual(control.selected, 1, "(333, 267) is nearest the second button")
        XCTAssertEqual(cues, [.open])
        XCTAssertEqual(canvas.layouts.count, 1); XCTAssertEqual(canvas.visible, [true])
        XCTAssertEqual(canvas.bars.last??.label, "item 1")
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs[0].contains("元素 4"), logs[0])
        XCTAssertFalse(logs[0].contains("item"), "the diagnostics line names no element (nor what a field holds)")
    }

    func testNothingToPickIsDeniedAndTheLayerDropped() {
        source.openAnswer = pickSnapshot([])
        control.perform([.open])
        XCTAssertEqual(cues, [.deny]); XCTAssertEqual(drops, 1); XCTAssertFalse(control.isOpen)
        source.openAnswer = nil
        control.perform([.open])
        XCTAssertEqual(cues, [.deny, .deny]); XCTAssertEqual(drops, 2)
    }

    func testMovesFollowTheSharedRulesAndAWallIsFelt() {
        open()
        control.perform([.move(.right)])
        XCTAssertEqual(control.selected, 2)
        control.perform([.move(.right)])
        XCTAssertEqual(control.selected, 2)
        XCTAssertEqual(cues, [.open, .select, .wall])
        control.perform([.move(.left)]); control.perform([.move(.left)]); control.perform([.move(.down)])
        XCTAssertEqual(control.selected, 3)
    }

    /// 证据: no redraw when the snapshot is unchanged — the same read again lays out nothing and moves nothing.
    func testAnUnchangedReadDrawsNothingAgain() {
        open()
        let layouts = canvas.layouts.count, rings = canvas.rings.count
        for generation in 2...5 { source.onRefresh(pickSnapshot(row, generation: generation)) }
        XCTAssertEqual(canvas.layouts.count, layouts)
        XCTAssertEqual(canvas.rings.count, rings)
        XCTAssertTrue(canvas.toggles.isEmpty)
        XCTAssertEqual(canvas.visible, [true], "shown once, never hidden and shown again")
        control.perform([.move(.right)])
        XCTAssertEqual(canvas.layouts.count, layouts, "a selection move lays out no dots")
        XCTAssertEqual(canvas.toggles.map(\.0), [1, 2], "it shows one dot and hides another")
        XCTAssertEqual(canvas.rings.count, rings + 1)
    }

    func testAReadWhereTheSelectedElementIsGoneSnapsToTheNearestWithTheSnapCue() {
        open()
        control.perform([.move(.right)])   // the third button (identity 3)
        var moved = row
        moved.remove(at: 2)
        source.onRefresh(pickSnapshot(moved, identities: [1, 2, 4], generation: 2))
        XCTAssertEqual(control.selected, 1, "nearest where it was")
        XCTAssertEqual(cues.last, .snap)
        source.onRefresh(pickSnapshot(moved.map { $0.offsetBy(dx: 5, dy: 0) }, identities: [1, 2, 4], generation: 3))
        XCTAssertEqual(control.selected, 1, "the same AX object, moved: stays selected, no cue")
        XCTAssertEqual(cues.filter { $0 == .snap }.count, 1)
    }

    /// 证据: the fallback cue — the AX action failed, a click did it: the dull tap, then what happened.
    func testAFallbackClickIsFeltBeforeTheActivateCue() {
        open()
        source.activateAnswer = .init(done: .pressed, fallback: true)
        control.perform([.activate(newTab: false), .close])
        XCTAssertEqual(source.activated, [2])
        XCTAssertEqual(cues, [.open, .fallback], "no close cue: the click ends it")
        XCTAssertEqual(later.first?.0, control.timing.fallbackLead)
        runLater()
        XCTAssertEqual(cues, [.open, .fallback, .activate])
        XCTAssertFalse(control.isOpen)

        cues = []
        open()
        source.activateAnswer = .init(done: .focused)
        control.perform([.activate(newTab: false), .close])
        XCTAssertEqual(cues, [.open, .focus])
    }

    /// 证据: □ switches the selection to the menu's items; ○ / △ there close only the menu and bring the window's
    /// selection back.
    func testSquareMovesTheSelectionOntoTheMenuItemsAndEscBringsTheWindowBack() {
        open()
        control.perform([.move(.right)])   // identity 3
        let menu = pickSnapshot([CGRect(x: 520, y: 140, width: 200, height: 22), CGRect(x: 520, y: 162, width: 200, height: 22)],
                                identities: [10, 11], window: CGRect(x: 520, y: 136, width: 200, height: 52), menu: true,
                                labels: ["Copy", "Paste"], generation: 2)
        source.menuAnswer = (.init(done: .menu), menu)
        control.perform([.menu])
        XCTAssertEqual(source.menus, [3])
        XCTAssertTrue(control.inMenu); XCTAssertEqual(control.surface, .menu)
        XCTAssertEqual(control.selected, 0); XCTAssertEqual(control.snapshot?.elements.map(\.label), ["Copy", "Paste"])
        XCTAssertEqual(cues.last, .menu)
        XCTAssertEqual(canvas.bars.last??.hints.count, 2, "the bar says what ✕ and ○ do in a menu")
        control.perform([.move(.down)])
        XCTAssertEqual(control.selected, 1)
        control.perform([.menu])
        XCTAssertEqual(cues.last, .deny, "no menu in a menu")

        source.leaveAnswer = pickSnapshot(row, generation: 3)
        control.perform([.escape])
        XCTAssertEqual(escapes, 1); XCTAssertEqual(source.leftMenu, 1)
        XCTAssertFalse(control.inMenu); XCTAssertTrue(control.isOpen)
        XCTAssertEqual(control.selected, 2, "back on the element whose menu it was")
        XCTAssertEqual(cues.last, .close)
    }

    func testNoMenuWithinTheWaitIsDeniedAndTheSelectionStays() {
        open()
        source.menuAnswer = (.init(done: .menu, fallback: true), nil)
        control.perform([.menu])
        XCTAssertFalse(control.inMenu)
        XCTAssertEqual(control.selected, 1)
        XCTAssertEqual(cues, [.open, .deny])
    }

    func testPickingAMenuItemClosesWithoutEscButLeavingTheMenuOtherwiseSendsEsc() {
        open()
        source.menuAnswer = (.init(done: .menu), pickSnapshot([CGRect(x: 10, y: 10, width: 100, height: 20)], identities: [10], menu: true))
        control.perform([.menu])
        control.perform([.activate(newTab: false), .close])
        XCTAssertEqual(escapes, 0, "the item's press closes the menu")
        open(); control.perform([.menu])
        control.perform([.close])   // R3, PS, L1+R1, the session ending
        XCTAssertEqual(escapes, 1)
        XCTAssertEqual(cues.last, .close)
    }

    func testTriangleSendsEscAndCloses() {
        open()
        control.perform([.escape, .close])
        XCTAssertEqual(escapes, 1)
        XCTAssertEqual(cues, [.open, .activate], "Esc is the action: no close cue over it")
        XCTAssertFalse(control.isOpen)
    }

    func testScrollingGoesToTheSelectedElementWithDetents() {
        open()
        for _ in 0..<5 { control.perform([.scroll(dx: 0, dy: 40)]) }
        XCTAssertEqual(scrolls.count, 5)
        XCTAssertEqual(scrolls[0].2, CGPoint(x: 340, y: 115), "at the selected element's centre")
        XCTAssertEqual(cues.filter { $0 == .ratchet }.count, 1, "a click every 120 px (REMIND-WHEEL): 200 px is one")
    }

    /// Supervisor change 4: after the burst, one more read; the scroll bar at its end that way is the edge — once.
    func testTheEdgeIsFeltOnceAfterTheBurstFromTheScrollBar() {
        open()
        source.refreshAnswer = pickSnapshot(row, generation: 2)
        source.position = PickScroll(vertical: 0.5, horizontal: nil)
        control.perform([.scroll(dx: 0, dy: 60)])
        let reads = source.refreshes
        runLater()
        XCTAssertEqual(source.refreshes, reads + 1, "one explicit read after the burst")
        XCTAssertFalse(cues.contains(.edge))

        source.position = PickScroll(vertical: 1, horizontal: nil)
        control.perform([.scroll(dx: 0, dy: 60)]); runLater()
        XCTAssertEqual(cues.filter { $0 == .edge }.count, 1)
        for _ in 0..<6 { control.perform([.scroll(dx: 0, dy: 60)]) }
        runLater()
        XCTAssertEqual(cues.filter { $0 == .edge }.count, 1, "pushing on: no second edge")
        XCTAssertEqual(cues.filter { $0 == .ratchet }.count, 1, "and no clicks while nothing moves")

        source.position = PickScroll(vertical: 0.9, horizontal: nil)
        control.perform([.scroll(dx: 0, dy: -60)]); runLater()
        source.position = PickScroll(vertical: 0, horizontal: nil)
        control.perform([.scroll(dx: 0, dy: -60)]); runLater()
        XCTAssertEqual(cues.filter { $0 == .edge }.count, 2, "the other end, after moving away")
    }

    func testWithoutAScrollBarTheEdgeIsNothingMoving() {
        open()
        source.refreshAnswer = pickSnapshot(row.map { $0.offsetBy(dx: 0, dy: -40) }, generation: 2)
        control.perform([.scroll(dx: 0, dy: 40)]); runLater()
        XCTAssertFalse(cues.contains(.edge))
        source.refreshAnswer = pickSnapshot(row.map { $0.offsetBy(dx: 0, dy: -40) }, generation: 3)
        control.perform([.scroll(dx: 0, dy: 40)]); runLater()
        XCTAssertTrue(cues.contains(.edge))
    }

    func testABurstEndsOnlyWhenScrollingStops() {
        open()
        source.refreshAnswer = pickSnapshot(row, generation: 2)
        control.perform([.scroll(dx: 0, dy: 10)])
        control.perform([.scroll(dx: 0, dy: 10)])
        XCTAssertEqual(later.count, 2)
        XCTAssertTrue(later.allSatisfy { $0.0 == 0.15 })
        let reads = source.refreshes
        runLater()
        XCTAssertEqual(source.refreshes, reads + 1, "only the last scroll's timer reads")
    }

    // MARK: what may be picked

    /// 证据: DS Control in front, or no AX window: not pickable (so no L1 is held back).
    func testDSControlBrowsersAndWindowlessAppsAreNotPickable() {
        XCTAssertTrue(control.isPickable(42))
        control.frontChanged(pid: 1, bundle: "io.dscontrol.app")
        XCTAssertFalse(control.isPickable(1))
        XCTAssertEqual(source.watched.last, .some(nil))
        XCTAssertFalse(source.checked.contains(1), "DS Control is never asked")
        control.frontChanged(pid: 7, bundle: "com.google.Chrome")
        XCTAssertFalse(control.isPickable(7))
        XCTAssertFalse(source.checked.contains(7))
        control.frontChanged(pid: 8, bundle: "com.example.windowless")
        XCTAssertFalse(control.isPickable(8))
        XCTAssertEqual(source.watched.last, 8)
    }

    /// Supervisor change 6: an app that had no window becomes pickable when its window opens.
    func testTheFrontAppsWindowAppearingMakesItPickable() {
        control.frontChanged(pid: 8, bundle: "com.example.later")
        XCTAssertFalse(control.isPickable(8))
        source.pickable[8] = true
        source.onFrontChanged(8)
        XCTAssertTrue(control.isPickable(8))
        source.onFrontChanged(42)   // an app no longer in front
        XCTAssertFalse(control.isPickable(42))
    }

    func testAnotherAppComingToTheFrontEndsTheSession() {
        open()
        control.frontChanged(pid: 43, bundle: "com.example.other")
        XCTAssertFalse(control.isOpen); XCTAssertEqual(drops, 1); XCTAssertEqual(source.closed, 1)
        XCTAssertEqual(canvas.visible, [true, false])
    }

    func testTheWindowEmptyingClosesTheLayer() {
        open()
        source.onRefresh(pickSnapshot([], generation: 2))
        XCTAssertFalse(control.isOpen); XCTAssertEqual(drops, 1)
        XCTAssertEqual(cues.last, .close)
    }

    func testTheBarFollowsSwapConfirm() {
        open()
        // KEY-ICONS: the hints name roles; the keys drawn for them follow the swap.
        XCTAssertEqual(canvas.bars.last??.hints.map(\.role), [.confirm, .menu, .escape, .back])
        XCTAssertEqual((canvas.bars.last ?? nil).map { bar in bar.hints.flatMap(bar.keys) }, ["cross", "square", "triangle", "circle"])
        control.swapConfirm = { true }
        control.perform([.move(.right)])
        XCTAssertEqual((canvas.bars.last ?? nil).map { bar in bar.hints.flatMap(bar.keys) }, ["circle", "square", "triangle", "cross"])
    }

    /// 证据: cue registration — the two new cues are events and grain cues like the other web cues, and sound.
    func testTheNewCuesAreRegisteredAndSound() {
        let table = Names.table
        for cue in [WebCue.menu, .fallback] {
            XCTAssertEqual(table.events[cue.event]?.cue, cue.event)
            guard case .grains? = table.cues[cue.event]?.kind else { return XCTFail("\(cue.event) is not a grain cue") }
            XCTAssertNotNil(VoiceCoilHaptics.webGrains(cue, strength: 1, pan: 0))
        }
        let events = HapticEvents()
        var played = 0
        events.enabled = { true }; events.forwarding = { false }; events.feel = { ("wood", 0.8) }
        events.playCoils = { _, _ in played += 1; return true }
        XCTAssertTrue(events.emit(WebCue.menu.event, pan: 0.4))
        XCTAssertTrue(events.emit(WebCue.fallback.event, pan: -0.4))
        XCTAssertEqual(played, 2)
    }
}

/// PICK-PAD: the overlay only shows, hides and moves once its dots are laid out.
final class PickOverlayTests: XCTestCase {
    let rects = [PickRect(CGRect(x: 10, y: 10, width: 50, height: 20)), PickRect(CGRect(x: 100, y: 10, width: 50, height: 20))]

    func testShowingTheSameAgainDrawsNothing() {
        let canvas = PickFakeCanvas(), overlay = PickOverlay(canvas: canvas)
        overlay.show(rects, selected: 0, color: "#4b6bfb", bar: nil)
        overlay.show(rects, selected: 0, color: "#4b6bfb", bar: nil)
        XCTAssertEqual(overlay.dotLayouts, 1); XCTAssertEqual(overlay.ringMoves, 1)
        XCTAssertEqual(canvas.layouts.count, 1); XCTAssertEqual(canvas.rings.count, 1); XCTAssertEqual(canvas.visible, [true])
        overlay.show(rects, selected: 1, color: "#4b6bfb", bar: nil)
        XCTAssertEqual(overlay.dotLayouts, 1); XCTAssertEqual(overlay.ringMoves, 2)
        XCTAssertEqual(canvas.toggles.map { "\($0.0)\($0.1)" }, ["0false", "1true"])
        overlay.hide(); overlay.hide()
        XCTAssertEqual(canvas.visible, [true, false])
        overlay.show(rects, selected: 1, color: "#4b6bfb", bar: nil)
        XCTAssertEqual(overlay.dotLayouts, 1, "shown again: nothing laid out again")
        XCTAssertEqual(canvas.visible, [true, false, true])
    }

    func testNewGeometryOrColourLaysTheDotsOutAgain() {
        let canvas = PickFakeCanvas(), overlay = PickOverlay(canvas: canvas)
        overlay.show(rects, selected: 0, color: "#4b6bfb", bar: nil)
        overlay.show(rects.map { PickRect(CGRect(x: $0.left, y: $0.top + 30, width: $0.width, height: $0.height)) }, selected: 0, color: "#4b6bfb", bar: nil)
        overlay.show(rects, selected: 0, color: "#ffd166", bar: nil)
        XCTAssertEqual(overlay.dotLayouts, 3)
    }

    func testColours() {
        XCTAssertEqual(PickColor("#4b6bfb").red, 0x4b / 255, accuracy: 0.001)
        XCTAssertEqual(PickColor("nonsense"), PickColor("#4b6bfb"))
    }

    func testBubblePlacementStaysWithinScreenAroundEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let size = CGSize(width: 240, height: 64)

        // Plenty of room above -> placed above target
        let mid = PickBubble.place(size: size, around: CGRect(x: 500, y: 300, width: 80, height: 30), in: screen)
        XCTAssertLessThanOrEqual(mid.maxY, 300 - 12)
        XCTAssertTrue(screen.insetBy(dx: 12, dy: 12).contains(mid))

        // Near top-left corner -> flips below and clamps x >= 12
        let topLeft = PickBubble.place(size: size, around: CGRect(x: 4, y: 8, width: 60, height: 24), in: screen)
        XCTAssertGreaterThanOrEqual(topLeft.minY, 32 + 12)
        XCTAssertEqual(topLeft.minX, 12)
        XCTAssertTrue(screen.insetBy(dx: 12, dy: 12).contains(topLeft))

        // Tall column blocking top & bottom -> placed to the right or left within screen
        let tall = PickBubble.place(size: size, around: CGRect(x: 100, y: 20, width: 80, height: 760), in: screen)
        XCTAssertGreaterThanOrEqual(tall.minX, 180 + 12)
        XCTAssertTrue(screen.insetBy(dx: 12, dy: 12).contains(tall))
    }

    func testBubbleAndBannerIdempotenceAndCleanHide() {
        let canvas = PickFakeCanvas(), overlay = PickOverlay(canvas: canvas)
        let bubble = PickBubble(title: "Agent", text: "切到最近一条会话", target: rects[0])
        let banner = PickBanner(text: "Agent 想要介入", anchor: CGRect(x: 0, y: 0, width: 1000, height: 800))

        overlay.show(rects, selected: 0, color: "#4b6bfb", bar: nil, bubble: bubble, banner: .set(banner))
        overlay.show(rects, selected: 0, color: "#4b6bfb", bar: nil, bubble: bubble, banner: .set(banner))
        // Default `.keep` preserves an active queued banner when PickControl moves the highlight.
        overlay.show(rects, selected: 1, color: "#4b6bfb", bar: nil)
        XCTAssertEqual(canvas.bubbles.count, 2)
        XCTAssertEqual(canvas.banners.count, 1)
        XCTAssertEqual(canvas.banners.last ?? nil, banner)

        overlay.hide()
        XCTAssertEqual(canvas.bubbles.last ?? nil, nil)
        XCTAssertEqual(canvas.banners.last ?? nil, nil)
        XCTAssertEqual(canvas.visible, [true, false])

        // Banner-only mode (used while Chrome's own extension overlay is open)
        overlay.setBanner(banner)
        XCTAssertTrue(overlay.visible)
        overlay.setBanner(nil)
        XCTAssertFalse(overlay.visible)
    }
}
