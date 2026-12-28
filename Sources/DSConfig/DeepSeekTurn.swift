import DSBase
import Foundation

/// HARNESS: one turn with DeepSeek Harness, `dsh --profile headless --json` (0.3.0-rc.4, tried 2026-12-23).
///
/// It has no list of allowed commands, and its sandbox stops writes only. So the turn is given a shell of ours
/// (`AgentGate.script`), first on its PATH, and every other tool that reads, writes or goes out is off (`patch`).
/// `dsctl --agent-run` runs this and prints events in Codex's words, so the App reads one form.
package struct DeepSeekTurn {
    package struct Choice: Equatable { package var provider: String, model: String, effort: String? }
    /// Rows of its base profile that are tools, besides the shell and the Skills.
    static let off = ["tool-fs", "tool-fs-search", "tool-web", "tool-subagent", "tool-subagent-control", "tool-subagent-fork", "tool-agent-team",
                      "tool-workflow", "tool-jobs", "tool-todo", "tool-goal", "tool-plugin-manager", "plan-mode"]
    /// What it calls the user's own sign-in in the app, which a headless run leaves out unless told.
    static let account = ["credentials", "authorization", "deepseek-account"]

    /// The model: what was asked for, else what the user chose in the app (`desktop`, its profile's file), else its own.
    package static func choice(model: String?, effort: String?, account: Bool, desktop: String?) -> Choice {
        var found: [String: String] = [:], inside = false
        for line in (desktop ?? "").split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("- id:") { inside = text.dropFirst(5).trimmingCharacters(in: .whitespaces) == "agent-default-model"; continue }
            guard inside, let colon = text.firstIndex(of: ":") else { continue }
            found[String(text[..<colon])] = text[text.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        }
        let known = found["provider"].flatMap { $0.isEmpty ? nil : $0 }
        let now = found["model"].flatMap { Configuration.validMemoTidyModel($0) ? $0 : nil }
        let level = found["reasoningEffort"].flatMap { Configuration.memoTidyEfforts.contains($0) ? $0 : nil }
        return .init(provider: known.flatMap { Configuration.validMemoTidyModel($0) ? $0 : nil } ?? (account ? "deepseek-account" : "deepseek-official"),
                     model: model ?? now ?? "deepseek-flash", effort: effort ?? (model == nil || model == now ? level : nil))
    }

    /// The settings of this one run (`--patch`); nothing of the user's is changed.
    /// `shell`: on Windows, the program its PowerShell tool runs in place of PowerShell (`AgentDoor`).
    package static func patch(_ choice: Choice, shell: String? = nil) -> String {
        var config = "provider: \(choice.provider), model: \"\(choice.model)\""
        if let effort = choice.effort { config += ", reasoningEffort: \"\(effort)\"" }
        return (account.map { "- id: \($0)\n  disabled: false\n" } + ["- id: agent-default-model\n  config: {\(config)}\n"]
            + off.map { "- id: \($0)\n  disabled: true\n" }
            + (shell.map { ["- id: pwsh-sandbox\n  config: {pwshPath: '\($0.replacingOccurrences(of: "'", with: "''"))'}\n"] } ?? [])).joined()
    }

    package static func arguments(_ prompt: String, patch: String, thread: String?) -> [String] {
        ["--profile", "headless", "--patch", patch, "--json", "--permission-mode", "workspace-write", "--approval-policy", "never"]
            + (thread.map { ["--session-id", $0] } ?? []) + [prompt]
    }

    /// It said that the turn is complete.
    package private(set) var complete = false
    package init() {}
    /// One line of its output, as the App reads it.
    package mutating func receive(_ line: String) -> [String] {
        guard let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return [] }
        func say(_ object: [String: Any]) -> [String] {
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])).map { [String(decoding: $0, as: UTF8.self)] } ?? []
        }
        func answer(_ text: Any?) -> [String] {
            guard let text = text as? String, !text.isEmpty else { return [] }
            return say(["type": "item.completed", "item": ["type": "agent_message", "text": text]])
        }
        switch event["type"] as? String {
        case "session": return (event["sessionId"] as? String).map { say(["type": "thread.started", "thread_id": $0]) } ?? []
        case "thinking": return say(["type": "item.started", "item": ["type": "reasoning"]])
        case "text": return answer(event["text"])
        case "tool_call":
            guard let command = (event["input"] as? [String: Any])?["command"] as? String else { return [] }
            return say(["type": "item.started", "item": ["type": "command_execution", "command": command]])
        case "error": return say(["type": "turn.failed", "error": ["message": event["message"] as? String ?? "error"]])
        case "final":
            let reason = event["reason"] as? [String: Any]
            complete = reason?["kind"] as? String == "completed"
            guard complete else {
                let error = reason?["error"] as? [String: Any]
                let words = [error?["code"], error?["message"]].compactMap { $0 as? String }.joined(separator: ": ")
                return say(["type": "turn.failed", "error": ["message": words.isEmpty ? reason?["kind"] as? String ?? "error" : words]])
            }
            return answer(event["text"]) + say(["type": "turn.completed"])
        default: return []
        }
    }
}
