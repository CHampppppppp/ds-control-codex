import XCTest
@testable import ds_pad

/// Which applications on this Mac are Chromium inside (moved out of PickControlTests, which run on every system).
final class PickLiveTests: XCTestCase {
    func testOnlyChromiumBundlesAreChromium() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(getpid())-\(Int.random(in: 0..<1_000_000))")
        defer { try? FileManager.default.removeItem(at: root) }
        func app(_ name: String, _ paths: [String]) throws -> URL {
            let url = root.appendingPathComponent(name + ".app")
            for path in paths { try FileManager.default.createDirectory(at: url.appendingPathComponent(path), withIntermediateDirectories: true) }
            return url
        }
        XCTAssertTrue(PickLive.isChromium(bundle: try app("Cursor", ["Contents/Frameworks/Electron Framework.framework"])))
        XCTAssertTrue(PickLive.isChromium(bundle: try app("Lark", ["Contents/Frameworks/Lark Framework.framework/Versions/Current/Helpers/Lark Helper (GPU).app"])))
        XCTAssertFalse(PickLive.isChromium(bundle: try app("WeChat", ["Contents/Frameworks/Sparkle.framework"])))
        XCTAssertFalse(PickLive.isChromium(bundle: try app("Finder", ["Contents/MacOS"])))
    }
}
