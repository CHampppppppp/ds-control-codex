import XCTest
import Darwin
import DSConfig
@testable import DSTesting
@testable import ds_pad

/// AC-COVER B10: 录完自动整理 is on only with the Agent confirmed on the controller (the confirmation is PICK-GUARD's,
/// driven here through `ConfirmRig`); off is seen at once from anywhere; which Agents can run, and how one is started.
final class MemoTidyTests: XCTestCase {
    final class Fake {
        let rig: ConfirmRig
        let folder: URL
        var stored: Any?
        var writes = 0, changes = 0
        var commands: Set<String> = []
        var skill = "installed"
        var dsctl: String? = "/Applications/DS Control.app/Contents/MacOS/dsctl"
        let confirmed: ConfirmedValues
        lazy var subject: MemoTidy = {
            let tidy = MemoTidy(environment: .init(
                confirm: { [unowned self] in rig.confirm }, read: { [unowned self] in stored },
                write: { [unowned self] in stored = $0; writes += 1 }, confirmed: confirmed,
                agents: { [unowned self] in agents }, now: { Date(timeIntervalSince1970: 0) }, log: { _ in }))
            tidy.onChange = { [unowned self] in changes += 1 }
            return tidy
        }()
        var agents: MemoTidyAgents {
            MemoTidyAgents(home: folder, isExecutable: { [unowned self] in commands.contains($0) }, skillState: { [unowned self] _ in skill }, dsctl: dsctl)
        }
        init() throws {
            rig = ConfirmRig(targets: [2, 6])
            folder = try ConfigFixture.directory()
            confirmed = ConfirmedValues(file: folder.appendingPathComponent("confirmed.json"))
            commands = [folder.appendingPathComponent(".local/bin/claude").path]
        }
        var settings: [String: Any] { stored as? [String: Any] ?? [:] }
    }
    /// The default targets [2, 6]: right for the left stick, left for the right stick, held past what is asked.
    private func gesture() -> [Frame] {
        var hand = Hand(seed: 11)
        return hand.gesture(left: 90, right: 270, holdSeconds: MemoTidy.hold + 0.4)
    }

    // MARK: Turning on

    func testConfirmedTurnsItOnWithThatAgent() throws {
        let f = try Fake()
        XCTAssertFalse(f.subject.effective)
        XCTAssertTrue(f.subject.start(agent: "claude"))
        XCTAssertEqual(f.subject.asking, "claude")
        XCTAssertEqual(f.rig.confirm.status.prompt, MemoTidy.prompt)
        XCTAssertFalse(f.subject.start(agent: "claude"), "one at a time")
        XCTAssertEqual(f.writes, 0, "nothing before the confirmation")
        f.rig.feed(gesture())
        XCTAssertEqual(f.settings["enabled"] as? Bool, true)
        XCTAssertEqual(f.settings["agent"] as? String, "claude")
        XCTAssertEqual(f.confirmed.value(MemoTidy.confirmedKey), "claude")
        XCTAssertTrue(f.subject.effective)
        XCTAssertEqual(f.subject.last?.outcome, "confirmed")
        XCTAssertNil(f.subject.asking)
        XCTAssertEqual(f.changes, 1)
        // Kept where only the App writes, readable by this user only.
        let mode = try FileManager.default.attributesOfItem(atPath: f.confirmed.file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(ConfirmedValues(file: f.confirmed.file).value(MemoTidy.confirmedKey), "claude")
    }

    // MARK: The Agents

    func testWhichAgentsCanTidy() throws {
        let f = try Fake()
        XCTAssertEqual(f.agents.availability("claude").available, true)
        XCTAssertEqual(f.agents.availability("codex").reason, "noCommand")
        let codex = f.folder.appendingPathComponent(".nvm/versions/node/v26.13.1/bin/codex").path
        f.commands.insert(codex)
        try FileManager.default.createDirectory(at: f.folder.appendingPathComponent(".nvm/versions/node/v26.13.1/bin"), withIntermediateDirectories: true)
        XCTAssertEqual(f.agents.availability("codex").available, true, "Codex tidies too, since 2026-11-30")
        f.commands.remove(codex)
        try FileManager.default.removeItem(at: f.folder.appendingPathComponent(".nvm"))
        f.skill = "stale"
        XCTAssertEqual(f.agents.availability("claude").reason, "noSkill")
        f.skill = "installed"; f.commands = []
        XCTAssertEqual(f.agents.availability("claude").reason, "noCommand")
        f.dsctl = nil
        XCTAssertEqual(f.agents.availability("claude").reason, "noDsctl")

        // One folder of any name, newest name first (nvm's node versions).
        let bin = f.folder.appendingPathComponent(".nvm/versions/node/v26.1.0/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: f.folder.appendingPathComponent(".nvm/versions/node/v20.0.0/bin"), withIntermediateDirectories: true)
        let real = MemoTidyAgents(home: f.folder, skillState: { _ in "installed" }, dsctl: "/x/dsctl")
        XCTAssertNil(real.path("claude"))
        FileManager.default.createFile(atPath: bin.appendingPathComponent("claude").path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        XCTAssertEqual(real.path("claude"), bin.appendingPathComponent("claude").path)
    }

    /// The user's own shell; what is started through it is tested in DSAudioTests.
    func testTheUsersShellIsOne() {
        XCTAssertTrue(["zsh", "bash", "sh"].contains((MemoTidyAgents.shell() as NSString).lastPathComponent))
    }
}
