import XCTest
import Darwin
import DSConfig
@testable import DSTesting
@testable import ds_pad

/// AC-COVER B10: the tidy runner, with real processes (`/bin/sh` scripts in place of the Agent): a note waits for its
/// recording, runs alone, ends tidied, failed with why, or timed out; a note to be raised is raised after; the ledger
/// survives a restart; off stops the job.
final class MemoTidyRunnerTests: XCTestCase {
    final class Fake {
        let folder: URL
        var stored: Any? = ["enabled": true, "agent": "claude"]
        let confirmed: ConfirmedValues
        /// The script the "Agent" runs; `$0` is the prompt file.
        var script = "exit 0"
        var launches: [String] = []
        var launchedOptions: [(model: String?, effort: String?)] = []
        var emitted: [MemoTidyCue] = []
        var raised: [(name: String, repository: String)] = []
        var failed: [String] = []
        var notes: [String: (name: String, defaultTitle: Bool)] = ["20261130-100000": ("2026-11-30 1000 周会.md", true),
                                                                   "20261130-110000": ("2026-11-30 1100 买菜.md", false)]
        var timeout = 30.0
        /// MT-01: each note's text, and what was put back.
        var texts: [String: String] = [:]
        var restored: [(id: String, text: String)] = []
        lazy var tidy = MemoTidy(environment: .init(
            confirm: { PhysicalConfirm(environment: .init(link: { nil }, forwarding: { false }, observe: { _ in {} }, now: { 0 }, every: { _, _ in {} },
                                                          emit: { _ in }, log: { _ in }, random: { _ in 0 })) },
            read: { [unowned self] in stored }, write: { [unowned self] in stored = $0 }, confirmed: confirmed,
            agents: { [unowned self] in MemoTidyAgents(home: folder, skillState: { _ in nil }, dsctl: nil) }, now: { Date() }, log: { _ in }))
        lazy var environment = MemoTidyRunner.Environment(
            ledger: folder.appendingPathComponent("memo-tidy.json"), work: folder.appendingPathComponent("work", isDirectory: true),
            launch: { [unowned self] agent, prompt, model, effort in
                launches.append(prompt)
                launchedOptions.append((model, effort))
                return .init(executable: "/bin/sh", arguments: ["-c", script], environment: ["DSCTL_AGENT": agent + "-tidy"])
            },
            start: { try MemoTidyRunner.spawn($0, directory: $1, log: $2, exit: $3) },
            after: { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) },
            emit: { [unowned self] in emitted.append($0) },
            raise: { [unowned self] in raised.append(($0, $1)) },
            find: { [unowned self] in notes[$0] }, now: { Date() }, log: { _ in },
            failed: { [unowned self] in failed.append($0) }, timeout: timeout, check: 0.05,
            text: { [unowned self] in texts[$0] },
            restore: { [unowned self] id, text in restored.append((id, text)); texts[id] = text; return true })
        lazy var runner = MemoTidyRunner(tidy: tidy, environment: environment)
        init() throws {
            folder = try ConfigFixture.directory()
            confirmed = ConfirmedValues(file: folder.appendingPathComponent("confirmed.json"))
            confirmed.set(MemoTidy.confirmedKey, "claude")
        }
        func state(_ id: String) -> String? { runner.entries[id]?.state }
        /// Runs the main loop until `done` (or `seconds` pass).
        func wait(_ seconds: Double = 5, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
    }
    static let meeting = "20261130-100000", shopping = "20261130-110000"

    func testANoteWaitsForItsRecordingThenFailsWithoutWriting() throws {
        let f = try Fake()
        XCTAssertTrue(f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: nil))
        f.runner.kick()
        XCTAssertEqual(f.launches.count, 0, "the recording is still being compressed")
        XCTAssertEqual(f.state(Self.meeting), "waiting")
        f.runner.ready(Self.meeting)
        XCTAssertEqual(f.launches.count, 1)
        XCTAssertEqual(f.state(Self.meeting), "running")
        XCTAssertEqual(f.runner.job(agent: "claude-tidy")?.id, Self.meeting)
        XCTAssertNil(f.runner.job(agent: "codex-tidy"))
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.meeting]?.reason, "notWritten")
        XCTAssertEqual(f.emitted, [.failed])
        XCTAssertNil(f.runner.job(agent: "claude-tidy"))
    }

    func testATidiedNoteIsRaisedOnceTidied() throws {
        let f = try Fake()
        f.script = "sleep 0.3"
        f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: "team/app")
        f.runner.ready(Self.meeting)
        XCTAssertTrue(f.raised.isEmpty, "not before it is tidied")
        f.runner.tidied(Self.meeting)
        f.wait { f.state(Self.meeting) == "tidied" }
        XCTAssertEqual(f.state(Self.meeting), "tidied")
        XCTAssertEqual(f.raised.map(\.repository), ["team/app"])
        XCTAssertEqual(f.raised.first?.name, "2026-11-30 1000 周会.md")
        XCTAssertEqual(f.emitted, [], "the write's own reply plays memo-tidied")
        XCTAssertNil(f.runner.entries[Self.meeting]?.repository)
    }

    func testOneAtATimeOldestFirst() throws {
        let f = try Fake()
        f.script = "sleep 0.2"
        f.runner.queue(id: Self.meeting, name: "a.md", repository: nil); f.runner.ready(Self.meeting)
        f.runner.queue(id: Self.shopping, name: "b.md", repository: nil); f.runner.ready(Self.shopping)
        XCTAssertEqual(f.launches.count, 1)
        XCTAssertEqual(f.state(Self.shopping), "waiting")
        f.wait { f.state(Self.shopping) == "failed" }
        XCTAssertEqual(f.launches.count, 2)
        XCTAssertTrue(f.launches[1].contains(Self.shopping))
    }

    func testExitCodesSayWhy() throws {
        let f = try Fake()
        f.script = "exit 3"
        f.runner.queue(id: Self.meeting, name: "a.md", repository: nil); f.runner.ready(Self.meeting)
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.meeting]?.reason, "exit 3")
        f.script = "exit 127"
        f.runner.queue(id: Self.shopping, name: "b.md", repository: nil); f.runner.ready(Self.shopping)
        f.wait { f.state(Self.shopping) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.shopping]?.reason, "noCommand")
    }

    /// Claude Code's words on 2026-11-30, when its sign-in had expired: the reason says so, not "exit 1".
    func testAnAgentNotSignedInSaysSo() throws {
        let f = try Fake()
        f.script = "echo 'Failed to authenticate: OAuth session expired and could not be refreshed'; exit 1"
        f.runner.queue(id: Self.meeting, name: "a.md", repository: nil); f.runner.ready(Self.meeting)
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.meeting]?.reason, "signIn")
        XCTAssertEqual((f.runner.state["notes"] as? [String: Any]).flatMap { $0[Self.meeting] as? [String: Any] }?["agent"] as? String, "claude")
        // The same words from a run that ended well are not a sign-in failure.
        f.script = "echo 'not logged in'; exit 0"
        f.runner.queue(id: Self.shopping, name: "b.md", repository: nil); f.runner.ready(Self.shopping)
        f.wait { f.state(Self.shopping) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.shopping]?.reason, "notWritten")
    }

    func testATimeoutStopsEverythingTheJobStarted() throws {
        let f = try Fake()
        f.timeout = 0.4
        let child = f.folder.appendingPathComponent("child")
        f.script = "sleep 30 & echo $! > '\(child.path)'; wait"
        f.runner.queue(id: Self.meeting, name: "a.md", repository: nil); f.runner.ready(Self.meeting)
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.meeting]?.reason, "timeout")
        let pid = try XCTUnwrap(pid_t(String(contentsOf: child, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        f.wait(2) { kill(pid, 0) != 0 }
        XCTAssertNotEqual(kill(pid, 0), 0, "the job's own children end with it")
    }

    func testTheJobRunsAloneInItsFolderWithNoInput() throws {
        let f = try Fake()
        f.script = "echo \"$$ $(ps -o pgid= -p $$) $(pwd -P) $DSCTL_AGENT\"; cat; sleep 0.1"
        f.runner.queue(id: Self.meeting, name: "a.md", repository: nil); f.runner.ready(Self.meeting)
        f.wait { f.state(Self.meeting) == "failed" }
        let log = try String(contentsOf: f.environment.work.appendingPathComponent("last.log"), encoding: .utf8)
        let words = log.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        XCTAssertEqual(words.count, 4, log)
        XCTAssertEqual(words[0], words[1], "its own process group")
        let work = try XCTUnwrap(realpath(f.environment.work.path, nil)); defer { free(work) }
        XCTAssertEqual(words[2], String(cString: work))
        XCTAssertEqual(words[3], "claude-tidy")
        let mode = try FileManager.default.attributesOfItem(atPath: f.environment.work.appendingPathComponent("last.log").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testNothingIsQueuedWhileNotOn() throws {
        let f = try Fake()
        f.confirmed.set(MemoTidy.confirmedKey, nil)
        XCTAssertFalse(f.runner.queue(id: Self.meeting, name: "a.md", repository: "team/app"), "on in the file, not confirmed")
        f.stored = nil
        XCTAssertFalse(f.runner.queue(id: Self.meeting, name: "a.md", repository: nil))
        XCTAssertFalse(f.runner.queue(id: nil, name: "旧笔记.md", repository: nil), "a note without an id")
        XCTAssertTrue(f.runner.entries.isEmpty)
    }

    func testOffStopsTheJobAndRaisesWhatWasWaiting() throws {
        let f = try Fake()
        f.script = "sleep 30"
        f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: "team/app"); f.runner.ready(Self.meeting)
        f.runner.queue(id: Self.shopping, name: "2026-11-30 1100 买菜.md", repository: nil); f.runner.ready(Self.shopping)
        XCTAssertEqual(f.state(Self.meeting), "running")
        // Edited to off by hand: seen within two seconds.
        f.stored = ["agent": "claude"]
        f.wait(4) { f.runner.entries.isEmpty }
        XCTAssertTrue(f.runner.entries.isEmpty)
        XCTAssertEqual(f.raised.map(\.repository), ["team/app"], "raised as it is")
        XCTAssertNil(f.runner.job(agent: "claude-tidy"))
        XCTAssertEqual(f.emitted, [], "stopped, not failed")
    }

    func testTheLedgerSurvivesARestart() throws {
        let f = try Fake()
        f.script = "sleep 30"
        f.runner.queue(id: Self.meeting, name: "a.md", repository: "team/app"); f.runner.ready(Self.meeting)
        f.runner.queue(id: Self.shopping, name: "b.md", repository: nil)
        XCTAssertEqual(f.state(Self.meeting), "running")
        let ledger = try Data(contentsOf: f.environment.ledger)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: ledger) as? [String: [String: Any]])
        XCTAssertEqual(saved[Self.meeting]?["state"] as? String, "running")
        XCTAssertEqual(saved[Self.meeting]?["repository"] as? String, "team/app")
        XCTAssertEqual(saved[Self.shopping]?["state"] as? String, "waiting")
        // The App quit mid-job (its job ends with it); the ledger is as it was.
        f.runner.stop()
        try ledger.write(to: f.environment.ledger)

        // The next launch tidies both again, one at a time.
        f.script = "exit 0"
        let next = MemoTidyRunner(tidy: f.tidy, environment: f.environment)
        XCTAssertEqual(next.entries[Self.meeting]?.state, "running")
        next.resume()
        XCTAssertEqual(Set([Self.meeting, Self.shopping].compactMap { next.entries[$0]?.state }), ["running", "waiting"])
        XCTAssertEqual(next.entries[Self.meeting]?.repository, "team/app")
        f.wait { next.entries.values.allSatisfy { $0.state == "failed" } }
        XCTAssertEqual(next.entries.values.map(\.state), ["failed", "failed"])
    }

    func testFailedNotesAreTriedAgainOrResolved() throws {
        let f = try Fake()
        f.runner.queue(id: Self.meeting, name: "a.md", repository: "team/app"); f.runner.ready(Self.meeting)
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertTrue(f.raised.isEmpty, "a failed note waits for the user")
        XCTAssertFalse(f.runner.resolve(Self.shopping, raise: true))
        XCTAssertTrue(f.runner.resolve(Self.meeting, raise: true))
        XCTAssertEqual(f.raised.map(\.name), ["2026-11-30 1000 周会.md"], "by its name now")
        XCTAssertFalse(f.runner.resolve(Self.meeting, raise: true), "once")

        f.script = "sleep 0.2"
        XCTAssertEqual(f.runner.retry(), [Self.meeting])
        XCTAssertEqual(f.state(Self.meeting), "running")
        f.runner.tidied(Self.meeting)
        f.wait { f.state(Self.meeting) == "tidied" }
        XCTAssertEqual(f.raised.count, 1, "resolved: not raised again")
        XCTAssertEqual(f.runner.retry(), [])
    }

    /// 11-30 试用: the side panel and the review window ask how tidying holds a note back, so they do not say 正在提
    /// for minutes, and hear when it fails, so they do not wait for an issue that is not coming.
    func testHowTidyingHoldsBackANoteToBeRaised() throws {
        let f = try Fake()
        f.script = "sleep 0.2"
        f.runner.queue(id: Self.shopping, name: "b.md", repository: nil)
        XCTAssertNil(f.runner.hold(Self.shopping), "not to be raised")
        XCTAssertNil(f.runner.hold(nil)); XCTAssertNil(f.runner.hold("20261130-235959"))
        f.runner.queue(id: Self.meeting, name: "a.md", repository: "team/app")
        XCTAssertEqual(f.runner.hold(Self.meeting), .later, "waiting")
        f.runner.ready(Self.shopping); f.runner.ready(Self.meeting)
        f.wait { f.state(Self.meeting) == "running" }
        XCTAssertEqual(f.runner.hold(Self.meeting), .later, "running")
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertEqual(f.runner.hold(Self.meeting), .failed)
        XCTAssertEqual(f.failed, [Self.shopping, Self.meeting])
        XCTAssertTrue(f.runner.resolve(Self.meeting, raise: false))
        XCTAssertNil(f.runner.hold(Self.meeting), "the user answered")
    }

    func testANoteGoneIsLetGo() throws {
        let f = try Fake()
        f.runner.queue(id: Self.meeting, name: "a.md", repository: nil)
        f.notes[Self.meeting] = nil
        f.runner.ready(Self.meeting)
        XCTAssertNil(f.runner.entries[Self.meeting])
        XCTAssertEqual(f.launches.count, 0)
    }

    func testTidiedNotesKeptAreBounded() throws {
        let f = try Fake()
        f.script = "exit 0"
        let data = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: (0..<(MemoTidyRunner.keep + 20)).map { i in
            (String(format: "20261101-%06d", i), MemoTidyRunner.Entry(name: "\(i).md", state: "tidied", at: Double(i)))
        }))
        try data.write(to: f.environment.ledger)
        let runner = MemoTidyRunner(tidy: f.tidy, environment: f.environment)
        runner.queue(id: Self.meeting, name: "a.md", repository: nil)
        XCTAssertEqual(runner.entries.filter { $0.value.state == "tidied" }.count, MemoTidyRunner.keep)
        XCTAssertNil(runner.entries["20261101-000000"], "the oldest go")
        XCTAssertEqual(runner.entries[Self.meeting]?.state, "waiting")
    }

    func testPassesModelAndEffortAndRefusesUnsupportedOnesWithoutSilentFallback() throws {
        let f = try Fake()
        f.stored = ["enabled": true, "agent": "claude", "model": "haiku", "effort": "low"]
        f.script = "sleep 0.2"
        f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: nil)
        f.runner.ready(Self.meeting)
        XCTAssertEqual(f.launchedOptions.count, 1)
        XCTAssertEqual(f.launchedOptions.first?.model, "haiku")
        XCTAssertEqual(f.launchedOptions.first?.effort, "low")
        f.runner.tidied(Self.meeting)
        f.wait { f.state(Self.meeting) == "tidied" }

        // Incompatible model for the confirmed Agent fails explicitly instead of running the default model silently.
        f.stored = ["enabled": true, "agent": "claude", "model": "gpt-6-luna", "effort": "low"]
        f.runner.queue(id: Self.shopping, name: "2026-11-30 1100 买菜.md", repository: nil)
        f.runner.ready(Self.shopping)
        XCTAssertEqual(f.launchedOptions.count, 1, "must not launch with an incompatible model")
        XCTAssertEqual(f.state(Self.shopping), "failed")
        XCTAssertEqual(f.runner.entries[Self.shopping]?.reason, "unsupportedModel")
        XCTAssertEqual(f.runner.entries[Self.shopping]?.detail, "gpt-6-luna")
        XCTAssertEqual(f.emitted.last, .failed)

        // Incompatible effort for the confirmed Agent also fails explicitly.
        f.stored = ["enabled": true, "agent": "claude", "model": "haiku", "effort": "ultra"]
        _ = f.runner.retry()
        XCTAssertEqual(f.launchedOptions.count, 1, "must not launch with an incompatible effort")
        XCTAssertEqual(f.state(Self.shopping), "failed")
        XCTAssertEqual(f.runner.entries[Self.shopping]?.reason, "unsupportedEffort")
        XCTAssertEqual(f.runner.entries[Self.shopping]?.detail, "ultra")
    }

    // MARK: MT-01 · tidying keeps everything

    static let said = String(repeating: "明年的花园不管怎么种都会遇到一个问题，就是东边那块地排水太慢，下雨会积水。", count: 4)

    /// The Agent wrote a short text and ended: the runner looks again, puts the original back, and it failed with why.
    func testATidyThatDroppedTooMuchIsTakenBack() throws {
        let f = try Fake()
        f.texts[Self.meeting] = Self.said
        f.script = "sleep 0.3"
        f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: "team/app")
        f.runner.ready(Self.meeting)
        XCTAssertEqual(f.runner.job(agent: "claude-tidy")?.original, Self.said, "the job is held to what the note said when it started")
        XCTAssertNil(f.runner.job(agent: "claude-tidy")?.pages, "a short note is written whole")
        f.texts[Self.meeting] = "决策太慢。"
        f.runner.tidied(Self.meeting)
        f.wait { f.state(Self.meeting) == "failed" }
        XCTAssertEqual(f.runner.entries[Self.meeting]?.reason, "tooShort")
        XCTAssertEqual(f.restored.map(\.text), [Self.said])
        XCTAssertEqual(f.texts[Self.meeting], Self.said)
        XCTAssertEqual(f.emitted, [.failed], "the failure cue")
        XCTAssertEqual(f.failed, [Self.meeting], "the page asks before raising it")
        XCTAssertTrue(f.raised.isEmpty)
        XCTAssertFalse(L10n.t("cli.memo.tidy.reason.tooShort.status").hasPrefix("cli."), "the page says why in words")
    }

    func testAFaithfulTidyStaysTidied() throws {
        let f = try Fake()
        f.texts[Self.meeting] = Self.said
        f.script = "sleep 0.3"
        f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: nil)
        f.runner.ready(Self.meeting)
        f.texts[Self.meeting] = Self.said.replacingOccurrences(of: "，就是", with: "：")
        f.runner.tidied(Self.meeting)
        f.wait { f.state(Self.meeting) == "tidied" }
        XCTAssertEqual(f.state(Self.meeting), "tidied")
        XCTAssertTrue(f.restored.isEmpty)
        XCTAssertEqual(f.emitted, [])
    }

    /// A long note gets pages and more time; an Agent that stops with pages left is started again on the rest while it gets
    /// somewhere; ending with only some pages written leaves the note as it was.
    func testALongNoteGoesPageByPage() throws {
        let f = try Fake()
        let long = String(repeating: Self.said, count: 60)
        f.texts[Self.meeting] = long
        f.script = "sleep 0.3"
        f.runner.queue(id: Self.meeting, name: "2026-11-30 1000 周会.md", repository: nil)
        f.runner.ready(Self.meeting)
        let job = try XCTUnwrap(f.runner.job(agent: "claude-tidy"))
        let pages = try XCTUnwrap(job.pages)
        XCTAssertGreaterThan(pages.count, 1)
        XCTAssertTrue(f.launches[0].contains("--page <N>"), f.launches[0])
        XCTAssertTrue(f.launches[0].contains("\(pages.count) pages"), f.launches[0])
        f.runner.page(Self.meeting, page: 1, text: pages[0], title: "决策")
        XCTAssertEqual(f.runner.job(agent: "claude-tidy")?.written[1], pages[0])
        XCTAssertEqual(f.runner.job(agent: "claude-tidy")?.title, "决策")
        f.runner.page(Self.meeting, page: pages.count + 1, text: "x", title: nil)
        XCTAssertEqual(f.runner.job(agent: "claude-tidy")?.written.count, 1, "no page past the last")
        f.wait { f.state(Self.meeting) == "failed" }
        // A round that wrote a page earns another on the rest; one that wrote none ends it.
        XCTAssertEqual(f.launches.count, 2)
        XCTAssertTrue(f.launches[1].contains("already wrote pages 1 into the draft"), f.launches[1])
        XCTAssertTrue(f.launches[1].contains("--page 2."), f.launches[1])
        XCTAssertEqual(f.runner.entries[Self.meeting]?.reason, "unfinished")
        XCTAssertEqual(f.runner.entries[Self.meeting]?.detail, "1/\(pages.count)")
        XCTAssertTrue(f.restored.isEmpty, "the note was never written")
    }
}
