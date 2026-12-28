import PlatformMac
import XCTest
@testable import DSTesting
@testable import ds_pad

/// MAC-INSTALL: the running App puts a newer version in its own place.
final class AppUpdateTests: XCTestCase {
    private struct Refused: Error {}
    private func app(_ url: URL, build: String, id: String = AppPolicy.bundleID) throws {
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleVersion": build, "CFBundleShortVersionString": "0.6." + build]
        try info.write(to: url.appendingPathComponent("Contents/Info.plist"))
    }
    private func build(_ url: URL) -> String? { NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String }

    func testAnswersEveryDiskOfThisAppButAsksOnlyAboutANewerOne() throws {
        let disk = try ConfigFixture.directory(); defer { try? FileManager.default.removeItem(at: disk) }
        XCTAssertNil(AppUpdate.look(on: disk, over: "9"), "an empty disk")
        let there = disk.appendingPathComponent("DS Control.app")
        try app(there, build: "10")
        XCTAssertEqual(AppUpdate.look(on: disk, over: "9")?.version, "0.6.10")
        for (current, opened, launch) in [("9", AppUpdate.Step.ask, AppUpdate.Step.ask), ("10", .tell, .eject), ("11", .tell, .nothing)] {
            let order = try XCTUnwrap(AppUpdate.look(on: disk, over: current)).order
            XCTAssertEqual(AppUpdate.step(order, justOpened: true), opened, current)
            XCTAssertEqual(AppUpdate.step(order, justOpened: false), launch, current)
        }
        try app(there, build: "10", id: "com.example.other")
        XCTAssertNil(AppUpdate.look(on: disk, over: "9"))
    }

    func testReplacesOnlyWithACopyThatWasCheckedAndClearsItsFlag() throws {
        let files = FileManager.default, root = try ConfigFixture.directory(); defer { try? files.removeItem(at: root) }
        let installed = root.appendingPathComponent("DS Control.app"), source = root.appendingPathComponent("disk/DS Control.app")
        try app(installed, build: "1"); try app(source, build: "2")
        let flag = Array("0083;00000000;Test;".utf8)
        XCTAssertEqual(setxattr(source.path, AppInstallation.quarantine, flag, flag.count, 0, 0), 0)
        XCTAssertThrowsError(try AppUpdate.replace(installed, with: source) { _ in throw Refused() })
        XCTAssertEqual(build(installed), "1")
        // The real check: these are not signed as the running program is.
        XCTAssertThrowsError(try AppUpdate.replace(installed, with: source)); XCTAssertEqual(build(installed), "1")
        var checked: URL?
        try AppUpdate.replace(installed, with: source) { checked = $0 }
        XCTAssertEqual(build(installed), "2"); XCTAssertNotEqual(checked, source)
        XCTAssertEqual(getxattr(installed.path, AppInstallation.quarantine, nil, 0, 0, 0), -1)
        XCTAssertGreaterThan(getxattr(source.path, AppInstallation.quarantine, nil, 0, 0, 0), 0, "the disk is left as it was")
        XCTAssertEqual(Set(try files.contentsOfDirectory(atPath: root.path)), ["DS Control.app", "disk"])
    }

    /// The real App stayed, its controller let go: `terminate`, called from a block of the main queue, waited in a run loop of
    /// its own for a step that was posted to that queue. What quits must wait outside such a block.
    func testWhatThePostedStepAsksToQuitCanWaitForAnotherPostedStep() {
        let ended = expectation(description: "the last step of the clean-up")
        DispatchQueue.main.async {
            MacQuit.fromRunLoop {
                var last = false
                DispatchQueue.main.async { last = true }
                let limit = Date(timeIntervalSinceNow: 2)
                while !last, Date() < limit { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
                XCTAssertTrue(last)
                ended.fulfill()
            }
        }
        wait(for: [ended], timeout: 5)
    }
}
