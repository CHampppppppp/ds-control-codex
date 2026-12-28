import CoreGraphics
import XCTest
@testable import ds_pad

/// The live pointer is the one input layer (GO-1): every event signed `.agent`, the drag's moves are drag events, and an
/// Agent move never hands the controller to another Mac.
final class GoDragEventTests: XCTestCase {
    private var posted: [CGEvent] = []
    private var crossings = 0

    override func setUp() {
        super.setUp()
        let post = Desktop.postEvent, warp = Desktop.warp, cursor = Desktop.cursor, crossed = Desktop.handoffCrossed
        let dry = Desktop.dryRun, allowed = Desktop.outputAllowed, agentAllowed = Desktop.agentOutputAllowed
        posted = []; crossings = 0
        Desktop.postEvent = { [unowned self] in posted.append($0) }
        Desktop.warp = { _ in }
        Desktop.cursor = { CGPoint(x: 100, y: 100) }
        Desktop.handoffCrossed = { [unowned self] _, _, _ in crossings += 1; return true }
        Desktop.dryRun = false
        Desktop.outputAllowed = { true }
        Desktop.agentOutputAllowed = { true }
        addTeardownBlock {
            Desktop.releaseMouseButtons()
            Desktop.postEvent = post; Desktop.warp = warp; Desktop.cursor = cursor; Desktop.handoffCrossed = crossed
            Desktop.dryRun = dry; Desktop.outputAllowed = allowed; Desktop.agentOutputAllowed = agentAllowed
            Desktop.resetAgentPostsForTests()
        }
    }

    func testEveryDragEventIsTheAgentsThroughDesktop() {
        let live = PickDragPointer.live
        live.move(CGPoint(x: 150, y: 136))
        live.button(true, CGPoint(x: 150, y: 136))
        live.move(CGPoint(x: 200, y: 136))
        live.escape()
        live.move(CGPoint(x: 150, y: 136))
        live.button(false, CGPoint(x: 150, y: 136))
        XCTAssertTrue(posted.allSatisfy { Desktop.sender(of: $0) == .agent }, "signed as the Agent")
        XCTAssertEqual(posted.map(\.type), [.mouseMoved, .leftMouseDown, .leftMouseDragged, .keyDown, .keyUp, .leftMouseDragged, .leftMouseUp])
        XCTAssertEqual(posted.first(where: { $0.type == .keyDown })?.getIntegerValueField(.keyboardEventKeycode), 53, "Esc")
        XCTAssertEqual(crossings, 0, "an Agent move never hands the controller over")
        XCTAssertFalse(Desktop.leftHeld)
    }
}
