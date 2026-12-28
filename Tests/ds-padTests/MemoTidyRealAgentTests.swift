import Darwin
import XCTest
import DSConfig
@testable import ds_pad

/// MT-01 acceptance: one real tidy of the maintainer's 74-minute note by the real Agent, with the maintainer's settings
/// (codex, gpt-5.6-luna, effort low; or `MT01_AGENT` / `MT01_MODEL` / `MT01_EFFORT`). Only when `MT01_REAL_AGENT=1`:
/// it costs the Agent's tokens and takes minutes.
///
/// Nothing of the user's is touched: the note is a copy (`Tests/Fixtures/memo-tidy-long.md`) in a temporary notes
/// folder, the ledger, versions and the Agent's work folder are temporary, and the tool service listens on a socket of
/// its own (`AppRig`), handed to the Agent's commands through Codex's environment policy. The run's numbers go to
/// `MT01_OUT` (a JSON file) and the Agent's output to `last.log` beside it.
final class MemoTidyRealAgentTests: XCTestCase {
    func testTheLongNoteIsTidiedWithoutLosingAnything() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MT01_REAL_AGENT"] == "1" else { throw XCTSkip("set MT01_REAL_AGENT=1 to run the real Agent") }
        let agent = env["MT01_AGENT"] ?? "codex", model = env["MT01_MODEL"] ?? "gpt-5.6-luna", effort = env["MT01_EFFORT"] ?? "low"
        let rig = try AppRig(watch: false)
        defer { rig.close() }
        var cues: [String] = []
        rig.handler.cue = { cues.append($0) }   // the rig knows the tool cues only; a tidy write plays `memo-tidied`
        setenv("DS_CONTROL_TOOL_SOCKET", rig.socket, 1)
        defer { unsetenv("DS_CONTROL_TOOL_SOCKET") }

        // The note, copied.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // `MT01_NOTE`: another note with the same id (a short one tries an Agent for a few tokens).
        let source = env["MT01_NOTE"].map { URL(fileURLWithPath: $0) } ?? repo.appendingPathComponent("Tests/Fixtures/memo-tidy-long.md")
        let notes = rig.dir.appendingPathComponent("随手记", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        let name = "2026-12-10 1403 明年社区花园怎么种.md"
        try FileManager.default.copyItem(at: source, to: notes.appendingPathComponent(name))
        let id = "20261210-140317"
        let session = MemoSession.shared
        let saved = (session.store, session.versions, session.tidy, session.tidyRunner)
        defer { (session.store, session.versions, session.tidy, session.tidyRunner) = saved }
        session.store = MemoStore(folder: notes)
        session.versions = MemoVersions(root: rig.dir.appendingPathComponent("memo-versions", isDirectory: true))
        let original = try session.store.read(name).parsed.text

        // Tidying on, with the Agent confirmed, as on the maintainer's Mac.
        var stored: Any? = ["enabled": true, "agent": agent, "model": model, "effort": effort]
        let confirmed = ConfirmedValues(file: rig.dir.appendingPathComponent("confirmed.json"))
        confirmed.set(MemoTidy.confirmedKey, agent)
        let dsctl = repo.appendingPathComponent(".build/debug/dsctl").path
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: dsctl), "swift build first")
        let agents = MemoTidyAgents(home: FileManager.default.homeDirectoryForCurrentUser, skillState: { _ in nil }, dsctl: dsctl)
        let tidy = MemoTidy(environment: .init(
            confirm: { PhysicalConfirm(environment: .init(link: { nil }, forwarding: { false }, observe: { _ in {} }, now: { 0 }, every: { _, _ in {} },
                                                          emit: { _ in }, log: { _ in }, random: { _ in 0 })) },
            read: { stored }, write: { stored = $0 }, confirmed: confirmed, agents: { agents }, now: { Date() }, log: { _ in }))
        session.tidy = tidy

        let work = rig.dir.appendingPathComponent("memo-tidy", isDirectory: true)
        var emitted: [MemoTidyCue] = [], log: [String] = []
        var environment = MemoTidyRunner.Environment(
            ledger: rig.dir.appendingPathComponent("memo-tidy.json"), work: work,
            launch: { agent, prompt, model, effort in
                guard var launch = agents.launch(agent, prompt: prompt, model: model, effort: effort) else { return nil }
                // Codex hands its commands only the variables it is told to: the rig's socket too.
                if agent == "codex" {
                    launch.arguments.insert(contentsOf: ["-c", "shell_environment_policy.set.DS_CONTROL_TOOL_SOCKET=\"\(rig.socket)\""], at: launch.arguments.count - 1)
                }
                launch.environment["DS_CONTROL_TOOL_SOCKET"] = rig.socket
                return .init(executable: launch.executable, arguments: launch.arguments, environment: launch.environment)
            },
            start: { try MemoTidyRunner.spawn($0, directory: $1, log: $2, exit: $3) },
            after: { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) },
            emit: { emitted.append($0) }, raise: { _, _ in },
            find: { session.store.note(id: $0) }, now: { Date() }, log: { log.append($0); print($0) })
        environment.text = { id in session.store.note(id: id).flatMap { try? session.store.read($0.name).parsed.text } }
        environment.restore = { id, text in
            guard let name = session.store.note(id: id)?.name, let read = try? session.store.read(name) else { return false }
            return (try? session.write(name, title: read.parsed.title, tags: read.parsed.tags, text: text, modified: read.modified)) != nil
        }
        let runner = MemoTidyRunner(tidy: tidy, environment: environment)
        session.tidyRunner = runner

        let started = Date()
        XCTAssertTrue(runner.queue(id: id, name: name, repository: nil))
        runner.ready(id)
        let pages = runner.job(agent: agent + CLIMemoTidy.jobSuffix)?.pages?.count
        let end = Date().addingTimeInterval(environment.timeout + Double(pages ?? 0) * environment.pageTimeout + 60)
        while ["waiting", "running"].contains(runner.entries[id]?.state ?? ""), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }

        let entry = try XCTUnwrap(runner.entries[id])
        let now = try XCTUnwrap(session.store.note(id: id).flatMap { try? session.store.read($0.name) })
        let was = MemoTidyGate.count(original), kept = MemoTidyGate.count(now.parsed.text)
        let report: [String: Any] = [
            "agent": agent, "model": model, "effort": effort, "state": entry.state, "reason": entry.reason as Any? ?? NSNull(),
            "detail": entry.detail as Any? ?? NSNull(), "seconds": Int(Date().timeIntervalSince(started)), "pages": pages as Any? ?? NSNull(),
            "originalCharacters": MemoNote.characters(original), "tidiedCharacters": MemoNote.characters(now.parsed.text),
            "originalReal": was, "tidiedReal": kept, "percent": was == 0 ? 0 : kept * 100 / was,
            "paragraphs": [MemoNote.paragraphs(original), MemoNote.paragraphs(now.parsed.text)],
            "title": now.parsed.title, "cues": emitted.map(\.rawValue), "replyCues": cues, "log": log]
        if let out = env["MT01_OUT"] {
            let url = URL(fileURLWithPath: out)
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: url)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent().appendingPathComponent("last.log"))
            try? FileManager.default.copyItem(at: work.appendingPathComponent("last.log"), to: url.deletingLastPathComponent().appendingPathComponent("last.log"))
            try? now.parsed.text.write(to: url.deletingLastPathComponent().appendingPathComponent("tidied.md"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(entry.state, "tidied", "\(report)")
        XCTAssertGreaterThanOrEqual(Double(kept), Double(was) * MemoTidyGate.keep, "\(report)")
    }
}
