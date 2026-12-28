import CoreGraphics
import XCTest
@testable import ds_pad

extension XCTestCase {
    /// Keeps this test's keyboard and mouse events off the real desktop (`LiveEvents` refuses them under XCTest, and
    /// the test runner fails a test that reaches it) and puts the real senders back afterwards.
    func holdDesktopEvents() {
        let desktop = Desktop.postEvent, warp = Desktop.warp
        Desktop.postEvent = { _ in }; Desktop.warp = { _ in }
        addTeardownBlock { Desktop.postEvent = desktop; Desktop.warp = warp }
    }
}
