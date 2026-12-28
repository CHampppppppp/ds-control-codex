// GO-1: the controller and the Agent share one input layer (`Desktop`, `KeyboardOutput`). Every event is signed with
// its sender, a move can go to a point, the Agent's moves never hand the controller over, and pick builds no events
// of its own.
import AppKit
import CoreGraphics
import XCTest
@testable import ds_pad

final class DesktopSenderTests: XCTestCase {
    private var posted: [CGEvent] = []
    private var warps: [CGPoint] = []
    private var crossings = 0

    override func setUp() {
        super.setUp()
        let post = Desktop.postEvent, warp = Desktop.warp, cursor = Desktop.cursor, crossed = Desktop.handoffCrossed
        let dry = Desktop.dryRun, allowed = Desktop.outputAllowed, agentAllowed = Desktop.agentOutputAllowed
        let mode = PickInput.scrollMode
        posted = []; warps = []; crossings = 0
        Desktop.postEvent = { [unowned self] in posted.append($0) }
        Desktop.warp = { [unowned self] in warps.append($0) }
        Desktop.cursor = { CGPoint(x: 100, y: 100) }
        Desktop.handoffCrossed = { [unowned self] _, _, _ in crossings += 1; return true }
        Desktop.dryRun = false
        Desktop.outputAllowed = { true }
        Desktop.agentOutputAllowed = { true }
        Desktop.resetAgentPostsForTests()
        addTeardownBlock {
            Desktop.releaseMouseButtons()
            Desktop.postEvent = post; Desktop.warp = warp; Desktop.cursor = cursor; Desktop.handoffCrossed = crossed
            Desktop.dryRun = dry; Desktop.outputAllowed = allowed; Desktop.agentOutputAllowed = agentAllowed
            PickInput.scrollMode = mode
            Desktop.resetAgentPostsForTests()
        }
    }

    // MARK: Signature

    func testEveryEventCarriesItsSender() throws {
        Desktop.mouseButton(.left, down: true)
        Desktop.mouseButton(.left, down: false)
        Desktop.moveCursor(dx: 3, dy: 0, handoff: false)
        XCTAssertEqual(posted.count, 3)
        XCTAssertTrue(posted.allSatisfy { Desktop.sender(of: $0) == .controller }, "the sticks and buttons are the person's")

        posted = []
        PickInput.click(at: CGPoint(x: 200, y: 150), right: false)
        PickInput.escape()
        PickInput.type("hi")
        PickInput.scroll(dx: 0, dy: 120, at: CGPoint(x: 5, y: 5))
        XCTAssertFalse(posted.isEmpty)
        XCTAssertTrue(posted.allSatisfy { Desktop.sender(of: $0) == .agent }, "every Agent event")
        XCTAssertEqual(Desktop.Sender.agent.rawValue, 0x4453_5049, "pick's old mark, unchanged")
    }

    func testThePersonsControllerEventsCountAsThePersonAndTheAgentsDoNot() throws {
        func event(_ sender: Desktop.Sender?) throws -> NSEvent {
            let cg = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                           mouseCursorPosition: CGPoint(x: 5, y: 5), mouseButton: .left))
            if let sender { Desktop.sign(cg, sender) }
            return try XCTUnwrap(NSEvent(cgEvent: cg))
        }
        XCTAssertTrue(PickPersonInput.isPerson(try event(.controller)), "the stick is the person's hand")
        XCTAssertTrue(PickPersonInput.isPerson(try event(nil)), "the trackpad")
        XCTAssertFalse(PickPersonInput.isPerson(try event(.agent)))
        // An Agent click leaves its mark in time too, for an event whose signature was lost.
        PickInput.click(at: CGPoint(x: 1, y: 1), right: false)
        XCTAssertFalse(PickPersonInput.isPerson(try event(nil)), "a click the Agent just sent")
    }

    // MARK: Absolute move

    func testAMoveToAPointIsOneRelativeStepFromTheCursor() throws {
        Desktop.moveCursor(to: CGPoint(x: 130, y: 80), as: .agent)
        let move = try XCTUnwrap(posted.first)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(move.type, .mouseMoved)
        XCTAssertEqual(move.location, CGPoint(x: 130, y: 80))
        XCTAssertEqual(move.getIntegerValueField(.mouseEventDeltaX), 30)
        XCTAssertEqual(move.getIntegerValueField(.mouseEventDeltaY), -20)
    }

    func testAMoveWithTheLeftButtonHeldDrags() throws {
        Desktop.mouseButton(.left, down: true, at: CGPoint(x: 100, y: 100), as: .agent)
        Desktop.moveCursor(to: CGPoint(x: 110, y: 100), as: .agent)
        Desktop.mouseButton(.left, down: false, at: CGPoint(x: 110, y: 100), as: .agent)
        XCTAssertEqual(posted.map(\.type), [.leftMouseDown, .leftMouseDragged, .leftMouseUp], "press, a step, release: a drag")
        XCTAssertTrue(Desktop.mouseReady)
    }

    // MARK: No handoff

    func testAnAgentMoveNeverHandsTheControllerOver() {
        Desktop.moveCursor(dx: 50, dy: 0, as: .agent)
        Desktop.moveCursor(to: CGPoint(x: 400, y: 100), as: .agent)
        PickInput.click(at: CGPoint(x: 300, y: 100), right: false)
        XCTAssertEqual(crossings, 0, "the edge is not even asked")
        XCTAssertEqual(posted.filter { $0.type == .mouseMoved }.count, 3)

        posted = []
        Desktop.moveCursor(dx: 50, dy: 0)
        XCTAssertEqual(crossings, 1, "the stick's push still can")
        XCTAssertTrue(posted.isEmpty, "crossed over: no local step")
    }

    // MARK: Pick through Desktop

    func testAClickGoesThereAndTheCursorComesBackWithoutAMove() throws {
        PickInput.click(at: CGPoint(x: 200, y: 150), right: false)
        XCTAssertEqual(posted.map(\.type), [.mouseMoved, .leftMouseDown, .leftMouseUp])
        XCTAssertTrue(posted.allSatisfy { $0.location == CGPoint(x: 200, y: 150) })
        XCTAssertEqual(posted[1].getIntegerValueField(.mouseEventClickState), 1, "a single click")
        XCTAssertEqual(warps, [CGPoint(x: 100, y: 100)])

        posted = []
        PickInput.click(at: CGPoint(x: 200, y: 150), right: true)
        XCTAssertEqual(posted.map(\.type), [.mouseMoved, .rightMouseDown, .rightMouseUp])
        XCTAssertTrue(Desktop.mouseReady)
    }

    func testTwoQuickAgentClicksStayTwoSingleClicks() {
        PickInput.click(at: CGPoint(x: 200, y: 150), right: false)
        PickInput.click(at: CGPoint(x: 200, y: 150), right: false)
        let downs = posted.filter { $0.type == .leftMouseDown }
        XCTAssertEqual(downs.map { $0.getIntegerValueField(.mouseEventClickState) }, [1, 1])
    }

    func testAScrollAtAPointBothWays() throws {
        PickInput.scrollMode = .atLocation
        PickInput.scroll(dx: 10, dy: 120, at: CGPoint(x: 40, y: 50))
        let scroll = try XCTUnwrap(posted.first)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(scroll.type, .scrollWheel)
        XCTAssertEqual(scroll.location, CGPoint(x: 40, y: 50))
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -120, "+dy shows further down")
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), -10)
        XCTAssertTrue(warps.isEmpty)

        posted = []
        PickInput.scrollMode = .warpCursor
        PickInput.scroll(dx: 0, dy: 120, at: CGPoint(x: 40, y: 50))
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(warps, [CGPoint(x: 40, y: 50), CGPoint(x: 100, y: 100)], "there for the scroll, and back")
    }

    func testEscapeAndTextGoThroughTheAgentsKeyboard() throws {
        PickInput.escape()
        XCTAssertEqual(posted.map(\.type), [.keyDown, .keyUp])
        XCTAssertEqual(posted[0].getIntegerValueField(.keyboardEventKeycode), 53)

        posted = []
        PickInput.enterText("a\nb", mode: .insert, collapseSelection: false)
        let downs = posted.filter { $0.type == .keyDown }
        XCTAssertEqual(downs.count, 3, "a, Option+Return, b")
        XCTAssertEqual(downs[1].getIntegerValueField(.keyboardEventKeycode), 36)
        XCTAssertTrue(downs[1].flags.contains(.maskAlternate))

        posted = []
        PickInput.type(String(repeating: "x", count: 600))
        XCTAssertEqual(posted.count, 60, "longer than a controller symbol may be: 30 chunks, down and up")
    }

    // MARK: The gate

    func testEachSenderHasItsOwnGateAndReleasesAlwaysGoThrough() {
        Desktop.outputAllowed = { false }
        PickInput.click(at: CGPoint(x: 200, y: 150), right: false)
        XCTAssertEqual(posted.count, 3, "pick decided already (CONTROLLER_AWAY): the session gate is the controller's")
        posted = []
        XCTAssertFalse(Desktop.mouseButton(.left, down: true))
        XCTAssertTrue(posted.isEmpty, "the controller's press is held back")

        Desktop.outputAllowed = { true }
        Desktop.releaseMouseButtons()
        posted = []
        Desktop.agentOutputAllowed = { false }
        PickInput.click(at: CGPoint(x: 200, y: 150), right: false)
        XCTAssertEqual(posted.map(\.type), [.leftMouseUp], "closed: only the release, so nothing stays pressed")
    }
}
