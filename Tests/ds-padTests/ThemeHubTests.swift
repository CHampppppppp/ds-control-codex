import XCTest
@testable import ds_pad
import DSConfig

/// The times of the native windows. Tests of the rest are in DSRuntimeTests.
final class ThemeHubTests: XCTestCase {
    func testNativeTimesComeFromTheScale() {
        XCTAssertEqual(ThemeMotion.page, 0.3, accuracy: 1e-9)
        XCTAssertEqual(ThemeMotion.focus, 0.1, accuracy: 1e-9)
    }
}
