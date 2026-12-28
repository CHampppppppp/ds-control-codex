import DSBase
import Foundation

/// HARNESS: one turn with ZCode, over its `app-server` (one JSON message per line; ZCode 0.18.4, tried 2026-12-23).
///
/// Its `-p` cannot be used: it runs every command unasked, or none, and has no switch for the model. The server takes
/// the model and the effort, and in its `build` mode asks its client before each command, file or tool that changes
/// something: here only `AgentGate`'s commands are let through. (Its tool allow-list is not used: a tool named there is
/// never asked about.) `dsctl --agent-run` runs this and prints events in Codex's words, so the App reads one form.
///
/// Nothing here starts a process: lines come in (`receive`), lines go out.
package struct ZCodeTurn {
    package struct Step {
        /// For the server.
        package var send: [String] = []
        /// For the App.
        package var out: [String] = []
        /// The turn is over: the exit code.
        package var done: Int32?
    }
    /// Tools a turn has no use for: they read files or the web without asking, or wait for a person.
    package static let without = ["Read", "Write", "Edit", "WebFetch", "WebSearch", "Agent", "AskUserQuestion", "EnterPlanMode", "ExitPlanMode",
                                  "SendMessage", "CreateSession", "ForkSession", "SendToSession", "ListSessions", "ReadSession", "WaitSessions",
                                  "InterruptSession", "RenameSession", "CronCreate", "CronUpdate", "CronDelete", "CronList"]

    private let prompt: String, folder: String, model: String?, effort: String?, thread: String?, scope: AgentGate.Scope, dsctl: String, bash: String?
    private var session: String?, said = ""
    private enum Ask: Int { case open = 1, model, listen, send }

    /// `bash`: on Windows, Git's. ZCode is told to use it: `AgentGate` reads a command as bash does, and ZCode would take
    /// `cmd` where it finds no Git.
    package init(prompt: String, folder: String, model: String?, effort: String?, thread: String?, scope: AgentGate.Scope, dsctl: String, bash: String? = nil) {
        self.bash = bash
        self.prompt = prompt; self.folder = folder; self.model = model; self.effort = effort; self.thread = thread
        self.scope = scope; self.dsctl = dsctl
    }

    private static func line(_ object: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
    private func ask(_ id: Ask, _ method: String, _ params: [String: Any]) -> String { Self.line(["id": id.rawValue, "method": method, "params": params]) }
    private static func failed(_ message: String) -> Step {
        Step(out: [line(["type": "turn.failed", "error": ["message": message]])], done: 1)
    }

    package func start() -> Step {
        var params: [String: Any] = ["workspace": ["workspacePath": folder, "workspaceKey": folder], "toolDenylist": Self.without]
        if let thread { params["sessionId"] = thread } else { params["mode"] = "build"; params["titleGenerationEnabled"] = false }
        return Step(send: [ask(.open, thread == nil ? "session/create" : "session/resume", params)])
    }

    package mutating func receive(_ line: String) -> Step {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return Step() }
        let params = message["params"] as? [String: Any] ?? [:]
        if let method = message["method"] as? String {
            if let id = message["id"] { return Step(send: [answer(id, method, params)]) }
            return method == "session/event" ? event(params) : Step()
        }
        guard let id = (message["id"] as? Int).flatMap(Ask.init) else { return Step() }
        if let error = message["error"] as? [String: Any] { return Self.failed(error["message"] as? String ?? "error") }
        return next(after: id, message["result"] as? [String: Any] ?? [:])
    }

    private mutating func next(after id: Ask, _ result: [String: Any]) -> Step {
        switch id {
        case .open:
            let opened = result["session"] as? [String: Any] ?? [:]
            guard let session = opened["sessionId"] as? String else { return Self.failed("ZCode opened no session") }
            // Without this every command would run unasked.
            guard opened["mode"] as? String == "build" else { return Self.failed("ZCode did not take its build mode") }
            self.session = session
            var step = Step(out: [Self.line(["type": "thread.started", "thread_id": session])])
            let settings = (result["settings"] as? [String: Any])?["model"] as? [String: Any] ?? [:]
            guard let have = settings["available"] as? [[String: Any]], !have.isEmpty else {
                return Step(out: step.out + Self.failed("not logged in: ZCode has no model for its command line").out, done: 1)
            }
            guard let chosen = selection(have, now: settings["current"] as? [String: Any] ?? opened["model"] as? [String: Any]) else {
                return Step(out: step.out + Self.failed("model not found in ZCode: \(model ?? "")").out, done: 1)
            }
            step.send = [ask(.model, "session/setModel", ["sessionId": session, "model": chosen])]
            return step
        case .model: return Step(send: [listen()])
        case .listen: return Step(send: [ask(.send, "session/send", ["sessionId": session ?? "", "content": prompt])])
        case .send: return Step()
        }
    }
    private func listen() -> String { ask(.listen, "session/subscribe", ["sessionId": session ?? "", "deliveryKind": "desktop-continuous"]) }

    /// The model by its name among those this sign-in has, the current one's provider first. Always set: a session is
    /// opened without its level, and ZCode answers nothing until it has one.
    private func selection(_ have: [[String: Any]], now: [String: Any]?) -> [String: Any]? {
        let first = (have[0]["ref"] as? [String: Any])?["modelId"] as? String
        guard let name = model ?? now?["modelId"] as? String ?? first else { return nil }
        let fits = have.filter { (($0["ref"] as? [String: Any])?["modelId"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }
        let found = fits.first { ($0["ref"] as? [String: Any])?["providerId"] as? String == now?["providerId"] as? String } ?? fits.first
        guard let found, var ref = found["ref"] as? [String: Any] else { return nil }
        let kept = (now?["options"] as? [String: Any])?["reasoningLevel"] as? String, same = now?["modelId"] as? String == ref["modelId"] as? String
        // "Off" has another name there.
        let level = effort.map { $0 == "off" ? "disabled" : $0 } ?? (same ? kept : nil) ?? (found["reasoning"] as? [String: Any])?["defaultLevel"] as? String
        if let level { ref["options"] = ["reasoningLevel": level] }
        return ref
    }

    /// What the server asks its client. Only a command that `AgentGate` allows gets a yes.
    private func answer(_ id: Any, _ method: String, _ params: [String: Any]) -> String {
        if method == "session/requestRuntimePreferences", let bash {
            // The rest is what it takes itself when its client does not answer this.
            return Self.line(["id": id, "result": ["nativeSearchEnhancementsEnabled": true, "integratedTerminalShell":
                ["mode": "shell", "dialect": "git-bash", "id": "ds-control", "label": "Git Bash", "path": bash]]])
        }
        guard method == "interaction/requestPermission" else {
            return Self.line(["id": id, "error": ["code": -32601, "message": "not supported"]])
        }
        let input = params["input"] as? [String: Any]
        let allowed = params["toolName"] as? String == "Bash" && input?["run_in_background"] as? Bool != true
            && (input?["command"] as? String).map { AgentGate.allows($0, scope, dsctl: dsctl) } == true
        return Self.line(["id": id, "result": allowed ? ["decision": "allow"] : ["decision": "deny", "reason": AgentGate.refusal(scope)]])
    }

    private mutating func event(_ params: [String: Any]) -> Step {
        guard params["sessionId"] as? String == session else { return Step() }
        let payload = params["payload"] as? [String: Any] ?? [:]
        func item(_ type: String, _ item: [String: Any]) -> Step { Step(out: [Self.line(["type": type, "item": item])]) }
        switch params["type"] as? String {
        case "model.streaming":
            switch payload["kind"] as? String {
            case "start": said = ""
            case "text_delta":
                said += payload["delta"] as? String ?? ""
                return item("item.completed", ["type": "agent_message", "text": said])
            case "reasoning_delta": return item("item.started", ["type": "reasoning"])
            default: break
            }
        case "tool.updated" where payload["kind"] as? String == "scheduled":
            if let command = (payload["input"] as? [String: Any])?["command"] as? String { return item("item.started", ["type": "command_execution", "command": command]) }
        case "permission.requested":
            if let command = (payload["input"] as? [String: Any])?["command"] as? String { return item("item.started", ["type": "command_execution", "command": command]) }
        case "turn.completed":
            var step = Step(done: 0)
            if let answer = payload["response"] as? String, !answer.isEmpty { step.out = item("item.completed", ["type": "agent_message", "text": answer]).out }
            step.out.append(Self.line(["type": "turn.completed"]))
            return step
        case "turn.failed": return Self.failed((payload["error"] as? [String: Any])?["message"] as? String ?? "error")
        default: break
        }
        return Step()
    }
}
