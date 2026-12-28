import XCTest
@testable import DSConfig

/// AC-CLI: the Skill in this Mac's Agents, in a made-up home (never the real one).
final class ToolSkillTests: XCTestCase {
    var home: URL!
    let content = ToolSkill.render("---\nname: ds-control\nmetadata:\n  installedBy: DS Control\n  dsControlVersion: \"{{version}}\"\n---\nrun {{dsctl}}\n",
                                   version: "9.9", dsctl: "/Applications/DS Control.app/Contents/MacOS/dsctl")
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("skill-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }
    func mkdir(_ path: String) throws { try FileManager.default.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: home.appendingPathComponent(path).path) }
    func states(_ skill: ToolSkill) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (skill.status()["targets"] as! [[String: Any]]).map { ($0["id"] as! String, $0["state"] as! String) })
    }

    func testRendersVersionAndPath() {
        XCTAssertTrue(content.contains("dsControlVersion: \"9.9\""))
        XCTAssertTrue(content.contains("run /Applications/DS Control.app/Contents/MacOS/dsctl"))
        XCTAssertTrue(content.contains(ToolSkill.marker))
    }

    func testNoAgentNoInstall() {
        let skill = ToolSkill(home: home, content: content)
        XCTAssertEqual(states(skill), ["shared": "noAgent", "claude": "noAgent"])
        XCTAssertThrowsError(try skill.install()) { XCTAssertEqual(($0 as? ToolProblem)?.code, .skillNoTarget) }
        XCTAssertFalse(exists(".agents"))
    }

    func testInstallsOnlyWhereAnAgentIsAndOnceForTheSharedReaders() throws {
        try mkdir(".claude")
        let skill = ToolSkill(home: home, content: content)
        try skill.install()
        XCTAssertEqual(states(skill), ["shared": "noAgent", "claude": "installed"])
        XCTAssertFalse(exists(".agents"))
        // Codex and Cursor read the shared directory: one copy there, nothing in their own.
        try mkdir(".codex"); try mkdir(".cursor")
        try skill.install()
        XCTAssertEqual(states(skill), ["shared": "installed", "claude": "installed"])
        XCTAssertTrue(exists(".agents/skills/ds-control/SKILL.md"))
        XCTAssertFalse(exists(".codex/skills"))
        XCTAssertFalse(exists(".cursor/skills"))
        XCTAssertFalse(exists(".agents/.skill-lock.json"))
    }

    /// An Agent is listed when its command or app is here, not for its folder alone (a `~/.copilot` with only logs in
    /// it, 2026-11-30). Only this made-up home is looked in.
    func testAnAgentIsListedOnlyWhenItIsHere() throws {
        try mkdir(".claude"); try mkdir(".codex"); try mkdir(".cursor"); try mkdir(".copilot/logs")
        let commands = AgentCommands(home: home) { [home] path in
            path.hasPrefix(home!.path) && FileManager.default.fileExists(atPath: path)
        }
        let skill = ToolSkill(home: home, content: content, commands: commands)
        func listed() -> [String] { (skill.status()["agents"] as! [[String: Any]]).map { $0["id"] as! String } }
        XCTAssertEqual(listed(), [])
        try mkdir(".local/bin/claude")
        try mkdir(".nvm/versions/node/v26.13.1/bin/codex")
        try mkdir("Applications/Cursor.app")
        XCTAssertEqual(listed(), ["claude", "codex", "cursor"], "not Copilot: only its folder is here")
        try mkdir(".local/bin/copilot")
        XCTAssertEqual(listed(), ["claude", "codex", "cursor", "copilot"])
    }

    func testANewVersionIsStaleAndReplaced() throws {
        try mkdir(".claude")
        try ToolSkill(home: home, content: content).install()
        let next = ToolSkill(home: home, content: content.replacingOccurrences(of: "9.9", with: "10.0"))
        XCTAssertEqual(states(next)["claude"], "stale")
        XCTAssertEqual(next.status()["stale"] as? Bool, true)
        try next.install()
        XCTAssertEqual(states(next)["claude"], "installed")
    }

    func testForeignCopiesAreNeverTouched() throws {
        try mkdir(".claude/skills/ds-control")
        let theirs = home.appendingPathComponent(".claude/skills/ds-control/SKILL.md")
        try Data("someone else's".utf8).write(to: theirs)
        try mkdir(".agents/skills")
        try mkdir(".elsewhere/ds-control")
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".agents/skills/ds-control"),
                                                   withDestinationURL: home.appendingPathComponent(".elsewhere/ds-control"))
        let skill = ToolSkill(home: home, content: content)
        XCTAssertEqual(states(skill), ["shared": "foreign", "claude": "foreign"])
        try skill.install()
        try skill.uninstall()
        XCTAssertEqual(try String(contentsOf: theirs, encoding: .utf8), "someone else's")
        XCTAssertFalse(exists(".elsewhere/ds-control/SKILL.md"))
        XCTAssertTrue(exists(".elsewhere/ds-control"))
    }

    func testUninstallDeletesOurCopies() throws {
        try mkdir(".claude"); try mkdir(".gemini")
        let skill = ToolSkill(home: home, content: content)
        try skill.install()
        try skill.uninstall()
        XCTAssertEqual(states(skill), ["shared": "absent", "claude": "absent"])
        XCTAssertFalse(exists(".claude/skills/ds-control"))
        XCTAssertTrue(exists(".claude/skills"))
    }

    func testInstallsRefreshesAndCleansReferenceDocs() throws {
        try mkdir(".claude")
        let v1 = ToolSkill(home: home, files: [
            "SKILL.md": content,
            "references/keys.md": "# Keys v1\n",
            "references/old.md": "# Old\n",
        ])
        try v1.install()
        XCTAssertEqual(states(v1)["claude"], "installed")
        XCTAssertTrue(exists(".claude/skills/ds-control/references/keys.md"))
        XCTAssertTrue(exists(".claude/skills/ds-control/references/old.md"))

        let v2 = ToolSkill(home: home, files: [
            "SKILL.md": content,
            "references/keys.md": "# Keys v2\n",
            "references/pick.md": "# Pick\n",
        ])
        XCTAssertEqual(states(v2)["claude"], "stale")
        try v2.install()
        XCTAssertEqual(states(v2)["claude"], "installed")
        XCTAssertTrue(exists(".claude/skills/ds-control/references/pick.md"))
        XCTAssertFalse(exists(".claude/skills/ds-control/references/old.md"), "obsolete reference doc removed")
        let updated = try String(contentsOf: home.appendingPathComponent(".claude/skills/ds-control/references/keys.md"), encoding: .utf8)
        XCTAssertEqual(updated, "# Keys v2\n")
    }
}
