import XCTest
@testable import ds_pad

/// The names of what is held, from this system's flags. The run itself is in PickCoreTests.
final class GoRunTests: XCTestCase {
    func testStatusLineSaysFrontFocusAndHeld() {
        XCTAssertEqual(PickHeldInputs.names(flags: [.maskCommand, .maskShift], mouse: 1), ["cmd", "shift", "mouse-left"])
    }
}
