import XCTest
@testable import DSConfig
@testable import DSRuntime

/// AC-CLI: the 「为本机 Agent 安装 Skill」 switch, in a made-up home and its own defaults.
final class AgentSkillTests: XCTestCase {
    func testOnByDefaultInstallsAtLaunchAndOffDeletes() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agent-skill-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let suite = "agent-skill-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let content = ToolSkill.render("---\nmetadata:\n  installedBy: DS Control\n---\n{{version}}\n", version: "1", dsctl: "/x/dsctl")
        let skill = AgentSkill(defaults: defaults, content: content, home: home)
        XCTAssertTrue(skill.enabled)
        skill.sync()
        let file = home.appendingPathComponent(".claude/skills/ds-control/SKILL.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let off = try skill.disable()
        XCTAssertEqual(off["enabled"] as? Bool, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        skill.sync()   // off: launch installs nothing
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        _ = try skill.enable()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        // Outside a bundle there is nothing to install, and nothing is written.
        let none = AgentSkill(defaults: defaults, content: nil, home: home)
        XCTAssertEqual(none.status()["available"] as? Bool, false)
    }
}
