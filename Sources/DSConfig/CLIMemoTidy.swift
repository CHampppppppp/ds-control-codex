import DSBase
import Foundation

/// AC-COVER B10: 录完自动整理 from the command line. Once a recording is saved, the App starts the Agent the user chose
/// (Claude Code, Codex, ZCode or DeepSeek Harness) by itself to tidy the note through `dsctl memo`. Turning it on and choosing the Agent are the
/// user's, confirmed on the controller (`CLIHumanOnly` `memo-tidy`); an Agent may read it, turn it off, choose the
/// model and reasoning effort within the chosen Agent, change the instructions and try the failed notes again.
///
/// The tidy job runs as `<agent>-tidy` (`DSCTL_AGENT`). While it runs, the engine takes from that name only `memo note`,
/// `memo versions` and `memo write` of the note it was started for (`gate`), and only that job may mark the note tidied
/// (`memo write --tidied`).
package enum CLIMemoTidy {
    static let commands: [CLICommand] = [
        .read("memo tidy", "dsctl memo tidy", most: 0, readsFile: false) { c in try show(c) },
        .act("memo tidy off", "dsctl memo tidy off [--check]", options: ["--check"], most: 0, readsFile: false) { c, done in done(try off(c)) },
        .act("memo tidy model", "dsctl memo tidy model <model|default> [--check]", options: ["--check"], most: 1,
             readsFile: false) { c, done in done(try model(c)) },
        .act("memo tidy effort", "dsctl memo tidy effort <level|default> [--check]", options: ["--check"], most: 1,
             readsFile: false) { c, done in done(try effort(c)) },
        .act("memo tidy instructions", "dsctl memo tidy instructions <text>|none | --file <file|-> [--check]", options: ["--file", "--check"],
             readsFile: false) { c, done in done(try instructions(c)) },
        .act("memo tidy retry", "dsctl memo tidy retry [--check]", options: ["--check"], most: 0, readsFile: false) { c, done in done(try retry(c)) },
    ]

    static func service(_ c: CLICall) throws -> CLIMemoTidyService { try c.service(CLIMemoTidyService.self, for: L10n.t("cli.memo.tidy.what.label")) }

    /// What the tidy job's Agent name ends with.
    package static let jobSuffix = "-tidy"
    /// The commands the tidy job may run, on its own note only.
    static let jobCommands: Set<String> = ["memo note", "memo versions", "memo write"]

    /// AC-COVER B10: a call from a tidy job (`claude-tidy`) runs only on its own note, and only to read it, list its
    /// versions or write it once; anything else is refused before it is looked at.
    static func gate(_ args: CLIArgs, agent: String, host: CLIHost) throws {
        guard agent.hasSuffix(jobSuffix) else { return }
        let said = [args.command] + args.words
        if args.command == "help" { return }
        guard let job = (host as? CLIMemoTidyService)?.memoTidyJob(agent: agent) else {
            throw CLIProblem("TIDY_ONLY", subject: agent, [L10n.t("cli.memo.tidy.noJob.error", ["agent": agent])])
        }
        let quoted = CLISpell.quoted(job.id)
        guard let command = CLICommands.find(args.command, args.words), jobCommands.contains(command.name) else {
            throw CLIProblem("TIDY_ONLY", subject: said.joined(separator: " "), [L10n.t("cli.memo.tidy.only.error"),
                             L10n.t("cli.memo.tidy.only.hint", ["read": "dsctl memo note " + quoted, "write": "dsctl memo write " + quoted + " --file - --unchanged-since <time> --tidied"])])
        }
        let word = said.dropFirst(command.path.count).first ?? ""
        guard word == job.id || word == job.name || word + ".md" == job.name else {
            throw CLIProblem("TIDY_ONLY", subject: word, [L10n.t("cli.memo.tidy.otherNote.error", ["note": job.id])])
        }
    }

    /// `memo write … --tidied`: only the tidy job of this note says it is done.
    static func tidiedBy(_ c: CLICall, _ n: CLIMemoNote) throws -> (service: CLIMemoTidyService, job: CLIMemoTidyJob)? {
        guard c.args.flags.contains("--tidied") else { return nil }
        let tidy = try service(c)
        guard let job = job(c, n) else {
            throw CLIProblem("TIDY_ONLY", subject: "--tidied", [L10n.t("cli.memo.tidy.tidiedOnly.error")])
        }
        return (tidy, job)
    }
    /// The tidy job calling, when it is on this note.
    static func job(_ c: CLICall, _ n: CLIMemoNote) -> CLIMemoTidyJob? {
        guard let agent = c.request.agent, agent.hasSuffix(jobSuffix), let tidy = c.host as? CLIMemoTidyService,
              let job = tidy.memoTidyJob(agent: agent), job.id == n.handle || job.name == n.name else { return nil }
        return job
    }

    /// MT-01: SHORT, when a tidy write keeps too little of what it tidies (`MemoTidyGate`): by how much, and where it
    /// stops following the original. `page` names the page on the long route.
    static func short(_ s: MemoTidyGate.Shortfall, page: Int? = nil) -> CLIProblem {
        var values: [String: Any] = ["percent": s.percent, "now": s.tidied, "was": s.original, "keep": Int(MemoTidyGate.keep * 100)]
        if let page { values["page"] = page }
        var lines = [L10n.t(page == nil ? "cli.memo.tidy.short.error" : "cli.memo.tidy.shortPage.error", values)]
        if let at = s.at, let words = s.words { lines.append(L10n.t("cli.memo.tidy.shortAt.hint", ["at": at, "words": words])) }
        lines.append(L10n.t("cli.memo.tidy.shortFix.hint"))
        return CLIProblem("SHORT", subject: page.map { "--page \($0)" } ?? "--tidied", lines)
    }

    // MARK: Agent models & efforts

    /// Built-in model presets per Agent (lightweight models such as Haiku and Luna first). Codex replaces this list
    /// with `~/.codex/models_cache.json` when present and valid.
    package static func defaultModels(for agent: String) -> [CLIMemoTidyModel] {
        switch agent {
        case "claude":
            return [.init(id: "haiku"), .init(id: "sonnet"), .init(id: "fable"), .init(id: "opus")]
        case "codex":
            let standardEfforts = ["low", "medium", "high", "xhigh", "max"]
            return [.init(id: "gpt-6-luna", efforts: standardEfforts),
                    .init(id: "gpt-5.6-luna", efforts: standardEfforts),
                    .init(id: "gpt-6.2-sol"),
                    .init(id: "gpt-5.6-sol")]
        // The ones its command line has (ZCode 0.18.4 with a Coding Plan; GLM-5.2 through a provider of one's own).
        case "zcode": return [.init(id: "GLM-5.3-Flash"), .init(id: "GLM-5.4"), .init(id: "GLM-5.3"), .init(id: "GLM-5.2", efforts: ["off", "high", "max"])]
        case "deepseek": return [.init(id: "deepseek-flash"), .init(id: "deepseek-v4-pro")]
        default:
            return []
        }
    }

    package static func defaultEfforts(for agent: String) -> [String] {
        switch agent {
        case "claude": return ["low", "medium", "high", "xhigh", "max"]
        case "codex": return Configuration.memoTidyEfforts.filter { $0 != "off" }
        case "zcode": return ["low", "high", "max"]
        case "deepseek": return ["off", "low", "high", "max"]
        default: return Configuration.memoTidyEfforts
        }
    }

    /// Reasoning effort levels supported for `(agent, model)`. When the chosen model lists its own levels, those narrow
    /// the Agent's levels; when no Agent is chosen yet, all known levels are accepted.
    package static func supportedEfforts(agent: String?, model: String?, agents: [CLIMemoTidyAgent] = []) -> [String] {
        guard let agent else { return Configuration.memoTidyEfforts }
        let info = agents.first { $0.id == agent } ?? CLIMemoTidyAgent(id: agent, available: false)
        if let model, let match = info.models.first(where: { $0.id.caseInsensitiveCompare(model) == .orderedSame }),
           let specific = match.efforts, !specific.isEmpty {
            return specific
        }
        return info.efforts
    }

    private static let claudeAliases: Set<String> = ["haiku", "sonnet", "fable", "opus"]
    private static let codexPrefixes = ["gpt-", "o1", "o3", "o4", "codex-"]

    /// Non-nil reason (`"unsupportedModel"`) when `model` is invalid or belongs to a different Agent family (or is bare
    /// `"luna"`, which Codex requires as a full slug such as `gpt-6-luna`). Custom valid model slugs return nil so newly
    /// released models work without an App update.
    package static func modelIssue(agent: String?, model: String?, agents: [CLIMemoTidyAgent] = []) -> String? {
        guard let model, !model.isEmpty else { return nil }
        guard Configuration.validMemoTidyModel(model) else { return "unsupportedModel" }
        let lower = model.lowercased()
        if lower == "luna" { return "unsupportedModel" }
        switch agent {
        case "claude":
            if codexPrefixes.contains(where: { lower.hasPrefix($0) }) { return "unsupportedModel" }
        case "codex":
            if claudeAliases.contains(lower) || lower.hasPrefix("claude-") { return "unsupportedModel" }
        case "zcode", "deepseek":
            let other = agent == "zcode" ? "deepseek-" : "glm-"
            if claudeAliases.contains(lower) || (codexPrefixes + ["claude-", other]).contains(where: { lower.hasPrefix($0) }) { return "unsupportedModel" }
        default:
            break
        }
        return nil
    }

    /// Non-nil reason (`"unsupportedEffort"`) when `effort` is not supported by `agent` (and `model`, when known).
    package static func effortIssue(agent: String?, model: String?, effort: String?, agents: [CLIMemoTidyAgent] = []) -> String? {
        guard let effort, !effort.isEmpty else { return nil }
        guard Configuration.memoTidyEfforts.contains(effort) else { return "unsupportedEffort" }
        let allowed = supportedEfforts(agent: agent, model: model, agents: agents)
        return allowed.contains(effort) ? nil : "unsupportedEffort"
    }

    static func modelSuggestions(agent: String?, typed: String, agents: [CLIMemoTidyAgent]) -> [String] {
        let lower = typed.lowercased()
        let candidates: [String]
        if let agent {
            let info = agents.first { $0.id == agent } ?? CLIMemoTidyAgent(id: agent, available: false)
            candidates = info.models.map(\.id)
        } else {
            candidates = Configuration.memoTidyAgents.flatMap { id in (agents.first { $0.id == id } ?? CLIMemoTidyAgent(id: id, available: false)).models.map(\.id) }
        }
        let matching = candidates.filter { $0.lowercased().contains(lower) }
        return matching.isEmpty ? candidates : matching
    }

    // MARK: Reading

    static func agentName(_ id: String) -> String { L10n.of("cli.memo.tidy.agent", id + ".name", fallback: id) }

    /// `memo tidy`: on or off, with which Agent, model, effort and instructions, which Agents can run here, and the notes.
    static func show(_ c: CLICall) throws -> CLIReply {
        let s = try service(c).memoTidyState
        var lines: [String] = []
        if s.effective, let agent = s.agent { lines.append(L10n.t("cli.memo.tidy.on.status", ["agent": agentName(agent)])) }
        else if s.enabled { lines.append(L10n.t("cli.memo.tidy.unconfirmed.status", ["agent": s.agent.map(agentName) ?? "-"])) }
        else { lines.append(L10n.t("cli.memo.tidy.off.status")) }
        let modelShown = s.model ?? L10n.t("cli.memo.tidy.defaultValue.label")
        let effortShown = s.effort ?? L10n.t("cli.memo.tidy.defaultValue.label")
        lines.append(L10n.t("cli.memo.tidy.options.status", ["model": modelShown, "effort": effortShown]))
        if s.modelIssue != nil, let model = s.model {
            lines.append(L10n.t("cli.memo.tidy.unsupportedModel.status", ["agent": s.agent.map(agentName) ?? "Agent", "model": model]))
        }
        if s.effortIssue != nil, let effort = s.effort {
            let target = s.model ?? s.agent.map(agentName) ?? "Agent"
            lines.append(L10n.t("cli.memo.tidy.unsupportedEffort.status", ["target": target, "effort": effort]))
        }
        lines.append(s.instructions.isEmpty ? L10n.t("cli.memo.tidy.noInstructions.status")
                                            : L10n.t("cli.memo.tidy.instructions.status", ["count": s.instructions.split(separator: "\n").count, "first": firstLine(s.instructions)]))
        lines.append(L10n.t("cli.memo.tidy.agents.status"))
        lines += CLIText.columns(s.agents.map { a in
            [agentName(a.id), a.available ? L10n.t("cli.memo.tidy.ready.status") : L10n.of("cli.memo.tidy.reason", (a.reason ?? "noCommand") + ".status", fallback: a.reason ?? "")]
        }, indent: "  ")
        for a in s.agents {
            if let warning = a.modelsWarning {
                lines.append("  " + L10n.t("cli.memo.tidy.modelsFallback.status", ["agent": agentName(a.id), "reason": warning]))
            }
        }
        if let running = s.entries.first(where: { $0.state == "running" }) { lines.append(L10n.t("cli.memo.tidy.running.status", ["note": running.note])) }
        let waiting = s.entries.filter { $0.state == "waiting" }, failed = s.entries.filter { $0.state == "failed" }
        if !waiting.isEmpty { lines.append(L10n.t("cli.memo.tidy.waiting.status", ["count": waiting.count, "notes": waiting.prefix(5).map(\.note).joined(separator: ", ")])) }
        if !failed.isEmpty {
            lines.append(L10n.t("cli.memo.tidy.failed.status", ["count": failed.count]))
            for entry in failed.prefix(5) {
                lines += CLIText.columns([[entry.note, reason(entry.reason)]], indent: "  ")
                if let detail = entry.detail, !detail.isEmpty { lines.append("      " + L10n.t("cli.memo.tidy.detail.status", ["line": detail])) }
            }
            // One next step per kind of failure, for each Agent it happened to (audit 11-30: `exit 1` alone said nothing).
            for agent in agents(failed, ["signIn"]) {
                lines.append(signIn[agent].map { L10n.t("cli.memo.tidy.signIn.hint", ["agent": agentName(agent), "command": $0]) }
                             ?? L10n.t("cli.memo.tidy.signInApp.hint", ["agent": agentName(agent)]))
            }
            for agent in agents(failed, ["model", "unsupportedModel"]) {
                lines.append(L10n.t("cli.memo.tidy.model.hint", ["agent": agentName(agent), "command": update[agent] ?? agentName(agent)]))
            }
            if !agents(failed, ["effort", "unsupportedEffort"]).isEmpty || failed.contains(where: { ["effort", "unsupportedEffort"].contains($0.reason ?? "") }) {
                lines.append(L10n.t("cli.memo.tidy.effort.hint"))
            }
            if !agents(failed, ["network"]).isEmpty { lines.append(L10n.t("cli.memo.tidy.network.hint")) }
            if failed.contains(where: { ($0.reason ?? "").hasPrefix("exit ") || ["model", "effort", "network", "signIn"].contains($0.reason ?? "") }) {
                lines.append(L10n.t("cli.memo.tidy.log.hint", ["path": lastLog]))
            }
        }
        var next = ["dsctl memo tidy model <model|default>", "dsctl memo tidy effort <level|default>", "dsctl memo tidy instructions <text>"]
        if s.enabled { next.insert("dsctl memo tidy off", at: 0) }
        if !failed.isEmpty { next.append("dsctl memo tidy retry") }
        lines.append(L10n.t("cli.memo.tidy.next.hint", ["commands": next.joined(separator: " · ")]))
        if !s.effective, let row = CLIHumanOnly.row("memo-tidy") { lines.append(L10n.t("cli.memo.tidy.onByUser.hint", ["where": row.whereEnglish])) }
        return CLIReply(lines: lines, data: [
            "enabled": s.enabled, "effective": s.effective,
            "agent": s.agent as Any? ?? NSNull(),
            "model": s.model as Any? ?? NSNull(),
            "effort": s.effort as Any? ?? NSNull(),
            "modelIssue": s.modelIssue as Any? ?? NSNull(),
            "effortIssue": s.effortIssue as Any? ?? NSNull(),
            "instructions": s.instructions,
            "agents": s.agents.map { a in [
                "id": a.id, "available": a.available, "reason": a.reason as Any? ?? NSNull(),
                "models": a.models.map { ["id": $0.id, "efforts": $0.efforts as Any? ?? NSNull()] },
                "efforts": a.efforts,
                "modelsWarning": a.modelsWarning as Any? ?? NSNull(),
            ] },
            "notes": s.entries.map { ["note": $0.note, "file": $0.name, "state": $0.state, "reason": $0.reason as Any? ?? NSNull(),
                                      "detail": $0.detail as Any? ?? NSNull(), "agent": $0.agent as Any? ?? NSNull()] },
        ])
    }
    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n").first.map(String.init) ?? ""
        return line.count > 60 ? String(line.prefix(59)) + "…" : line
    }
    /// The command the user runs in Terminal to sign an Agent in. ZCode and DeepSeek Harness sign in inside their apps.
    package static let signIn = ["claude": "claude auth login", "codex": "codex login"]
    /// The command that brings an Agent up to date.
    package static let update = ["claude": "claude update", "codex": "npm install -g @openai/codex@latest"]
    /// Where the last run's whole output is kept (`MemoTidyRunner`'s working folder).
    package static let lastLog = AppFolders.dataAsShown + "/memo-tidy/last.log"
    /// The Agents whose notes failed for any of `reasons`, in the order first met.
    static func agents(_ failed: [CLIMemoTidyEntry], _ reasons: Set<String>) -> [String] {
        var seen: [String] = []
        for entry in failed where reasons.contains(entry.reason ?? "") { if let agent = entry.agent, !seen.contains(agent) { seen.append(agent) } }
        return seen
    }
    /// What Claude Code and Codex print when they cannot sign in (seen 2026-11-30: "Failed to authenticate: OAuth
    /// session expired and could not be refreshed"; Codex's own words are from its binary), lowercased.
    package static let signedOutWords = ["failed to authenticate", "not logged in", "please run /login", "invalid api key", "oauth token has expired",
                                         "could not be refreshed", "refresh token was rejected", "reauthorization required", "run codex login",
                                         // DeepSeek Harness 0.3.0, ZCode 0.18.4 (`ZCodeTurn`).
                                         "account_sign_in_required", "select a model before sending"]
    /// Whether an Agent's output says it is not signed in.
    package static func saysSignedOut(_ output: String) -> Bool {
        let text = output.lowercased()
        return signedOutWords.contains { text.contains($0) }
    }
    /// What Claude Code and Codex print when the chosen reasoning effort is rejected, lowercased.
    package static let effortWords = ["does not support effort", "effort is not supported", "invalid effort", "effort level",
                                      "reasoning_effort", "supported_reasoning_levels", "unsupported reasoning", "unknown effort", "reasoning level", "reasoning effort"]
    /// What Claude Code and Codex print when the model they were told to use cannot be had (seen 11-30: Codex with
    /// `gpt-6.2-sol` and a ChatGPT account → `model_not_found`), lowercased.
    package static let modelWords = ["model_not_found", "model is not supported", "is not supported when using", "unknown model",
                                     "invalid model", "model not found", "does not have access to model", "issue with the selected model", "supported api model names"]
    /// What they print when the service cannot be reached, lowercased.
    package static let networkWords = ["connection reset", "connection refused", "could not resolve host", "network is unreachable",
                                       "failed to connect", "stream disconnected", "econnreset", "econnrefused", "enotfound", "etimedout"]
    /// Why a run failed, from its output: `signIn`, `effort`, `model` or `network` (the first that fits, in that order),
    /// or nil when the output does not say.
    package static func classify(_ output: String) -> String? {
        let text = output.lowercased()
        if signedOutWords.contains(where: text.contains) { return "signIn" }
        if effortWords.contains(where: text.contains) { return "effort" }
        if modelWords.contains(where: text.contains) { return "model" }
        if networkWords.contains(where: text.contains) { return "network" }
        return nil
    }
    /// The Agent's last line about an error, shortened to 160 characters: the `message` of a JSON error when it has
    /// one, without the timestamp and log-level in front. Nil when no line mentions an error.
    package static func lastError(_ output: String) -> String? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard var line = lines.last(where: { $0.lowercased().contains("error") && !$0.lowercased().hasPrefix("error: reconnecting") }) else { return nil }
        if let range = line.range(of: #""message"\s*:\s*"((?:[^"\\]|\\.)*)""#, options: .regularExpression) {
            let match = String(line[range])
            if let start = match.range(of: #":\s*""#, options: .regularExpression) { line = String(match[start.upperBound...].dropLast()) }
        } else {
            line = line.replacingOccurrences(of: #"^\d{4}-\d\d-\d\dT[0-9:.]+Z\s+"#, with: "", options: .regularExpression)
        }
        return line.count > 160 ? String(line.prefix(159)) + "…" : line
    }
    /// Why a note was not tidied, in words (`timeout`, `exit 1`, `notWritten`, `noCommand`, `signIn`, `model`, `effort` …).
    static func reason(_ reason: String?) -> String {
        guard let reason else { return "-" }
        if reason.hasPrefix("exit ") { return L10n.t("cli.memo.tidy.reason.exit.status", ["code": String(reason.dropFirst(5))]) }
        return L10n.of("cli.memo.tidy.reason", reason + ".status", fallback: reason)
    }

    // MARK: Writing

    private static let clearWords: Set<String> = ["default", "auto", "none"]

    /// `memo tidy off`: at once, with no confirmation. Turning it on again is the user's.
    static func off(_ c: CLICall) throws -> CLIReply {
        let tidy = try service(c), s = tidy.memoTidyState
        guard s.enabled else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let waiting = s.entries.filter { ["waiting", "running"].contains($0.state) }.count
        var lines = [L10n.t("cli.memo.tidy.turnedOff.status")]
        if waiting > 0 { lines.append(L10n.t("cli.memo.tidy.notTidied.status", ["count": waiting])) }
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status")] + lines.map { "  " + $0 }, data: ["changes": lines]) }
        tidy.memoTidyOff()
        let back = CLIHumanOnly.row("memo-tidy").map { L10n.t("cli.memo.tidy.backOn.hint", ["where": $0.whereEnglish]) }
        return CLIReply(lines: [L10n.t("cli.local.changed.status")] + lines.map { "  " + $0 } + (back.map { [$0] } ?? []), data: ["enabled": false])
    }

    /// `memo tidy model <model|default>`: sets or clears the model passed to the chosen Agent.
    static func model(_ c: CLICall) throws -> CLIReply {
        guard let raw = c.rest.first, c.rest.count == 1 else { throw CLIProblem.usage("memo tidy model") }
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let tidy = try service(c), s = tidy.memoTidyState, old = s.model
        let next: String? = clearWords.contains(word.lowercased()) ? nil : word
        if let next {
            guard Configuration.validMemoTidyModel(next) else {
                throw CLIProblem("BAD_VALUE", subject: "model", [L10n.t("cli.memo.tidy.modelInvalid.error", ["bytes": Configuration.memoTidyModelBytes])])
            }
            if modelIssue(agent: s.agent, model: next, agents: s.agents) != nil {
                let suggestions = modelSuggestions(agent: s.agent, typed: next, agents: s.agents).prefix(6).joined(separator: ", ")
                let agentLabel = s.agent.map(agentName) ?? "Agent"
                var detail = [L10n.t("cli.memo.tidy.modelRejected.error", ["agent": agentLabel, "model": next])]
                if !suggestions.isEmpty {
                    detail.append(L10n.t("cli.memo.tidy.modelPresets.hint", ["agent": agentLabel, "models": suggestions]))
                }
                throw CLIProblem("BAD_VALUE", subject: next, detail)
            }
        }
        guard next != old else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let line = next.map { L10n.t("cli.memo.tidy.modelNow.status", ["model": $0]) } ?? L10n.t("cli.memo.tidy.modelDefault.status")
        var extra: [String] = []
        if let effort = s.effort, effortIssue(agent: s.agent, model: next, effort: effort, agents: s.agents) != nil {
            let target = next ?? s.agent.map(agentName) ?? "Agent"
            extra.append("  " + L10n.t("cli.memo.tidy.unsupportedEffort.status", ["target": target, "effort": effort]))
        }
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line] + extra, data: ["changes": [line]]) }
        try tidy.memoTidyModel(next)
        let undo = "dsctl memo tidy model " + (old.map(CLISpell.quoted) ?? "default")
        return CLIReply(lines: [L10n.t("cli.local.changed.status"), "  " + line] + extra + [L10n.t("cli.undo.hint", ["command": undo])],
                        data: ["model": next as Any? ?? NSNull(), "was": old as Any? ?? NSNull()])
    }

    /// `memo tidy effort <level|default>`: sets or clears the reasoning effort passed to the chosen Agent.
    static func effort(_ c: CLICall) throws -> CLIReply {
        guard let raw = c.rest.first, c.rest.count == 1 else { throw CLIProblem.usage("memo tidy effort") }
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tidy = try service(c), s = tidy.memoTidyState, old = s.effort
        let next: String? = clearWords.contains(word) ? nil : word
        if let next {
            let allowed = supportedEfforts(agent: s.agent, model: s.model, agents: s.agents)
            guard Configuration.memoTidyEfforts.contains(next), allowed.contains(next) else {
                let target = s.model ?? s.agent.map(agentName) ?? "DS Control"
                throw CLIProblem("BAD_VALUE", subject: raw, [
                    L10n.t("cli.memo.tidy.effortRejected.error", ["target": target, "effort": raw]),
                    L10n.t("cli.memo.tidy.effortLevels.hint", ["levels": (allowed + ["default"]).joined(separator: ", ")]),
                ])
            }
        }
        guard next != old else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let line = next.map { L10n.t("cli.memo.tidy.effortNow.status", ["effort": $0]) } ?? L10n.t("cli.memo.tidy.effortDefault.status")
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line], data: ["changes": [line]]) }
        try tidy.memoTidyEffort(next)
        let undo = "dsctl memo tidy effort " + (old ?? "default")
        return CLIReply(lines: [L10n.t("cli.local.changed.status"), "  " + line, L10n.t("cli.undo.hint", ["command": undo])],
                        data: ["effort": next as Any? ?? NSNull(), "was": old as Any? ?? NSNull()])
    }

    /// `memo tidy instructions <text>` (`none` clears them), or `--file`: what the Agent is told besides the fixed steps.
    static func instructions(_ c: CLICall) throws -> CLIReply {
        let tidy = try service(c), old = tidy.memoTidyState.instructions
        let given: String
        if c.args.values["--file"] != nil {
            guard let lines = c.request.lines, c.rest.isEmpty else { throw CLIProblem.usage("memo tidy instructions") }
            given = lines.joined(separator: "\n")
        } else {
            guard !c.rest.isEmpty else { throw CLIProblem.usage("memo tidy instructions") }
            given = c.text.lowercased() == "none" ? "" : c.text
        }
        let text = given.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= Configuration.memoTidyInstructionsBytes,
              !text.unicodeScalars.contains(where: { ($0.value < 0x20 && $0.value != 0x0a && $0.value != 0x09) || $0.value == 0x7f }) else {
            throw CLIProblem("BAD_VALUE", subject: "instructions", [L10n.t("cli.memo.tidy.instructionsLong.error", ["bytes": Configuration.memoTidyInstructionsBytes])])
        }
        guard text != old else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let line = text.isEmpty ? L10n.t("cli.memo.tidy.instructionsCleared.status")
                                : L10n.t("cli.memo.tidy.instructionsNow.status", ["count": text.split(separator: "\n").count, "first": firstLine(text)])
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line], data: ["changes": [line]]) }
        try tidy.memoTidyInstructions(text)
        let undo = old.isEmpty ? "dsctl memo tidy instructions none"
                               : old.contains("\n") ? "dsctl memo tidy instructions --file <file>" : "dsctl memo tidy instructions " + CLISpell.quoted(old)
        var lines = [L10n.t("cli.local.changed.status"), "  " + line]
        if old.contains("\n") { lines.append("  " + L10n.t("cli.memo.tidy.oldInstructions.status", ["text": old.replacingOccurrences(of: "\n", with: " ⏎ ")])) }
        return CLIReply(lines: lines + [L10n.t("cli.undo.hint", ["command": undo])], data: ["instructions": text, "was": old])
    }

    /// `memo tidy retry`: the notes that failed wait again, and the App starts on the first.
    static func retry(_ c: CLICall) throws -> CLIReply {
        let tidy = try service(c), s = tidy.memoTidyState
        guard s.effective else {
            throw CLIProblem("TIDY_OFF", subject: "memo tidy", [L10n.t("cli.memo.tidy.retryOff.error")] + (CLIHumanOnly.row("memo-tidy").map { [L10n.t("cli.memo.tidy.onByUser.hint", ["where": $0.whereEnglish])] } ?? []))
        }
        let failed = s.entries.filter { $0.state == "failed" }
        guard !failed.isEmpty else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.memo.tidy.nothingFailed.status")]) }
        let line = L10n.t("cli.memo.tidy.retrying.status", ["count": failed.count, "notes": failed.map(\.note).joined(separator: ", ")])
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line], data: ["changes": [line]]) }
        let queued = tidy.memoTidyRetry()
        return CLIReply(lines: [L10n.t("cli.local.changed.status"), "  " + L10n.t("cli.memo.tidy.retrying.status", ["count": queued.count, "notes": queued.joined(separator: ", ")]),
                                L10n.t("cli.memo.tidy.watch.hint", ["command": "dsctl memo tidy"])],
                        data: ["retrying": queued])
    }
}

/// The events of the tidying (the App's `MemoTidyCue` plays them).
package enum MemoTidyCueName {
    package static let tidied = "memo-tidied"
    package static let failed = "memo-tidy-failed"
}

/// One preset or discovered model an Agent can use, with its supported reasoning effort levels (`nil` = Agent's own).
package struct CLIMemoTidyModel: Equatable {
    package var id: String
    package var efforts: [String]?
    package init(id: String, efforts: [String]? = nil) { self.id = id; self.efforts = efforts }
}

/// One Agent that can tidy, why it cannot run here (`noCommand`, `noSkill`, `noDsctl`, `sandbox`, `system`, `noPlan`, `signIn`), and its model/effort options.
package struct CLIMemoTidyAgent: Equatable {
    package var id: String
    package var available: Bool
    package var reason: String?
    package var models: [CLIMemoTidyModel]
    package var efforts: [String]
    /// Non-nil when reading local model metadata failed and DS Control fell back to built-in model presets.
    package var modelsWarning: String?
    package init(id: String, available: Bool, reason: String? = nil,
                 models: [CLIMemoTidyModel]? = nil, efforts: [String]? = nil, modelsWarning: String? = nil) {
        self.id = id; self.available = available; self.reason = reason
        self.models = models ?? CLIMemoTidy.defaultModels(for: id)
        self.efforts = efforts ?? CLIMemoTidy.defaultEfforts(for: id)
        self.modelsWarning = modelsWarning
    }
}
/// One note the tidying has: `waiting`, `running`, `tidied` or `failed` (with why, and the Agent that tried).
package struct CLIMemoTidyEntry {
    package var note: String
    package var name: String
    package var state: String
    package var reason: String?
    /// The Agent's own last error line, for a reason that does not say it by itself.
    package var detail: String?
    package var agent: String?
    package init(note: String, name: String, state: String, reason: String? = nil, detail: String? = nil, agent: String? = nil) {
        self.note = note; self.name = name; self.state = state; self.reason = reason; self.detail = detail; self.agent = agent
    }
}
package struct CLIMemoTidyState {
    /// On in `local.json`.
    package var enabled: Bool
    package var agent: String?
    package var model: String?
    package var effort: String?
    package var modelIssue: String?
    package var effortIssue: String?
    /// On, and the Agent the one confirmed on the controller.
    package var effective: Bool
    package var instructions: String
    package var agents: [CLIMemoTidyAgent]
    /// Newest first.
    package var entries: [CLIMemoTidyEntry]
    package init(enabled: Bool, agent: String?, model: String? = nil, effort: String? = nil,
                 modelIssue: String? = nil, effortIssue: String? = nil,
                 effective: Bool, instructions: String, agents: [CLIMemoTidyAgent], entries: [CLIMemoTidyEntry]) {
        self.enabled = enabled; self.agent = agent; self.model = model; self.effort = effort
        self.modelIssue = modelIssue ?? CLIMemoTidy.modelIssue(agent: agent, model: model, agents: agents)
        self.effortIssue = effortIssue ?? CLIMemoTidy.effortIssue(agent: agent, model: model, effort: effort, agents: agents)
        self.effective = effective; self.instructions = instructions; self.agents = agents; self.entries = entries
    }
}

/// The App's tidying (`MemoTidyRunner`); `dsctl` alone has none (`NEEDS_APP`).
package protocol CLIMemoTidyService: AnyObject {
    var memoTidyState: CLIMemoTidyState { get }
    /// Off at once; the note being tidied is stopped, and those waiting are not tidied.
    func memoTidyOff()
    func memoTidyModel(_ model: String?) throws
    func memoTidyEffort(_ effort: String?) throws
    func memoTidyInstructions(_ text: String) throws
    /// The failed notes wait again; their ids.
    func memoTidyRetry() -> [String]
    /// The note the tidy job of this Agent name (`claude-tidy`) is on, nil when none runs.
    func memoTidyJob(agent: String) -> CLIMemoTidyJob?
    /// The tidy job wrote its note (`memo write --tidied`).
    func memoTidied(_ id: String)
    /// MT-01: the long route's job kept a tidied page (1-based) in its draft, and the title it gave, if any.
    func memoTidyPage(_ id: String, page: Int, text: String, title: String?)
}

/// MT-01: the note a tidy job is on, what it said when the job started, and — on the long route — its pages and the
/// tidied ones the job has written so far (the note itself is written once they are all in).
package struct CLIMemoTidyJob {
    package var id: String
    package var name: String
    /// The note's text when the job started: every tidy write is held to it (`MemoTidyGate`).
    package var original: String?
    /// The long route's pages of `original`; nil on the short route.
    package var pages: [String]?
    /// Tidied pages written so far, by 1-based number.
    package var written: [Int: String]
    /// The title the job gave with a page.
    package var title: String?
    package init(id: String, name: String, original: String? = nil, pages: [String]? = nil, written: [Int: String] = [:], title: String? = nil) {
        self.id = id; self.name = name; self.original = original; self.pages = pages; self.written = written; self.title = title
    }
    /// Page numbers not written yet.
    package var missing: [Int] { pages.map { Array(1...$0.count).filter { written[$0] == nil } } ?? [] }
}
