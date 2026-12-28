import DSBase
import XCTest
@testable import DSConfig
@testable import DSTesting

/// CFG-CORE: files a configuration names — only relative `assets/` paths, no links, within each kind's limits.
final class AssetsTests: XCTestCase {
    private var root: URL!, assets: Assets!
    override func setUpWithError() throws {
        root = try ConfigFixture.directory()
        for folder in ["assets/voice", "assets/coil", "assets/image"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        assets = Assets(root: root)
    }
    private func wav(_ path: String, seconds: Double, channels: Int, rate: Int = 48_000) throws {
        try write(path, FakeSound.wav(seconds: seconds, channels: channels, rate: rate))
    }
    private func write(_ path: String, _ data: Data) throws { try data.write(to: root.appendingPathComponent(path)) }

    func testPathTextIsChecked() {
        for bad in ["/etc/passwd", "voice/a.wav", "assets/../config.json", "assets/./a.wav", "assets//a.wav", "assets/voice/",
                    "~/assets/a.wav", "assets\\voice\\a.wav", "assets/voice/a\u{0}.wav", "assets/voice/a\n.wav", "assets/~a.wav"] {
            XCTAssertThrowsError(try Assets.checkText(bad), bad) { XCTAssertTrue(($0 as? Assets.Failure).map { if case .path = $0 { true } else { false } } ?? false, bad) }
        }
        XCTAssertNoThrow(try Assets.checkText("assets/voice/water.m4a"))
    }
    func testCoilIs48kStereoUpTo3Seconds() throws {
        try wav("assets/coil/ok.wav", seconds: 1, channels: 2)
        let coil = try assets.coil("assets/coil/ok.wav")
        XCTAssertEqual(coil.L.count, 48_000); XCTAssertEqual(coil.R.count, 48_000)
        try wav("assets/coil/long.wav", seconds: 3.2, channels: 2)
        XCTAssertThrowsError(try assets.coil("assets/coil/long.wav")) { XCTAssertEqual($0 as? Assets.Failure, .tooLong) }
        try wav("assets/coil/mono.wav", seconds: 0.2, channels: 1)
        XCTAssertThrowsError(try assets.coil("assets/coil/mono.wav")) { XCTAssertEqual($0 as? Assets.Failure, .kind) }
        try wav("assets/coil/slow.wav", seconds: 0.2, channels: 2, rate: 44_100)
        XCTAssertThrowsError(try assets.coil("assets/coil/slow.wav")) { XCTAssertEqual($0 as? Assets.Failure, .kind) }
    }
    func testImages() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 32)
        try write("assets/image/a.png", png)
        XCTAssertTrue(try assets.imageURL("assets/image/a.png").hasPrefix("data:image/png;base64,"))
        try write("assets/image/fake.png", Data("GIF89a".utf8))
        XCTAssertThrowsError(try assets.imageURL("assets/image/fake.png")) { XCTAssertEqual($0 as? Assets.Failure, .kind) }
        try write("assets/image/big.png", png + Data(count: Assets.imageBytes))
        XCTAssertThrowsError(try assets.imageURL("assets/image/big.png")) { XCTAssertEqual($0 as? Assets.Failure, .tooLarge) }
        try write("assets/image/ok.svg", Data(#"<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg"><circle r="4"/></svg>"#.utf8))
        XCTAssertTrue(try assets.imageURL("assets/image/ok.svg").hasPrefix("data:image/svg+xml;base64,"))
        for (name, text) in [("script", "<svg><script>alert(1)</script></svg>"), ("handler", #"<svg onload="x()"></svg>"#),
                             ("link", #"<svg><a href="javascript:x()"/></svg>"#), ("foreign", "<svg><foreignObject/></svg>"), ("html", "<html></html>")] {
            try write("assets/image/\(name).svg", Data(text.utf8))
            XCTAssertThrowsError(try assets.imageURL("assets/image/\(name).svg"), name)
        }
    }
    func testParserHelperTurnsFailuresIntoInvalid() throws {
        try wav("assets/coil/ok.wav", seconds: 0.1, channels: 2)
        XCTAssertEqual(try Configuration.asset(.string("assets/coil/ok.wav"), "x", .coil, in: assets), "assets/coil/ok.wav")
        XCTAssertThrowsError(try Configuration.asset(.string("assets/../x.wav"), "x", .coil, in: assets)) { XCTAssertTrue($0 is Configuration.Invalid) }
        XCTAssertThrowsError(try Configuration.asset(.number("1"), "x", .coil, in: assets)) { XCTAssertTrue($0 is Configuration.Invalid) }
    }
}
