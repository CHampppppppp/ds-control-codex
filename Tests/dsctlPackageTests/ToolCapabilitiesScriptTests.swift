import XCTest
import DSConfig

/// AC-COVER B1 (supplement §四 1): `scripts/check-tool-capabilities.sh`, which `package-app.sh` runs before writing
/// Info.plist, on App bundles made here: the built `dsctl` stands in for the new package's.
final class ToolCapabilitiesScriptTests: XCTestCase {
    var folder: URL!
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var dsctl: URL { Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("dsctl") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("capabilities-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// An App bundle: with this build's dsctl and the Skill, and an Info.plist listing `capabilities` (nil: no key).
    func app(_ name: String, dsctl withTool: Bool = true, skill: Bool = true, capabilities: [String]? = nil, fakeTool: Bool = false) throws -> URL {
        let app = folder.appendingPathComponent(name + ".app"), manager = FileManager.default
        try manager.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        if withTool { try manager.copyItem(at: dsctl, to: app.appendingPathComponent("Contents/MacOS/dsctl")) }
        if fakeTool {
            // An old package's dsctl: the script must never run it.
            let tool = app.appendingPathComponent("Contents/MacOS/dsctl")
            try Data("#!/bin/sh\ntouch \"\(folder.appendingPathComponent("ran").path)\"\n".utf8).write(to: tool)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }
        if skill {
            let folder = app.appendingPathComponent("Contents/Resources/agent-skill/ds-control")
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("---\nname: ds-control\n---\n".utf8).write(to: folder.appendingPathComponent("SKILL.md"))
        }
        var info: [String: Any] = ["CFBundleShortVersionString": "0.4.5"]
        if let capabilities { info["DSControlToolCapabilities"] = capabilities }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    struct Run { let status: Int32; let out: [String]; let err: String }
    func check(_ new: URL, against installed: URL, allow: Bool = false) throws -> Run {
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [Self.root.appendingPathComponent("scripts/check-tool-capabilities.sh").path, new.path, installed.path]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"].merging(allow ? ["DS_ALLOW_TOOL_LOSS": "1"] : [:]) { $1 }
        process.standardOutput = out; process.standardError = err
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile(), error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, out: String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init),
                   err: String(decoding: error, as: UTF8.self))
    }

    func testTheListIsTheToolsAndWhatDsctlCanDo() throws {
        let run = try check(try app("new"), against: folder.appendingPathComponent("none.app"))
        XCTAssertEqual(run.status, 0, run.err)
        XCTAssertEqual(run.out, ["tool:dsctl", "tool:agent-skill"] + ToolCapabilities.list)
    }

    /// The installed package from before the list has no dsctl: nothing to lose. One with a dsctl but no list counts as
    /// having dsctl, and its dsctl is not run.
    func testAnInstalledAppFromBeforeTheList() throws {
        let new = try app("new")
        XCTAssertEqual(try check(new, against: try app("old", dsctl: false, skill: false)).status, 0)
        let old = try app("oldTool", dsctl: false, skill: false, fakeTool: true)
        XCTAssertEqual(try check(new, against: old).status, 0)
        let bare = try app("bare", dsctl: false, skill: false)
        let lost = try check(bare, against: old)
        XCTAssertEqual(lost.status, 1)
        XCTAssertTrue(lost.err.contains("tool:dsctl"), lost.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("ran").path), "the old dsctl is never run")
    }

    func testALostCommandOrToolStopsThePackage() throws {
        let new = try app("new")
        let installed = try app("installed", capabilities: ["tool:dsctl", "tool:agent-skill", "wire:1", "cmd:bind", "cmd:frobnicate"])
        let run = try check(new, against: installed)
        XCTAssertEqual(run.status, 1)
        XCTAssertTrue(run.err.contains("cmd:frobnicate"), run.err)
        XCTAssertFalse(run.err.contains("wire:1"), "a new wire version is not a loss")
        XCTAssertFalse(run.err.contains("cmd:bind"))
        XCTAssertEqual(run.out, [], "no list for Info.plist")
        let noSkill = try check(try app("noSkill", skill: false), against: try app("same", capabilities: ["tool:agent-skill"]))
        XCTAssertEqual(noSkill.status, 1)
        XCTAssertTrue(noSkill.err.contains("tool:agent-skill"))
        let allowed = try check(new, against: installed, allow: true)
        XCTAssertEqual(allowed.status, 0)
        XCTAssertTrue(allowed.err.contains("DS_ALLOW_TOOL_LOSS=1"))
        XCTAssertEqual(allowed.out.first, "tool:dsctl")
    }

    func testTheSameListIsNoLoss() throws {
        let new = try app("new")
        let run = try check(new, against: try app("installed", capabilities: ["tool:dsctl", "tool:agent-skill"] + ToolCapabilities.list))
        XCTAssertEqual(run.status, 0, run.err)
        XCTAssertEqual(run.err, "")
    }
}
