import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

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

    func testCancelledUntrustedOrUnavailableChangeNothing() throws {
        let cancelled = try Fake()
        cancelled.subject.start(agent: "claude"); cancelled.rig.feed(Array(gesture().prefix(200))); cancelled.rig.confirm.cancel()
        XCTAssertEqual(cancelled.subject.last?.outcome, "cancelled")
        XCTAssertEqual(cancelled.writes, 0); XCTAssertFalse(cancelled.subject.effective); XCTAssertNil(cancelled.subject.asking)

        let untrusted = try Fake()
        untrusted.subject.start(agent: "claude"); untrusted.rig.feed(gesture(), as: .remote)
        XCTAssertEqual(untrusted.subject.last?.outcome, "untrusted"); XCTAssertEqual(untrusted.writes, 0)
        XCTAssertEqual(untrusted.subject.last?.reason, "source"); XCTAssertEqual(untrusted.subject.last?.detail, "remote", "the page names what failed")

        let noController = try Fake(); noController.rig.link = nil
        XCTAssertFalse(noController.subject.start(agent: "claude"))
        XCTAssertEqual(noController.subject.last?.outcome, "unavailable"); XCTAssertNil(noController.subject.asking)
        XCTAssertEqual(noController.writes, 0)

        // An Agent that cannot tidy here is not asked for at all (no `codex` command in this made-up home).
        let codex = try Fake()
        XCTAssertFalse(codex.subject.start(agent: "codex"))
        XCTAssertEqual(codex.subject.last?.reason, "noCommand")
        XCTAssertNil(codex.rig.confirm.status.prompt)
        XCTAssertFalse(codex.subject.start(agent: "gemini"), "not an Agent DS Control knows")
    }

    func testAProofForAnotherRequestDoesNotTurnItOn() throws {
        let f = try Fake()
        f.rig.start(hold: MemoTidy.hold, timeout: MemoTidy.timeout, subject: "factory-reset")
        f.rig.feed(gesture())
        let proof = try XCTUnwrap(f.rig.proof)
        XCTAssertFalse(f.rig.confirm.redeem(proof, subject: MemoTidy.subject("claude")))
        XCTAssertFalse(f.subject.effective)
    }

    // MARK: What the file says

    func testOnInTheFileWithoutConfirmationDoesNotRun() throws {
        let f = try Fake()
        f.stored = ["enabled": true, "agent": "claude"]
        XCTAssertFalse(f.subject.effective, "an edit by hand is not a confirmation")
        XCTAssertEqual(f.subject.state["unconfirmed"] as? Bool, true)
        // Confirmed with Claude Code, then the file switched to Codex: not the Agent confirmed.
        f.confirmed.set(MemoTidy.confirmedKey, "claude")
        XCTAssertTrue(f.subject.effective)
        f.stored = ["enabled": true, "agent": "codex"]
        XCTAssertFalse(f.subject.effective)
    }

    func testOffFromAnywhereClearsWhatWasConfirmed() throws {
        let f = try Fake()
        f.stored = ["enabled": true, "agent": "claude", "instructions": "保留口语"]
        f.confirmed.set(MemoTidy.confirmedKey, "claude")
        f.subject.turnOff()
        XCTAssertNil(f.settings["enabled"]); XCTAssertEqual(f.settings["agent"] as? String, "claude")
        XCTAssertEqual(f.settings["instructions"] as? String, "保留口语")
        XCTAssertNil(f.confirmed.value(MemoTidy.confirmedKey))
        XCTAssertEqual(f.changes, 1)
        // Back on in the file by hand: not on until confirmed again.
        f.stored = ["enabled": true, "agent": "claude"]
        XCTAssertFalse(f.subject.effective)

        // The file edited to off: what was confirmed goes the moment it is read.
        let g = try Fake()
        g.stored = ["enabled": true, "agent": "claude"]; g.confirmed.set(MemoTidy.confirmedKey, "claude")
        g.stored = ["agent": "claude"]
        XCTAssertFalse(g.subject.effective)
        XCTAssertNil(g.confirmed.value(MemoTidy.confirmedKey))
        g.stored = ["enabled": true, "agent": "claude"]
        XCTAssertFalse(g.subject.effective)
    }

    func testTurningOffCancelsAConfirmationWaiting() throws {
        let f = try Fake()
        f.subject.start(agent: "claude")
        f.subject.turnOff()
        XCTAssertNil(f.subject.asking)
        XCTAssertEqual(f.subject.last?.outcome, "cancelled")
        XCTAssertFalse(f.subject.effective)
    }

    func testInstructions() throws {
        let f = try Fake()
        try f.subject.setInstructions("  保留口语\n\t只改错字  ")
        XCTAssertEqual(f.settings["instructions"] as? String, "保留口语\n\t只改错字")
        XCTAssertThrowsError(try f.subject.setInstructions(String(repeating: "长", count: 1400)))
        XCTAssertThrowsError(try f.subject.setInstructions("a\u{7}b"))
        try f.subject.setInstructions("")
        XCTAssertNil(f.stored, "nothing left to keep")
    }

    func testModelAndEffortSettingsValidateAgainstChosenAgent() throws {
        let f = try Fake()
        f.stored = ["enabled": true, "agent": "claude"]
        try f.subject.setModel("haiku")
        try f.subject.setEffort("low")
        XCTAssertEqual(f.settings["model"] as? String, "haiku")
        XCTAssertEqual(f.settings["effort"] as? String, "low")
        XCTAssertEqual(f.subject.state["model"] as? String, "haiku")
        XCTAssertEqual(f.subject.state["effort"] as? String, "low")
        XCTAssertTrue(f.subject.state["modelIssue"] is NSNull)
        XCTAssertTrue(f.subject.state["effortIssue"] is NSNull)

        // Rejects Codex models and unsupported effort levels on Claude Code.
        XCTAssertThrowsError(try f.subject.setModel("gpt-6-luna"))
        XCTAssertThrowsError(try f.subject.setModel("--bad-flag"))
        XCTAssertThrowsError(try f.subject.setEffort("ultra"))
        XCTAssertEqual(f.settings["model"] as? String, "haiku")
        XCTAssertEqual(f.settings["effort"] as? String, "low")

        // When preparing another Agent in the UI before turning on, `forAgent` validates against that Agent.
        f.stored = ["enabled": false, "agent": "claude"]
        try f.subject.setModel("gpt-6-luna", forAgent: "codex")
        XCTAssertEqual(f.settings["model"] as? String, "gpt-6-luna")
        XCTAssertEqual(f.subject.state["modelIssue"] as? String, "unsupportedModel", "flagged explicitly against stored claude")

        // Clearing returns both to nil.
        try f.subject.setModel(nil)
        try f.subject.setEffort(nil)
        XCTAssertNil(f.settings["model"])
        XCTAssertNil(f.settings["effort"])
    }

    func testCodexModelsCacheLoadsLunaAndReportsCorruptCacheExplicitly() throws {
        let f = try Fake()
        // Without a cache file, built-in presets start with Luna and report no warning.
        let builtIn = f.agents.availability("codex")
        XCTAssertEqual(builtIn.models.first?.id, "gpt-6-luna")
        XCTAssertNil(builtIn.modelsWarning)

        // Valid `models_cache.json`: visible models load, hidden ones are skipped, Luna comes first, per-model efforts apply.
        let codexDir = f.folder.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let cacheJSON = """
        {"models":[
          {"slug":"gpt-6.2-sol","visibility":"list","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"},{"effort":"ultra"}]},
          {"slug":"codex-hidden","visibility":"hide","supported_reasoning_levels":["low"]},
          {"slug":"gpt-5.6-luna","visibility":"list","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"}]}
        ]}
        """
        try Data(cacheJSON.utf8).write(to: codexDir.appendingPathComponent("models_cache.json"))
        let cached = f.agents.availability("codex")
        XCTAssertEqual(cached.models.map(\.id), ["gpt-5.6-luna", "gpt-6.2-sol"])
        XCTAssertEqual(cached.models.first?.efforts, ["low", "medium"])
        XCTAssertNil(cached.modelsWarning)

        // Corrupt `models_cache.json`: logs and surfaces `modelsWarning` rather than silently hiding the fallback.
        try Data("{not-json".utf8).write(to: codexDir.appendingPathComponent("models_cache.json"))
        var logged: [String] = []
        var reporting = f.agents; reporting.log = { logged.append($0) }
        let fallback = reporting.availability("codex")
        XCTAssertEqual(fallback.models.first?.id, "gpt-6-luna")
        XCTAssertNotNil(fallback.modelsWarning)
        XCTAssertFalse(logged.isEmpty)
    }

    // MARK: The Agents

    func testTheAgentStartsThroughTheUsersShellOnItsName() throws {
        let f = try Fake()
        let launch = try XCTUnwrap(f.agents.launch("claude", prompt: "tidy it", shell: "/bin/zsh"))
        XCTAssertEqual(launch.executable, "/bin/zsh")
        XCTAssertEqual(Array(launch.arguments.prefix(3)), ["-l", "-i", "-c"])
        let script = launch.arguments[3]
        XCTAssertFalse(script.contains("exec "), "a shell function named claude (one that sets a proxy) must run")
        XCTAssertTrue(script.hasSuffix("claude \"$@\""), script)
        XCTAssertTrue(script.contains("$DS_CONTROL_DSCTL_DIR"), script)
        XCTAssertEqual(launch.arguments[4], "claude", "$0")
        XCTAssertTrue(launch.arguments.contains("tidy it"))
        XCTAssertTrue(launch.arguments.contains("Bash(dsctl memo *)"))
        XCTAssertTrue(launch.arguments.contains("Bash(\"/Applications/DS Control.app/Contents/MacOS/dsctl\" memo *)"))
        XCTAssertEqual(launch.arguments[launch.arguments.firstIndex(of: "--tools")! + 1], "Bash")
        XCTAssertEqual(launch.arguments[launch.arguments.firstIndex(of: "--permission-mode")! + 1], "dontAsk")
        XCTAssertEqual(launch.environment["DSCTL_AGENT"], "claude" + CLIMemoTidy.jobSuffix)
        XCTAssertEqual(launch.environment["DS_CONTROL_DSCTL_DIR"], "/Applications/DS Control.app/Contents/MacOS")
        let withOptions = try XCTUnwrap(f.agents.launch("claude", prompt: "tidy it", model: "haiku", effort: "low", shell: "/bin/zsh"))
        XCTAssertEqual(withOptions.arguments[withOptions.arguments.firstIndex(of: "--model")! + 1], "haiku")
        XCTAssertEqual(withOptions.arguments[withOptions.arguments.firstIndex(of: "--effort")! + 1], "low")
        f.dsctl = nil
        XCTAssertNil(f.agents.launch("claude", prompt: "x", shell: "/bin/zsh"))
    }

    /// Codex runs its commands in its sandbox: the job's profile lets them reach DS Control's socket and nothing else
    /// (tried with `codex sandbox` 2026-11-30), and gives them `DSCTL_AGENT`, which Codex would not pass on.
    func testCodexGetsAProfileThatReachesOnlyTheApp() throws {
        let f = try Fake()
        let launch = try XCTUnwrap(f.agents.launch("codex", prompt: "tidy it", shell: "/bin/zsh"))
        XCTAssertTrue(launch.arguments[3].hasSuffix("codex \"$@\""))
        let words = Array(launch.arguments.dropFirst(5))
        XCTAssertEqual(Array(words.prefix(3)), ["exec", "--skip-git-repo-check", "--ephemeral"])
        XCTAssertEqual(words.last, "tidy it")
        XCTAssertFalse(words.contains("--sandbox"), "--sandbox would replace the profile")
        let settings = MemoTidyAgents.codexSettings(socket: "/Users/x/Library/Application Support/DS Control/dsctl.sock")
        XCTAssertEqual(settings.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), Array(repeating: "-c", count: settings.count / 2))
        let values = settings.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        XCTAssertEqual(values, ["features.network_proxy=true", "default_permissions=\"ds-control-tidy\"", "permissions.ds-control-tidy.extends=\":workspace\"",
                                "permissions.ds-control-tidy.network.enabled=true",
                                "permissions.ds-control-tidy.network.unix_sockets={\"/Users/x/Library/Application Support/DS Control/dsctl.sock\"=\"allow\"}",
                                "shell_environment_policy.set.DSCTL_AGENT=\"codex\(CLIMemoTidy.jobSuffix)\""])
        XCTAssertTrue(words.contains(MemoTidyAgents.codexSettings()[9]), "the App's own socket")
        XCTAssertEqual(launch.environment["DSCTL_AGENT"], "codex" + CLIMemoTidy.jobSuffix)
        let withLuna = try XCTUnwrap(f.agents.launch("codex", prompt: "tidy it", model: "gpt-6-luna", effort: "low", shell: "/bin/zsh"))
        let lunaWords = Array(withLuna.arguments.dropFirst(5))
        XCTAssertEqual(lunaWords[lunaWords.firstIndex(of: "-m")! + 1], "gpt-6-luna")
        XCTAssertTrue(lunaWords.contains("model_reasoning_effort=\"low\""), "\(lunaWords)")
        XCTAssertEqual(lunaWords.last, "tidy it")
    }

    /// Only the page asks to turn it on: not the tool service, not `dsctl`.
    func testOnlyThePageTurnsItOn() throws {
        let root = Repository.root
        let sources = root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && !$0.path.contains("/Sources/DSTesting/") }   // the tests' own fakes
        let starting = try files.filter { try String(contentsOf: $0, encoding: .utf8).contains(".start(agent:") }.map(\.lastPathComponent)
        XCTAssertEqual(starting, ["PageBridge+MemoTidy.swift"])
        let writing = try files.filter { try String(contentsOf: $0, encoding: .utf8).contains("confirmed.set(") }.map(\.lastPathComponent)
        XCTAssertEqual(Set(writing), ["MemoTidy.swift", "AgentPermissions.swift"])
        for owner in ["DSAudio/MemoTidy.swift", "DSRuntime/AgentPermissions.swift"] {
            let own = try String(contentsOf: sources.appendingPathComponent(owner), encoding: .utf8)
            for forbidden in ["receive(", "RawReport", "tremor", "Timer"] { XCTAssertFalse(own.contains(forbidden), "\(owner): \(forbidden)") }
        }
    }
}

/// AC-COVER B10: `LocalStore` reads `local.json` again when the file changed, so a write never puts back what an
/// edit made outside it (the page, `dsctl`, or by hand) took away.
final class LocalStoreRereadTests: XCTestCase {
    func testAnOutsideEditIsSeenAndKept() throws {
        let dir = try ConfigFixture.directory(), file = dir.appendingPathComponent("local.json")
        let store = LocalStore()
        store.use(directory: dir.path)
        store.set("memo", "tidy", ["enabled": true, "agent": "claude"])
        XCTAssertEqual((store.value("memo", "tidy") as? [String: Any])?["agent"] as? String, "claude")
        // Edited elsewhere: off.
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        root["memo"] = ["tidy": ["agent": "claude"]]
        try JSONSerialization.data(withJSONObject: root).write(to: file, options: .atomic)
        XCTAssertNil((store.value("memo", "tidy") as? [String: Any])?["enabled"])
        // A write of another field keeps it.
        store.set("handoff", "edge", "left")
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertNil(((after["memo"] as? [String: Any])?["tidy"] as? [String: Any])?["enabled"])
        XCTAssertEqual((after["handoff"] as? [String: Any])?["edge"] as? String, "left")
    }
}
