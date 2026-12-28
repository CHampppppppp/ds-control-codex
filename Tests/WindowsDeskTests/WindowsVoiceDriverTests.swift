import DSBase
import DSConfig
import DSRuntime
import XCTest
@testable import WindowsDesk

/// XP-310: the driver that comes along. Nothing is installed here: what would run is a stand-in.
final class WindowsVoiceDriverTests: XCTestCase {
    func testWhatTheGuideIsTold() {
        let boot = Date(timeIntervalSince1970: 1000), before = Date(timeIntervalSince1970: 900), after = Date(timeIntervalSince1970: 1100)
        func state(_ doubao: Bool, _ installed: Date?, _ keyboard: Bool, up: Double = 60) -> VoiceDriver.State {
            WindowsVoiceDriver.state(doubao: doubao, installed: installed, keyboard: keyboard, boot: boot, up: up)
        }
        XCTAssertEqual(state(false, nil, false), .notNeeded)
        XCTAssertEqual(state(true, nil, false), .missing)
        XCTAssertEqual(state(true, after, false), .restart)
        XCTAssertEqual(state(true, before, false, up: 5), .connecting)
        XCTAssertEqual(state(true, before, false), .failed)
        XCTAssertEqual(state(true, before, true), .ready)
    }

    func testOnlyTheKnownInstallerRuns() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("ds-driver-\(UUID().uuidString).exe")
        try Data("not it".utf8).write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let own = SHA256.hex("not it".utf8)
        var ran = 0, opensAfter = 0
        func install(_ sha256: String, _ code: UInt32?) -> VoiceDriver.Problem? {
            WindowsVoiceDriver.install(path.path, sha256: sha256, run: { _ in
                ran += 1
                XCTAssertNil(try? Data("changed".utf8).write(to: path), "it cannot be changed once checked")
                return code
            }, after: { opensAfter += 1 })
        }
        XCTAssertEqual(install(WindowsVoiceDriver.sha256, 0), .failed)
        XCTAssertEqual(ran, 0)
        XCTAssertEqual(install(own, nil), .declined)
        XCTAssertEqual(install(own, 5), .failed)
        XCTAssertEqual(opensAfter, 0)
        XCTAssertNil(install(own, 3010))
        XCTAssertEqual(opensAfter, 1)
        // The package is made with the same file, and its installer runs it the same way.
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/win")
        for name in ["usbip.ps1", "setup/Setup.cs"] {
            let script = try String(contentsOf: scripts.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(script.contains(WindowsVoiceDriver.sha256) && script.contains(WindowsVoiceDriver.file), name)
            if name == "setup/Setup.cs" { XCTAssertTrue(script.contains(WindowsVoiceDriver.arguments)) }
        }
    }

    func testTheKeysPressedNow() {
        var doubao = DoubaoKeys()
        XCTAssertTrue(DoubaoKeys.pressed(.shipped, doubao: doubao) == ("rightalt", "rightalt+space"))
        doubao.hold = [.altLeft]; doubao.toggle = [.controlLeft, .space]
        XCTAssertTrue(DoubaoKeys.pressed(.shipped, doubao: doubao) == ("alt", "ctrl+space"))
        var own = Configuration.shipped
        own.macros["dictation"] = .init(chord: [Key(name: "ControlRight")!], mode: .hold, source: .win)
        XCTAssertEqual(DoubaoKeys.pressed(own, doubao: doubao).hold, "rightctrl", "one set in DS Control comes first")
    }
}
