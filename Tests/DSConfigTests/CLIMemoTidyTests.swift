import DSBase
import XCTest
@testable import DSConfig

/// AC-COVER B10: `dsctl memo tidy …` and the tidy job, against the notes fake of `CLIMemoTests`: reading the state,
/// turning off, setting model / effort / instructions, trying failed notes again; the job held to its own note;
/// `memo write --tidied`.
extension CLIMemoTests.Host: CLIMemoTidyService {
    var memoTidyState: CLIMemoTidyState {
        CLIMemoTidyState(enabled: tidy.enabled, agent: tidy.agent, model: tidy.model, effort: tidy.effort,
                         effective: tidy.effective, instructions: tidy.instructions, agents: tidy.agents, entries: tidy.entries)
    }
    func memoTidyOff() {
        turnedOff += 1; tidy.enabled = false; tidy.effective = false
        tidy.entries.removeAll { ["waiting", "running"].contains($0.state) }
    }
    func memoTidyModel(_ model: String?) throws { tidy.model = model }
    func memoTidyEffort(_ effort: String?) throws { tidy.effort = effort }
    func memoTidyInstructions(_ text: String) throws { tidy.instructions = text }
    func memoTidyRetry() -> [String] {
        let failed = tidy.entries.filter { $0.state == "failed" }.map(\.note)
        retried += failed
        for i in tidy.entries.indices where tidy.entries[i].state == "failed" { tidy.entries[i].state = "waiting"; tidy.entries[i].reason = nil }
        return failed
    }
    func memoTidyJob(agent: String) -> CLIMemoTidyJob? {
        tidyJob.flatMap { $0.agent == agent ? CLIMemoTidyJob(id: $0.id, name: $0.name, original: tidyOriginal, pages: tidyPages, written: tidyWritten, title: tidyTitle) : nil }
    }
    func memoTidied(_ id: String) { tidied.append(id) }
    func memoTidyPage(_ id: String, page: Int, text: String, title: String?) {
        tidyWritten[page] = text
        if let title { tidyTitle = title }
    }
}

final class CLIMemoTidyTests: XCTestCase {
    typealias Host = CLIMemoTests.Host
    static let agents = [CLIMemoTidyAgent(id: "claude", available: true), CLIMemoTidyAgent(id: "codex", available: false, reason: "noSkill")]
    static let meeting = CLIMemoTests.meeting

    func on(_ host: Host, effective: Bool = true) {
        host.tidy = CLIMemoTidyState(enabled: true, agent: "claude", effective: effective, instructions: "保留口语\n不要加标题", agents: Self.agents, entries: [
            .init(note: "20261127-210512", name: Self.meeting.name, state: "running"),
            .init(note: "20261128-090000", name: CLIMemoTests.shopping.name, state: "waiting"),
            .init(note: "20261126-080000", name: "a.md", state: "failed", reason: "timeout"),
            .init(note: "20261125-080000", name: "b.md", state: "failed", reason: "exit 1"),
            .init(note: "20261124-080000", name: "c.md", state: "tidied"),
        ])
    }

    func testNotSignedInSaysHowToSignIn() {
        let host = Host()
        on(host)
        host.tidy.entries += [.init(note: "20261123-080000", name: "d.md", state: "failed", reason: "signIn", agent: "claude"),
                               .init(note: "20261122-080000", name: "e.md", state: "failed", reason: "signIn", agent: "claude")]
        let reply = host.dsctl("memo tidy")
        XCTAssertTrue(reply.text.contains("the Agent is not signed in, or its sign-in expired"), reply.text)
        XCTAssertEqual(reply.lines.filter { $0 == "Sign Claude Code in: run claude auth login in Terminal, then tidy again" }.count, 1, reply.text)
        XCTAssertEqual((reply.data["notes"] as? [[String: Any]])?.last?["agent"] as? String, "claude")
        // What Claude Code printed on 2026-11-30, and Codex's words.
        XCTAssertTrue(CLIMemoTidy.saysSignedOut("Failed to authenticate: OAuth session expired and could not be refreshed"))
        XCTAssertTrue(CLIMemoTidy.saysSignedOut("Error: Not logged in. Please run /login"))
        XCTAssertTrue(CLIMemoTidy.saysSignedOut("Your access token could not be refreshed. Please run codex login"))
        XCTAssertFalse(CLIMemoTidy.saysSignedOut("rate limit reached"))
    }

    /// Audit 11-30: `exit 1` alone said nothing. The output is read for the kind of failure, its last error line is
    /// kept, and each kind has its next step (including rejected reasoning effort).
    func testAFailureSaysWhyFromTheAgentsOwnWords() {
        // What Codex printed on 11-30: dropped connections, then the model refused.
        let codex = """
        2026-11-30T13:05:44.724430Z ERROR codex_api::endpoint::responses_websocket: failed to connect to websocket: IO error: Connection reset by peer (os error 54)
        ERROR: Reconnecting... 5/5
        ERROR: {"detail":"The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.","error":{"type":"invalid_request_error","code":"model_not_found","message":"The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account."}}
        """
        XCTAssertEqual(CLIMemoTidy.classify(codex), "model")
        XCTAssertEqual(CLIMemoTidy.lastError(codex), "The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.")
        XCTAssertEqual(CLIMemoTidy.classify("Error: Model 'claude-haiku-3-5' does not support effort levels"), "effort")
        XCTAssertEqual(CLIMemoTidy.classify("ERROR: Unsupported reasoning_effort 'ultra' for gpt-6-luna"), "effort")
        XCTAssertEqual(CLIMemoTidy.classify("ERROR codex_api: failed to connect to websocket: Connection reset by peer"), "network")
        XCTAssertEqual(CLIMemoTidy.classify("Error: Not logged in. Please run /login"), "signIn")
        XCTAssertNil(CLIMemoTidy.classify("all fine"))
        XCTAssertNil(CLIMemoTidy.lastError("all fine"))
        XCTAssertEqual(CLIMemoTidy.lastError("2026-11-30T13:05:44Z ERROR something broke"), "ERROR something broke")

        let host = Host()
        on(host)
        host.tidy.entries = [.init(note: "20261130-210453", name: "f.md", state: "failed", reason: "model",
                                   detail: "The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.", agent: "codex"),
                             .init(note: "20261130-203000", name: "h.md", state: "failed", reason: "effort",
                                   detail: "Model does not support effort", agent: "claude"),
                             .init(note: "20261130-200000", name: "g.md", state: "failed", reason: "exit 3", detail: "Error: something else", agent: "claude")]
        let reply = host.dsctl("memo tidy")
        for line in ["the Agent cannot use the model its settings name", "      It said: The 'gpt-6.2-sol' model is not supported",
                     "Codex cannot use the model its settings name: update it (npm install -g @openai/codex@latest) or pick another model there",
                     "the Agent or model does not support the chosen reasoning effort",
                     "Pick a supported reasoning effort or reset it: dsctl memo tidy effort <level|default>",
                     "      It said: Error: something else", "The last run's whole output: \(AppFolders.dataAsShown)/memo-tidy/last.log"] {
            XCTAssertTrue(reply.text.contains(line), "\(line)\n\(reply.text)")
        }
        XCTAssertEqual((reply.data["notes"] as? [[String: Any]])?.first?["detail"] as? String,
                       "The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.")
    }

    // MARK: Without the App

    func testOnlyTheAppTidies() {
        let lab = CLILab()
        for line in ["memo tidy", "memo tidy off", "memo tidy model haiku", "memo tidy effort low", "memo tidy instructions 保留口语", "memo tidy retry"] {
            XCTAssertEqual(lab.dsctl(line).code, "NEEDS_APP", line)
        }
        for line in ["memo tidy on", "memo tidy agent codex"] { XCTAssertEqual(lab.dsctl(line).code, "HUMAN_ONLY", line) }
        XCTAssertEqual(lab.writes, 0)
    }

    // MARK: Reading

    func testTheStateSaysWhatRunsAndWhy() {
        let host = Host()
        on(host)
        host.tidy.model = "haiku"; host.tidy.effort = "low"
        let reply = host.dsctl("memo tidy")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Tidy after recording: on, with Claude Code")
        XCTAssertEqual(reply.lines[1], "Model: haiku · Effort: low")
        XCTAssertEqual(reply.lines[2], "Instructions (2 lines): 保留口语")
        XCTAssertTrue(reply.text.contains("Codex"), reply.text)
        XCTAssertTrue(reply.text.contains("its DS Control Skill is not installed or not current"), reply.text)
        XCTAssertTrue(reply.text.contains("Tidying now: 20261127-210512"), reply.text)
        XCTAssertTrue(reply.text.contains("1 note waiting: 20261128-090000"), reply.text)
        XCTAssertTrue(reply.text.contains("2 notes not tidied:"), reply.text)
        XCTAssertTrue(reply.text.contains("not done in time"), reply.text)
        XCTAssertTrue(reply.text.contains("its command failed (exit 1)"), reply.text)
        XCTAssertTrue(reply.text.contains("Next: dsctl memo tidy off · dsctl memo tidy model <model|default> · dsctl memo tidy effort <level|default> · dsctl memo tidy instructions <text> · dsctl memo tidy retry"), reply.text)
        XCTAssertFalse(reply.text.contains("confirmed on the controller"), "on: nothing for the user to do")
        XCTAssertEqual(reply.data["effective"] as? Bool, true)
        XCTAssertEqual(reply.data["model"] as? String, "haiku")
        XCTAssertEqual(reply.data["effort"] as? String, "low")
        XCTAssertEqual((reply.data["notes"] as? [[String: Any]])?.count, 5)

        // Mismatched model / effort in the file are reported explicitly, never hidden.
        host.tidy.model = "gpt-6-luna"; host.tidy.effort = "ultra"
        let mismatched = host.dsctl("memo tidy")
        XCTAssertTrue(mismatched.text.contains("Warning: Claude Code does not support model gpt-6-luna"), mismatched.text)
        XCTAssertTrue(mismatched.text.contains("Warning: gpt-6-luna does not support effort ultra"), mismatched.text)
        XCTAssertEqual(mismatched.data["modelIssue"] as? String, "unsupportedModel")
        XCTAssertEqual(mismatched.data["effortIssue"] as? String, "unsupportedEffort")

        // On in the file, but not with the Agent confirmed: it does not run, and turning on is the user's.
        on(host, effective: false)
        let unconfirmed = host.dsctl("memo tidy").text
        XCTAssertTrue(unconfirmed.contains("on in the file with Claude Code, but not confirmed on the controller"), unconfirmed)
        XCTAssertTrue(unconfirmed.contains("DS Control › Snap Memo › Snap Memo settings… › Tidy after recording"), unconfirmed)

        host.tidy = CLIMemoTidyState(enabled: false, agent: nil, effective: false, instructions: "", agents: Self.agents, entries: [])
        let off = host.dsctl("memo tidy")
        XCTAssertEqual(off.lines[0], "Tidy after recording: off")
        XCTAssertEqual(off.lines[1], "Model: default · Effort: default")
        XCTAssertEqual(off.lines[2], "Instructions: none, only the fixed steps")
        XCTAssertFalse(off.text.contains("dsctl memo tidy off"), off.text)
    }

    func testStatusSaysNotesWait() {
        let host = Host()
        on(host)
        XCTAssertTrue(host.dsctl("").text.contains("2 notes waiting to be tidied: dsctl memo tidy"))
        host.tidy.entries.removeAll { $0.state != "failed" }
        XCTAssertFalse(host.dsctl("").text.contains("waiting to be tidied"))
    }

    // MARK: Writing

    func testAnAgentCanTurnItOffButNotOn() {
        let host = Host()
        on(host)
        let check = host.dsctl("memo tidy off --check")
        XCTAssertEqual(check.code, "CHECKED", check.text)
        XCTAssertEqual(host.turnedOff, 0)
        let reply = host.dsctl("memo tidy off")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.turnedOff, 1)
        XCTAssertTrue(reply.text.contains("Tidy after recording: off"), reply.text)
        XCTAssertTrue(reply.text.contains("2 notes waiting or being tidied stay as they are"), reply.text)
        XCTAssertTrue(reply.text.contains("Only the user can turn it back on: DS Control › Snap Memo"), reply.text)
        XCTAssertEqual(host.dsctl("memo tidy off").code, "UNCHANGED")
        XCTAssertEqual(host.dsctl("memo tidy on").code, "HUMAN_ONLY")
        XCTAssertEqual(host.dsctl("memo tidy agent claude").code, "HUMAN_ONLY")
        XCTAssertEqual(host.turnedOff, 1)
    }

    func testModelAndEffortValidatePerAgentWithoutSilentFallback() {
        let host = Host()
        on(host)
        // Claude Code accepts `haiku` + `low` and rejects Codex-only models or unsupported effort levels.
        let checkModel = host.dsctl("memo tidy model haiku --check")
        XCTAssertEqual(checkModel.code, "CHECKED", checkModel.text)
        XCTAssertNil(host.tidy.model)

        let setHaiku = host.dsctl("memo tidy model haiku")
        XCTAssertEqual(setHaiku.code, "OK", setHaiku.text)
        XCTAssertEqual(host.tidy.model, "haiku")
        XCTAssertTrue(setHaiku.text.contains("Model now: haiku"), setHaiku.text)
        XCTAssertTrue(setHaiku.text.contains("Undo: dsctl memo tidy model default"), setHaiku.text)
        XCTAssertEqual(host.dsctl("memo tidy model haiku").code, "UNCHANGED")

        let setLow = host.dsctl("memo tidy effort low")
        XCTAssertEqual(setLow.code, "OK", setLow.text)
        XCTAssertEqual(host.tidy.effort, "low")
        XCTAssertTrue(setLow.text.contains("Reasoning effort now: low"), setLow.text)
        XCTAssertTrue(setLow.text.contains("Undo: dsctl memo tidy effort default"), setLow.text)

        let rejectCodexModel = host.dsctl("memo tidy model gpt-6-luna")
        XCTAssertEqual(rejectCodexModel.code, "BAD_VALUE", rejectCodexModel.text)
        XCTAssertTrue(rejectCodexModel.text.contains("Claude Code cannot use model gpt-6-luna"), rejectCodexModel.text)
        XCTAssertTrue(rejectCodexModel.text.contains("haiku"), rejectCodexModel.text)
        XCTAssertEqual(host.tidy.model, "haiku", "unchanged on refusal")

        let rejectUltraOnClaude = host.dsctl("memo tidy effort ultra")
        XCTAssertEqual(rejectUltraOnClaude.code, "BAD_VALUE", rejectUltraOnClaude.text)
        XCTAssertTrue(rejectUltraOnClaude.text.contains("Supported levels: low, medium, high, xhigh, max, default"), rejectUltraOnClaude.text)
        XCTAssertEqual(host.tidy.effort, "low")

        // Switch fixture to Codex: accepts `gpt-6-luna`, rejects bare `luna` with helpful Luna slug suggestions,
        // rejects Claude aliases, and enforces `gpt-6-luna`'s per-model effort cap (no `ultra`).
        host.tidy.agent = "codex"; host.tidy.model = nil; host.tidy.effort = "ultra"
        let bareLuna = host.dsctl("memo tidy model luna")
        XCTAssertEqual(bareLuna.code, "BAD_VALUE", bareLuna.text)
        XCTAssertTrue(bareLuna.text.contains("gpt-6-luna, gpt-5.6-luna"), bareLuna.text)

        let rejectHaikuOnCodex = host.dsctl("memo tidy model haiku")
        XCTAssertEqual(rejectHaikuOnCodex.code, "BAD_VALUE", rejectHaikuOnCodex.text)

        let setLuna = host.dsctl("memo tidy model gpt-6-luna")
        XCTAssertEqual(setLuna.code, "OK", setLuna.text)
        XCTAssertEqual(host.tidy.model, "gpt-6-luna")
        XCTAssertTrue(setLuna.text.contains("Warning: gpt-6-luna does not support effort ultra"), "warns instead of silently changing effort")
        XCTAssertEqual(host.tidy.effort, "ultra")

        let rejectUltraOnLuna = host.dsctl("memo tidy effort ultra")
        XCTAssertEqual(rejectUltraOnLuna.code, "BAD_VALUE", rejectUltraOnLuna.text)

        let clearEffort = host.dsctl("memo tidy effort default")
        XCTAssertEqual(clearEffort.code, "OK", clearEffort.text)
        XCTAssertNil(host.tidy.effort)

        let clearModel = host.dsctl("memo tidy model default")
        XCTAssertEqual(clearModel.code, "OK", clearModel.text)
        XCTAssertNil(host.tidy.model)

        // Flag-like or whitespace model names are rejected.
        XCTAssertEqual(host.dsctl("memo tidy model '--evil'").code, "USAGE")
        XCTAssertEqual(host.dsctl("memo tidy model -- -evil").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("memo tidy model 'bad model'").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("memo tidy model").code, "USAGE")
        XCTAssertEqual(host.dsctl("memo tidy effort").code, "USAGE")
    }

    func testInstructionsAreWordsOrAFile() {
        let host = Host()
        on(host)
        let one = host.dsctl("memo tidy instructions 保留口语，只改错字")
        XCTAssertEqual(one.code, "OK", one.text)
        XCTAssertEqual(host.tidy.instructions, "保留口语，只改错字")
        XCTAssertTrue(one.text.contains("Instructions now (1 line): 保留口语，只改错字"), one.text)
        XCTAssertTrue(one.text.contains("They were: 保留口语 ⏎ 不要加标题"), "the old lines are shown, to write back")
        XCTAssertTrue(one.text.contains("Undo: dsctl memo tidy instructions --file <file>"), one.text)
        let again = host.dsctl("memo tidy instructions 换行分段")
        XCTAssertTrue(again.text.contains("Undo: dsctl memo tidy instructions '保留口语，只改错字'"), again.text)
        XCTAssertEqual(host.dsctl("memo tidy instructions 换行分段").code, "UNCHANGED")

        let file = host.dsctl("memo tidy instructions --file -", lines: ["  第一条", "第二条", ""])
        XCTAssertEqual(file.code, "OK", file.text)
        XCTAssertEqual(host.tidy.instructions, "第一条\n第二条")
        XCTAssertTrue(file.text.contains("Instructions now (2 lines): 第一条"), file.text)

        let cleared = host.dsctl("memo tidy instructions none")
        XCTAssertEqual(host.tidy.instructions, "")
        XCTAssertTrue(cleared.text.contains("Instructions: none"), cleared.text)
        XCTAssertTrue(cleared.text.contains("Undo: dsctl memo tidy instructions --file <file>"), cleared.text)

        XCTAssertEqual(host.dsctl("memo tidy instructions --file -", lines: [String(repeating: "长", count: 1400)]).code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("memo tidy instructions").code, "USAGE")
        XCTAssertEqual(host.dsctl("memo tidy instructions x --check").code, "CHECKED")
        XCTAssertEqual(host.tidy.instructions, "")
    }

    func testFailedNotesAreTriedAgain() {
        let host = Host()
        on(host, effective: false)
        XCTAssertEqual(host.dsctl("memo tidy retry").code, "TIDY_OFF")
        on(host)
        XCTAssertEqual(host.dsctl("memo tidy retry --check").code, "CHECKED")
        XCTAssertEqual(host.retried, [])
        let reply = host.dsctl("memo tidy retry")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.retried, ["20261126-080000", "20261125-080000"])
        XCTAssertTrue(reply.text.contains("2 notes will be tidied again: 20261126-080000, 20261125-080000"), reply.text)
        XCTAssertTrue(reply.text.contains("See how it goes: dsctl memo tidy"), reply.text)
        XCTAssertEqual(host.dsctl("memo tidy retry").code, "UNCHANGED")
    }

    // MARK: The tidy job

    func testTheJobReadsAndWritesItsOwnNoteOnly() {
        let host = Host()
        on(host)
        let job = "claude-tidy"
        XCTAssertEqual(host.dsctl("memo note 20261127-210512", agent: job).code, "TIDY_ONLY", "no job running yet")
        host.tidyJob = (job, "20261127-210512", Self.meeting.name)
        XCTAssertEqual(host.dsctl("memo note 20261127-210512", agent: job).code, "OK")
        XCTAssertEqual(host.dsctl("memo note \"2026-11-27 2105 周会\"", agent: job).code, "OK", "by file name too")
        XCTAssertEqual(host.dsctl("memo versions 20261127-210512", agent: job).code, "OK")
        XCTAssertEqual(host.dsctl("help memo write", agent: job).code, "OK")
        for line in ["memo note 20261128-090000", "memo notes", "memo", "keys", "bind l1+cross keys cmd+t", "memo tidy off",
                     "memo tidy model haiku", "memo tidy effort low",
                     "memo remove 20261127-210512", "memo raise 20261127-210512 --to team/app", "memo undo 20261127-210512"] {
            XCTAssertEqual(host.dsctl(line, agent: job).code, "TIDY_ONLY", line)
        }
        let other = host.dsctl("memo note 20261128-090000", agent: job)
        XCTAssertTrue(other.text.contains("This job tidies note 20261127-210512 only"), other.text)
        let refused = host.dsctl("keys", agent: job)
        XCTAssertTrue(refused.text.contains("Read: dsctl memo note 20261127-210512"), refused.text)
        XCTAssertEqual(host.turnedOff, 0)
        XCTAssertEqual(host.removed, [])
        // Another Agent name is not held, and the job's own name in another job is refused.
        XCTAssertEqual(host.dsctl("memo notes", agent: "claude").code, "OK")
        XCTAssertEqual(host.dsctl("memo note 20261127-210512", agent: "codex-tidy").code, "TIDY_ONLY")
    }

    func testTheJobMarksItsNoteTidied() {
        let host = Host()
        on(host)
        let write = "memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123 --tidied"
        let text = ["第一段。", "", "![](图片/a.png) 第二段", "[合同](附件/合同.pdf)"]
        // Only the job of this note may say it is tidied.
        XCTAssertEqual(host.dsctl(write, lines: text).code, "TIDY_ONLY")
        XCTAssertEqual(host.dsctl(write, lines: text, agent: "claude").code, "TIDY_ONLY")
        XCTAssertEqual(host.writes.count, 0)

        host.tidyJob = ("claude-tidy", "20261127-210512", Self.meeting.name)
        let check = host.dsctl(write + " --check", lines: text, agent: "claude-tidy")
        XCTAssertEqual(check.code, "CHECKED", check.text)
        XCTAssertEqual(host.tidied, [])

        // The user named this note: the title stays.
        let reply = host.dsctl(write + " --title 周会纪要", lines: text, agent: "claude-tidy")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.cue, MemoTidyCueName.tidied)
        XCTAssertEqual(host.tidied, ["20261127-210512"])
        XCTAssertEqual(host.writes.last?.title, "周会")
        XCTAssertTrue(reply.text.contains("Title kept: the user named this note “周会”"), reply.text)
        XCTAssertTrue(reply.text.contains("Marked tidied"), reply.text)
        let marked = try! XCTUnwrap(reply.lines.firstIndex(of: "Marked tidied"))
        XCTAssertTrue(reply.lines[marked + 1].hasPrefix("Undo:"), "before the undo line: \(reply.text)")

        // Nothing to change: still marked tidied.
        let since = host.note("20261127-210512")!.modified
        let same = host.dsctl("memo write 20261127-210512 --file - --unchanged-since \(CLIMemoTidyTests.stamp(since)) --tidied", lines: text, agent: "claude-tidy")
        XCTAssertEqual(same.code, "OK", same.text)
        XCTAssertEqual(same.cue, MemoTidyCueName.tidied)
        XCTAssertEqual(host.tidied.count, 2)
        XCTAssertEqual(same.lines.last, "Marked tidied")
    }

    /// `2026-11-30T10:01:00.000` for ms since 1970, in UTC.
    static func stamp(_ ms: Double) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
}
