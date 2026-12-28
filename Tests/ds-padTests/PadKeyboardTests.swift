import CoreGraphics
import XCTest
@testable import DSConfig
@testable import DSTesting
@testable import ds_pad

/// 中/英 through this system's input sources. Tests of the rest are in DSRuntimeTests.
final class PadKeyboardTests: XCTestCase {
    func testLangPressesTheSystemsPreviousSourceShortcut() {
        let on: [String: Any] = ["60": ["enabled": 1, "value": ["parameters": [32, 49, 262144], "type": "standard"]]]
        XCTAssertEqual(PadInputSources.previousSourceKeys(on), [59, 49], "⌃Space")
        let other: [String: Any] = ["60": ["enabled": true, "value": ["parameters": [65535, 49, 0x100000 | 0x80000]]]]
        XCTAssertEqual(PadInputSources.previousSourceKeys(other), [58, 55, 49], "⌥⌘Space")
        let off: [String: Any] = ["60": ["enabled": 0, "value": ["parameters": [32, 49, 262144]]]]
        XCTAssertNil(PadInputSources.previousSourceKeys(off), "turned off: the Text Input Sources instead")
        XCTAssertNil(PadInputSources.previousSourceKeys(nil))
    }
    func testLangGoesToAChineseInputMethodAndBack() {
        let sources = [(id: "com.apple.keylayout.ABC", method: false, chinese: false),
                       (id: "com.apple.inputmethod.Kotoeri.Japanese", method: true, chinese: false),
                       (id: "com.apple.inputmethod.SCIM.ITABC", method: true, chinese: true)]
        XCTAssertEqual(PadInputSources.next(from: (false, "com.apple.keylayout.ABC"), among: sources), "com.apple.inputmethod.SCIM.ITABC")
        XCTAssertEqual(PadInputSources.next(from: (true, "com.apple.inputmethod.SCIM.ITABC"), among: sources), "com.apple.keylayout.ABC")
        XCTAssertNil(PadInputSources.next(from: (false, "com.apple.keylayout.ABC"), among: [sources[0]]), "nothing to switch to")
    }
}
