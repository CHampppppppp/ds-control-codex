import DSConfig
import Foundation
import PALTesting
import XCTest
@testable import DSRuntime

final class WheelPicturesTests: XCTestCase {
    /// ONE-DEV: Windows 10 takes `con.png` for a device.
    func testAFileMadeHereIsNotNamedAfterADevice() {
        XCTAssertEqual(["CON", "com1", "console", "com"].map(WheelImages.name), ["con-image", "com1-image", "console", "com"])
        XCTAssertEqual(["Nul", "lpt9", "null", "click"].map(HapticStudio.fileName), ["nul-haptic", "lpt9-haptic", "null", "click"])
    }

    /// The page's icon of an App: read off the engine and once, answered on it; nothing for what is no App, has no icon or too large a one.
    func testAnAppsIconIsReadOnceAndNotWrittenDown() {
        let kept = WheelImages.app; defer { WheelImages.app = kept }
        let names = ["here", "bare", "large", "none"].map { "\($0)-\(UUID().uuidString)" }
        var read: [String] = []
        WheelImages.app = { id in
            XCTAssertFalse(Thread.isMainThread); read.append(id)
            return id == names[3] ? nil : .init(name: id) { id == names[1] ? nil : Data(count: id == names[2] ? Assets.imageBytes + 1 : 3) }
        }
        func ask(_ id: String) -> String? {
            var answer: String?
            let done = expectation(description: id)
            AppIcons.icon(id) { XCTAssertTrue(Thread.isMainThread); answer = $0; done.fulfill() }
            wait(for: [done], timeout: 5)
            return answer
        }
        XCTAssertEqual(ask(names[0]), "data:image/png;base64,AAAA"); XCTAssertEqual(ask(names[0]), "data:image/png;base64,AAAA")
        XCTAssertEqual(names.dropFirst().map(ask), [nil, nil, nil])
        XCTAssertEqual(read, names)
    }

    /// A picture goes to the page once each time the wheel opens, not with every move of the stick.
    func testAPictureIsSentOnceAnOpening() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wheel-pictures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: root.appendingPathComponent("assets/a.png"))
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop), saved = Assets.shared
        AppEngine.clock = clock; AppEngine.loop = clock; Assets.shared = Assets(root: root)
        defer { (AppEngine.clock, AppEngine.loop) = was; Assets.shared = saved }
        var told: [[String: Any]] = [], wheel = SkillWheel()
        let overlay = WheelOverlay(show: { _ in }, hide: {}, update: { told.append($0) })
        func cell(_ image: String) -> SkillWheel.Cell { .init(name: image, content: .folder([:]), image: image) }
        let cells: [SkillWheel.Slot: SkillWheel.Cell] = [.up: cell("assets/a.png"), .down: cell("assets/gone.png")]
        func pictures(_ at: Int) -> [String: String]? { told[at]["pictures"] as? [String: String] }
        func image(_ at: Int, _ slot: String) -> String? { ((told[at]["cells"] as? [String: Any])?[slot] as? [String: Any])?["image"] as? String }

        _ = wheel.open(wheels: Configuration.shipped.wheels, at: 0)
        overlay.handle(.opened, wheel, cells); overlay.handle(.picked(.up), wheel, cells)
        XCTAssertEqual(pictures(0)?.keys.sorted(), ["assets/a.png"]); XCTAssertEqual(pictures(1), [:])
        for at in 0...1 { XCTAssertEqual(image(at, "up"), "assets/a.png"); XCTAssertNil(image(at, "down"), "a broken one shows its name only") }
        overlay.handle(.opened, wheel, cells)
        XCTAssertEqual(pictures(2)?.count, 1, "replaced meanwhile")

        overlay.handle(.picked(.up), wheel, cells); overlay.again()
        XCTAssertEqual(pictures(4)?.count, 1, "the page started over while the wheel is open"); XCTAssertEqual(image(4, "up"), "assets/a.png")
        wheel = SkillWheel(); overlay.handle(.closed, wheel, [:]); overlay.again()
        XCTAssertEqual(told.count, 6, "nothing to show again once it is closed")
    }
}
