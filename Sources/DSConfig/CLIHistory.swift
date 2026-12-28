import Foundation

/// AC-TEXT: `history [version|word] [--app A]` and `undo <version>`. Each accepted change is one line: when, who (the
/// settings page, an Agent by name from the call log, an outside edit), what. `undo` takes back that one change and
/// keeps every later one, unless a later one changed the same thing.
package struct CLIHistory {
    /// `history`, `usage`, `undo`.
    static let commands: [CLICommand] = [
        .read("history", "dsctl history [version|word] [--app A] [--page N]", options: ["--app", "--page"], most: 2) { c in
            let appFilter = try c.args.app.map { try CLISpell.app($0, in: c.current) }
            return try CLIHistory(host: c.host, now: c.now).history(c.text, app: appFilter, page: c.args.page)
        },
        .read("usage", "dsctl usage [--days N]", options: ["--days"], most: 0, readsFile: false) { c in
            if let given = c.args.values["--days"], c.args.days == nil {
                throw CLIProblem("BAD_VALUE", subject: given, [L10n.t("cli.option.number.error", ["option": "--days", "value": given])])
            }
            return CLIUsage(folder: c.host.callFolder, now: c.now).report(days: c.args.days ?? 7)
        },
        .edit("undo", "dsctl undo <version> [--check]") { c, draft in
            guard !c.rest.isEmpty else { throw CLIProblem.usage("undo") }
            try CLIHistory(host: c.host, now: c.now).undo(c.text, draft: &draft)
        },
    ]

    let host: CLIHost
    let now: Date
    let entries: [ConfigHistory.Entry]
    let versions: ToolVersions

    package init(host: CLIHost, now: Date) {
        self.host = host; self.now = now
        entries = host.history?.all ?? []
        versions = ToolVersions(history: host.history, current: host.current.version)
    }

    /// The configuration a version's file content makes; nil when the history no longer keeps it.
    func configuration(_ hash: String) -> Configuration? {
        if hash == host.current.version { return host.current }
        guard let content = host.history?.version(hash), let data = try? JSONSerialization.data(withJSONObject: content) else { return nil }
        return try? Configuration.validated(data)
    }
    func name(_ entry: ConfigHistory.Entry) -> String { versions.display(versions.name(line: entry.seq) ?? entry.after, now: now) }

    /// Who made each version, from the call log: the Agent's name by the version its write made.
    func agents() -> [String: String] {
        guard let folder = host.callFolder else { return [:] }
        var out: [String: String] = [:]
        for line in CLIUsage.read(folder) where line["ok"] as? Bool == true {
            if let version = line["version"] as? String, let agent = line["agent"] as? String { out[version] = agent }
        }
        return out
    }
    func who(_ entry: ConfigHistory.Entry, _ agents: [String: String]) -> String {
        if entry.actor == "agent", let agent = agents[entry.after] { return L10n.t("cli.history.agentNamed.status", ["agent": agent]) }
        return L10n.of("cli.history.actor", entry.actor + ".status", fallback: entry.actor)
    }
    func changes(_ entry: ConfigHistory.Entry) -> [String]? {
        guard let a = configuration(entry.parent), let b = configuration(entry.after) else { return nil }
        return CLIChanges.lines(from: a, to: b)
    }

    /// True when `text` has the syntactic shape of a version timestamp, hash, or `line-N` rather than a search word.
    static func looksLikeVersionRef(_ text: String) -> Bool {
        let normalized = ToolVersions.plain(text)
        if normalized == "current" || normalized == ToolVersions.original || ToolVersions.isHash(normalized) { return true }
        if normalized.hasPrefix("line-") && normalized.dropFirst(5).allSatisfy(\.isNumber) { return true }
        return normalized.range(of: #"^(\d{4}-\d{2}-\d{2}T|\d{2}-\d{2}T)?\d{1,2}:\d{2}(:\d{2})?(\.\d+)?$"#, options: .regularExpression) != nil
    }

    private static func lineMatchesApp(_ line: String, app: CLISpell.App) -> Bool {
        let scope = app.isGlobal ? "Global" : app.name
        if line.hasPrefix(scope + "  ") { return true }
        if !app.isGlobal && line.contains(app.name) && !line.contains("  ") { return true }
        return false
    }

    private static func scopeOfChangeLine(_ line: String) -> String? {
        guard let range = line.range(of: "  ") else { return nil }
        let head = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? nil : head
    }

    private static func formatSummary(lines list: [String], primaryIndex: Int? = nil) -> String {
        guard !list.isEmpty else { return L10n.t("cli.history.nothing.status") }
        let defaultIdx = list.firstIndex(where: { scopeOfChangeLine($0) != nil }) ?? 0
        let idx = primaryIndex.flatMap { list.indices.contains($0) ? $0 : nil } ?? defaultIdx
        let first = list[idx]
        guard list.count > 1 else { return first }
        let primaryScope = scopeOfChangeLine(first)
        var otherScopes: [String] = []
        for (i, item) in list.enumerated() where i != idx {
            if let s = scopeOfChangeLine(item), s != primaryScope, !first.hasPrefix(s), !otherScopes.contains(s) {
                otherScopes.append(s)
            }
        }
        let moreText = L10n.t("cli.history.more.status", ["count": list.count - 1])
        if !otherScopes.isEmpty && otherScopes.count <= 3 {
            return "\(first) · \(moreText) (\(otherScopes.joined(separator: ", ")))"
        }
        return "\(first) · \(moreText)"
    }

    package func history(_ text: String, app: CLISpell.App? = nil, page: Int?) throws -> CLIReply {
        let agents = agents()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if !query.isEmpty, app == nil {
            if let entry = try? find(query) {
                var lines = [L10n.t("cli.history.one.title", ["version": name(entry), "who": who(entry, agents)])]
                if let changes = changes(entry) { lines += changes.map { "  " + $0 } } else { lines.append("  " + L10n.t("cli.history.gone.status")) }
                lines.append(L10n.t("cli.undo.hint", ["command": "dsctl undo " + CLISpell.quoted(name(entry))]))
                return CLIReply(lines: lines, data: ["version": name(entry), "who": who(entry, agents), "changes": changes(entry) ?? []])
            }
            if Self.looksLikeVersionRef(query) {
                throw CLIProblem("NO_VERSION", subject: query, [L10n.t("cli.history.none.error", ["version": query]), L10n.t("cli.history.list.hint")])
            }
        } else if !query.isEmpty, let app, let entry = try? find(query) {
            let allLines = changes(entry)
            let scoped = allLines?.filter { Self.lineMatchesApp($0, app: app) }
            var lines = [L10n.t("cli.history.one.title", ["version": name(entry), "who": who(entry, agents)])]
            if let scoped {
                lines += scoped.isEmpty ? ["  " + L10n.t("cli.history.nothing.status")] : scoped.map { "  " + $0 }
            } else {
                lines.append("  " + L10n.t("cli.history.gone.status"))
            }
            lines.append(L10n.t("cli.undo.hint", ["command": "dsctl undo " + CLISpell.quoted(name(entry))]))
            return CLIReply(lines: lines, data: ["version": name(entry), "who": who(entry, agents), "changes": scoped ?? []])
        }

        let newest = Array(entries.reversed())
        guard !newest.isEmpty else { return CLIReply(lines: [L10n.t("cli.history.empty.status")]) }

        let needle = query.lowercased()
        var matchedRows: [(entry: ConfigHistory.Entry, ver: String, who: String, summary: String)] = []
        for entry in newest {
            let ver = name(entry)
            let whoStr = who(entry, agents)
            let rawChanges = changes(entry)
            let scopedChanges: [String]? = {
                guard let app else { return rawChanges }
                return rawChanges?.filter { Self.lineMatchesApp($0, app: app) }
            }()
            if app != nil, (scopedChanges?.isEmpty ?? true) { continue }

            var hitIndex: Int? = nil
            if !needle.isEmpty {
                let verHit = ver.lowercased().contains(needle)
                let whoHit = whoStr.lowercased().contains(needle)
                let lineIdx = scopedChanges?.firstIndex(where: { $0.lowercased().contains(needle) })
                guard verHit || whoHit || lineIdx != nil else { continue }
                hitIndex = lineIdx
            }
            let summary = scopedChanges.map { Self.formatSummary(lines: $0, primaryIndex: hitIndex) } ?? L10n.t("cli.history.gone.status")
            matchedRows.append((entry, ver, whoStr, summary))
        }

        if matchedRows.isEmpty {
            let filterDesc = !query.isEmpty ? query : (app?.isGlobal == true ? "Global" : (app?.name ?? ""))
            return CLIReply(
                lines: [
                    L10n.t("cli.history.noMatch.status", ["query": filterDesc]),
                    L10n.t("cli.history.list.hint"),
                ],
                data: ["entries": [[String: Any]](), "count": 0]
            )
        }

        var pageCmd = "dsctl history"
        if !query.isEmpty { pageCmd += " " + CLISpell.quoted(query) }
        if let app { pageCmd += " " + app.option }
        let (slice, more) = CLIText.page(matchedRows, page: page, command: pageCmd)
        let rows: [[String]] = slice.map { [$0.ver, $0.who, $0.summary] }
        var lines = CLIText.columns(rows)
        if let more { lines.append(more) }
        lines.append(L10n.t("cli.history.one.hint"))
        return CLIReply(lines: lines, data: ["entries": rows.map { ["version": $0[0], "who": $0[1], "change": $0[2]] }, "count": matchedRows.count])
    }

    func find(_ text: String) throws -> ConfigHistory.Entry {
        // A name is one line; a hash (or `current`) is a content, made by its newest line.
        let byHash = ToolVersions.isHash(text) || text == "current"
        let found = byHash ? versions.hash(text).flatMap { hash in entries.last { $0.after == hash } }
            : versions.line(text).flatMap { seq in entries.first { $0.seq == seq } }
        guard let entry = found else {
            throw CLIProblem("NO_VERSION", subject: text, [L10n.t("cli.history.none.error", ["version": text]), L10n.t("cli.history.list.hint")])
        }
        return entry
    }

    /// Takes back one change: every value it changed goes back to what it was, if it is still what that change made.
    /// Compared as the whole configuration (`ConfigDocument`), so a value the change added goes with the objects it was
    /// put in, and one it changed from a default goes back to that default.
    package func undo(_ text: String, draft: inout CLIDraft) throws {
        let entry = try find(text)
        guard let parent = configuration(entry.parent), let made = configuration(entry.after) else {
            throw CLIProblem("NO_VERSION", subject: text, [L10n.t("cli.undo.gone.error", ["version": name(entry)])])
        }
        let back = ConfigDocument(parent), was = ConfigDocument(made), now = ConfigDocument(draft.configuration)
        let diff = ConfigTransaction.diff(back.root, was.root)
        guard !diff.isEmpty else { throw CLIProblem("UNCHANGED", subject: text, [L10n.t("cli.unchanged.status")]) }
        func same(_ a: ConfigDocument, _ b: ConfigDocument, _ path: [String]) -> Bool {
            CanonicalJSON.encode(a.value(at: path)) == CanonicalJSON.encode(b.value(at: path))
        }
        if diff.allSatisfy({ same(now, back, $0.path) }) {
            draft.notes.append(L10n.t("cli.undo.already.status", ["version": name(entry)])); return
        }
        let moved = diff.filter { !same(now, was, $0.path) }
        if !moved.isEmpty {
            // The later changes that touched the same values: undo those first.
            let paths = moved.map(\.path)
            let later = entries.filter { $0.seq > entry.seq }.reversed().filter { later in
                guard let a = configuration(later.parent), let b = configuration(later.after) else { return false }
                return ConfigTransaction.diff(ConfigDocument(a).root, ConfigDocument(b).root).contains { change in
                    paths.contains { $0.starts(with: change.path) || change.path.starts(with: $0) }
                }
            }
            var lines = [L10n.t("cli.undo.since.error", ["version": name(entry)])]
            if let first = later.first { lines.append(L10n.t("cli.undo.first.hint", ["command": "dsctl undo " + CLISpell.quoted(name(first))])) }
            else { lines.append(L10n.t("cli.undo.edited.hint")) }
            throw CLIProblem("CHANGED_SINCE", subject: name(entry), lines)
        }
        // What the change took (a feel that went with its function) comes back with it.
        try draft.change(follow: false) { doc in
            for change in diff { doc.set(change.path, back.value(at: change.path)) }
            // What the change added sat in objects it made: those go too.
            for change in diff where back.value(at: change.path) == nil {
                var path = Array(change.path.dropLast())
                while !path.isEmpty, back.value(at: path) == nil, (doc.value(at: path) as? [String: Any])?.isEmpty == true {
                    doc.set(path, nil); path.removeLast()
                }
            }
        }
        draft.notes.append(L10n.t("cli.undo.done.status", ["version": name(entry)]))
    }
}

/// AC-TEXT: `usage --days N`, read from the call log: what Agents use, and where they are refused.
package struct CLIUsage {
    let folder: URL?
    let now: Date

    /// The call log's lines, oldest first (the rotated file first).
    package static func read(_ folder: URL) -> [[String: Any]] {
        ["calls.1.jsonl", "calls.jsonl"].flatMap { file -> [[String: Any]] in
            guard let text = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) else { return [] }
            return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
    }

    package func report(days: Int) -> CLIReply {
        let since = now.addingTimeInterval(-Double(days) * 86400), iso = ISO8601DateFormatter()
        let lines = folder.map(Self.read) ?? []
        let calls = lines.filter { ($0["time"] as? String).flatMap(iso.date(from:)).map { $0 >= since } ?? false && $0["words"] != nil }
        let byAgents = calls.filter { $0["agent"] != nil }
        func command(_ line: [String: Any]) -> String {
            let words = line["words"] as? [String] ?? []
            let first = words.first { !$0.hasPrefix("--") } ?? ""
            return first == "macro" && ["add", "rename", "remove"].contains(words.dropFirst().first ?? "") ? "macro " + words[1] : (first.isEmpty ? "(status)" : first)
        }
        let writes = calls.filter { CLIEngine.isWrite($0["words"] as? [String] ?? []) }.filter { $0["code"] as? String == "OK" }
        func top(_ list: [String], _ n: Int) -> String {
            Dictionary(list.map { ($0, 1) }, uniquingKeysWith: +).sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(n).map { "\($0.key) \($0.value)" }.joined(separator: " · ")
        }
        var out = [L10n.t("cli.usage.title.status", ["days": days, "count": calls.count, "agents": byAgents.count, "writes": writes.count])]
        if calls.isEmpty { return CLIReply(lines: out + [L10n.t("cli.usage.none.status")], data: ["calls": 0]) }
        let agentNames = top(byAgents.compactMap { $0["agent"] as? String }, 5)
        if !agentNames.isEmpty { out.append(L10n.t("cli.usage.agents.status", ["list": agentNames])) }
        out.append(L10n.t("cli.usage.used.status", ["list": top(calls.map(command), 8)]))
        let refused = calls.filter { $0["ok"] as? Bool == false }
        let codes = Dictionary(grouping: refused.filter { $0["code"] as? String != "HUMAN_ONLY" && $0["code"] as? String != "USAGE" }) { $0["code"] as? String ?? "?" }
        if !codes.isEmpty {
            out.append(L10n.t("cli.usage.refused.status"))
            let rows = codes.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(8).map { code, list in
                ["  " + code, String(list.count), top(list.compactMap { $0["subject"] as? String }, 3)]
            }
            out += CLIText.columns(rows)
        }
        let human = refused.filter { $0["code"] as? String == "HUMAN_ONLY" }
        if !human.isEmpty { out.append(L10n.t("cli.usage.humanOnly.status", ["count": human.count, "list": top(human.compactMap { $0["subject"] as? String }, 5)])) }
        let usage = refused.filter { $0["code"] as? String == "USAGE" }
        if !usage.isEmpty { out.append(L10n.t("cli.usage.wrong.status", ["count": usage.count, "list": top(usage.map(command), 5)])) }
        return CLIReply(lines: out, data: ["calls": calls.count, "byAgents": byAgents.count, "writes": writes.count])
    }
}
