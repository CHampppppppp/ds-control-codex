import XCTest
@testable import DSTesting
@testable import ds_pad

/// The icons of this system's apps. Tests of the rest are in DSRuntimeTests.
final class WheelConfigurationTests: XCTestCase {
    /// X1 (issue #12): a droplet that opens an App can show the App's own icon: saved once as a PNG asset the
    /// configuration accepts, used again the next time; a website or a missing App has none.
    func testAnAppsOwnIconBecomesADropletPicture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wheel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = Assets.shared; Assets.shared = Assets(root: root); defer { Assets.shared = saved }
        let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        WheelImages.app = WheelImages.onThisMac; let find = WheelImages.application; defer { WheelImages.application = find }
        WheelImages.application = { $0 == "com.apple.finder" ? finder : nil }
        let path = try XCTUnwrap(try WheelImages.appIcon("com.apple.finder", into: Assets.shared))
        XCTAssertEqual(path, "assets/wheel/app-com-apple-finder.png")
        let bytes = try Data(contentsOf: root.appendingPathComponent(path))
        XCTAssertEqual(Array(bytes.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "a PNG")
        XCTAssertLessThanOrEqual(bytes.count, Assets.imageBytes)
        XCTAssertEqual(try WheelImages.appIcon("com.apple.finder", into: Assets.shared), path, "the same App's icon is used again")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("assets/wheel").path), ["app-com-apple-finder.png"])
        XCTAssertNil(try WheelImages.appIcon("www.example.com", into: Assets.shared))
        let config = ConfigFixture.value(#""wheel":{"up":{"image":"assets/wheel/app-com-apple-finder.png","name":"访达","action":"copy"}}"#)
        XCTAssertEqual(config.wheel[.up]?.image, path)
        // The real lookup: a path to an .app is one; a website or a URL is not.
        WheelImages.application = find
        XCTAssertEqual(WheelImages.application(finder.path), finder)
        XCTAssertNil(WheelImages.application("https://example.com"))
        XCTAssertNil(WheelImages.application("/tmp"))
    }
}
