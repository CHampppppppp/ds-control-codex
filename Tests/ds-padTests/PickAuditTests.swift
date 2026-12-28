import CoreGraphics
import DSConfig
import XCTest
@testable import DSTesting
@testable import ds_pad

/// Told apart by the event itself. The rest of the audit's guards are in PickCoreTests.
final class PickAuditTests: XCTestCase {
    /// F31 (now event-driven): our own posted events never count as the person; the person's click counts even right
    /// after we posted a key press.
    func testOurOwnPostedEventsDoNotCountAsThePerson() throws {
        Desktop.resetAgentPostsForTests()
        defer { Desktop.resetAgentPostsForTests() }
        func mouse(_ type: CGEventType, tagged: Bool) throws -> NSEvent {
            let cg = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 5, y: 5), mouseButton: .left))
            if tagged { Desktop.sign(cg, .agent) }
            return try XCTUnwrap(NSEvent(cgEvent: cg))
        }
        XCTAssertFalse(PickPersonInput.isPerson(try mouse(.leftMouseDown, tagged: true)), "tagged: ours")
        XCTAssertTrue(PickPersonInput.isPerson(try mouse(.leftMouseDown, tagged: false)), "the person's click")
        Desktop.recordAgentPost(.keyDown)
        XCTAssertTrue(PickPersonInput.isPerson(try mouse(.leftMouseDown, tagged: false)), "our key press does not hide the click")
        Desktop.recordAgentPost(.mouseMoved)
        XCTAssertFalse(PickPersonInput.isPerson(try mouse(.mouseMoved, tagged: false)), "a move we just posted, tag lost: ours")
    }
}
