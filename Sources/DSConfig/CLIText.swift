import Foundation

/// AC-TEXT: what every command answers, and how text is laid out (redesign.md §一, §二 4).
///
/// A reply is lines of text for a person, plus the same facts as data for `--json`. Success that changed something
/// starts `Changed (version …)` and ends with how to undo it; a refusal starts `Not changed:` (a write) or with the
/// reason (a read), then the next step and, where there are some, the nearest names.
package struct CLIReply {
    /// A stable English code: `OK`, or what went wrong (`NO_ACTION`, `TAKEN`, `HUMAN_ONLY` …). The call log counts these.
    package var code: String
    package var lines: [String]
    package var data: [String: Any]
    /// The word the refusal was about (`back` for an action that does not exist), for the call log.
    package var subject: String?
    /// The configuration's version after the call (a hash), for the call log.
    package var version: String?
    /// The voice-coil event the App plays for this reply instead of the commit cue (`memo-tidied`); nil for the usual.
    package var cue: String?
    /// `dsctl pick` / `dsctl go`: lines that stay first (the person's section and notices go after them), and where
    /// the status line goes (nil: last).
    package var pinnedHead = 0
    package var statusAt: Int?
    package var ok: Bool { code == "OK" || code == "UNCHANGED" || code == "CHECKED" }
    package var text: String { lines.joined(separator: "\n") }

    package init(code: String = "OK", lines: [String], data: [String: Any] = [:], subject: String? = nil, version: String? = nil) {
        self.code = code; self.lines = lines; self.data = data; self.subject = subject; self.version = version
    }
    /// A refused write (and anything only the user may change) starts `Not changed:`; "already so" is not a refusal.
    package static func refused(_ problem: CLIProblem, write: Bool) -> CLIReply {
        var lines = problem.lines
        if write || problem.code == "HUMAN_ONLY", problem.code != "UNCHANGED", let first = lines.first {
            lines[0] = L10n.t("cli.notChanged.status", ["reason": first])
        }
        return CLIReply(code: problem.code, lines: lines, data: ["lines": problem.lines], subject: problem.subject)
    }
    /// The wire object the App sends back (`ToolWire`).
    package var json: [String: Any] {
        var o: [String: Any] = ["ok": ok, "code": code, "text": text]
        if !data.isEmpty { o["data"] = data }
        if let subject { o["subject"] = subject }
        if let version { o["version"] = version }
        return o
    }
}

/// A refusal: a code, the word it is about, and lines — the reason first, then the next step.
package struct CLIProblem: Error, CustomStringConvertible {
    package var code: String
    package var subject: String?
    package var lines: [String]
    package init(_ code: String, subject: String? = nil, _ lines: [String]) { self.code = code; self.subject = subject; self.lines = lines }
    package var description: String { code + ": " + lines.joined(separator: " / ") }

    package static func usage(_ command: String) -> CLIProblem {
        CLIProblem("USAGE", subject: command, [L10n.t("cli.usage.error", ["command": command]), CLIHelp.usageLine(command)])
    }
    package static func noInput(_ word: String) -> CLIProblem {
        let near = CLISpell.nearest(word.lowercased(), in: CLISpell.inputs.map(\.spelling))
        var lines = [L10n.t("cli.input.none.error", ["input": word])]
        if let near { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.input.list.hint"))
        return CLIProblem("NO_INPUT", subject: word, lines)
    }
    package static func noAction(_ word: String) -> CLIProblem {
        var lines = [L10n.t("cli.action.none.error", ["action": word])]
        if let near = CLISpell.nearest(word, in: CLISpell.actions.map(\.spelling)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        else { lines.append(L10n.t("cli.action.useKeys.hint")) }
        lines.append(L10n.t("cli.action.search.hint", ["word": word]))
        return CLIProblem("NO_ACTION", subject: word, lines)
    }
    /// The validator's own refusal (a conflict, a rule), in its words.
    package static func invalid(_ error: Error) -> CLIProblem {
        if let problem = error as? CLIProblem { return problem }
        if let rejection = error as? Bindings.Rejection {
            return CLIProblem("CONFLICT", rejection.conflicts.map(\.description).prefix(3).map { $0 } )
        }
        let reasons = ConfigProblem.from(error).map(\.reason).filter { !$0.isEmpty }
        return CLIProblem("INVALID", reasons.isEmpty ? [String(describing: error)] : Array(reasons.prefix(3)))
    }
}

/// Laying text out: columns, pages, numbers.
package enum CLIText {
    /// How many terminal columns a text takes: wide (CJK, full-width, emoji) characters take two.
    package static func width(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { sum, scalar in
            let v = scalar.value
            if scalar.properties.generalCategory == .nonspacingMark || v == 0xFE0F || v == 0x200D { return sum }
            let wide = (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v)
                || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE4F).contains(v) || (0xFF00...0xFF60).contains(v)
                || (0xFFE0...0xFFE6).contains(v) || (0x1F300...0x1FAFF).contains(v) || (0x20000...0x3FFFD).contains(v)
            return sum + (wide ? 2 : 1)
        }
    }
    package static func pad(_ text: String, _ columns: Int) -> String {
        text + String(repeating: " ", count: max(0, columns - width(text)))
    }
    /// Rows laid out in columns two spaces apart; the last column is not padded. `indent` goes before each row.
    package static func columns(_ rows: [[String]], indent: String = "", gap: Int = 2) -> [String] {
        let count = rows.map(\.count).max() ?? 0
        var widths = [Int](repeating: 0, count: count)
        for row in rows { for (i, cell) in row.enumerated() where i < count - 1 { widths[i] = max(widths[i], width(cell)) } }
        return rows.map { row in
            var line = indent
            for (i, cell) in row.enumerated() {
                line += i < row.count - 1 ? pad(cell, widths[i] + gap) : cell
            }
            return line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
    }

    package static let pageSize = 20
    /// One page of a list, and the line that says how many there are and how to turn the page or search.
    package static func page<T>(_ items: [T], page: Int?, command: String) -> (items: ArraySlice<T>, footer: String?) {
        let pages = max(1, (items.count + pageSize - 1) / pageSize), number = min(max(1, page ?? 1), pages)
        let start = (number - 1) * pageSize, slice = items[min(start, items.count)..<min(start + pageSize, items.count)]
        guard items.count > pageSize else { return (slice, nil) }
        var footer = L10n.t("cli.page.status", ["page": number, "pages": pages, "count": items.count])
        if number < pages { footer += " · " + L10n.t("cli.page.next.hint", ["command": command + " --page \(number + 1)"]) }
        footer += " · " + L10n.t("cli.page.search.hint", ["command": command + " <word>"])
        return (slice, footer)
    }

    /// A number with at most two decimals, trailing zeros dropped (rule 8): `0.25`, `1600`, `2.8`.
    package static func number(_ value: Double) -> String {
        guard value.isFinite else { return String(value) }
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    /// `2026-11-27T20:31:07[.2]` → `20:31:07[.2]` today, `11-26T20:31:07[.2]` this year: single unquoted token for `undo`.
    package static func version(_ name: String, now: Date = Date()) -> String {
        let normalized = ToolVersions.plain(name)
        guard normalized.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?$"#, options: .regularExpression) != nil else {
            return normalized
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: now)
        if normalized.hasPrefix(today + "T") { return String(normalized.dropFirst(11)) }
        if normalized.hasPrefix(String(today.prefix(5))) { return String(normalized.dropFirst(5)) }
        return normalized
    }

    /// Takes the longest prefix of `text` fitting within `maxColumns` terminal columns.
    package static func prefixColumns(_ text: String, maxColumns: Int) -> String {
        guard maxColumns > 0 else { return "" }
        var cols = 0
        var end = text.startIndex
        for ch in text {
            let cw = width(String(ch))
            if cols + cw > maxColumns { break }
            cols += cw
            end = text.index(after: end)
        }
        return String(text[..<end])
    }

    /// Takes the longest suffix of `text` fitting within `maxColumns` terminal columns.
    package static func suffixColumns(_ text: String, maxColumns: Int) -> String {
        guard maxColumns > 0 else { return "" }
        var cols = 0
        var start = text.endIndex
        for ch in text.reversed() {
            let cw = width(String(ch))
            if cols + cw > maxColumns { break }
            cols += cw
            start = text.index(before: start)
        }
        return String(text[start...])
    }

    /// Truncates `text` to at most `maxColumns` terminal columns using middle ellipsis (`head…tail`),
    /// preserving structured trailing detail (slot names, error types, values after `: ` / ` — `) instead of cutting the end.
    package static func middleEllipsis(_ text: String, maxColumns: Int) -> String {
        guard maxColumns >= 4, width(text) > maxColumns else { return text }
        let budget = maxColumns - 1
        var tailBudget = max(10, (budget * 9) / 20)
        for sep in [": ", "\u{FF1A}", " — ", " · ", " | ", " -> ", " → "] {
            if let range = text.range(of: sep, options: .backwards) {
                let suffix = String(text[range.lowerBound...])
                let sw = width(suffix)
                if sw >= 4, sw <= (budget * 3) / 5 {
                    tailBudget = sw
                    break
                }
            }
        }
        let tail = suffixColumns(text, maxColumns: tailBudget)
        let headBudget = max(1, budget - width(tail))
        let head = prefixColumns(text, maxColumns: headBudget)
        return head.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            + "…"
            + tail.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression)
    }

    /// Formats a batch of sibling list labels within `maxColumns` terminal columns: when multiple overlong items share
    /// a long boilerplate prefix (>= 20 columns), collapses the shared prefix so each item's distinct slot/reason stays visible.
    package static func compactSiblingLabels(_ labels: [String], maxColumns: Int = 64) -> [String] {
        guard labels.count >= 2 else {
            return labels.map { middleEllipsis($0, maxColumns: maxColumns) }
        }
        let overlongIndices = labels.indices.filter { width(labels[$0]) > maxColumns }
        guard overlongIndices.count >= 2 else {
            return labels.map { middleEllipsis($0, maxColumns: maxColumns) }
        }

        func sharedPrefix(_ a: String, _ b: String) -> String {
            var idxA = a.startIndex, idxB = b.startIndex
            while idxA < a.endIndex, idxB < b.endIndex, a[idxA] == b[idxB] {
                idxA = a.index(after: idxA)
                idxB = b.index(after: idxB)
            }
            return String(a[..<idxA])
        }

        // Group overlong labels that share >= 20 columns of identical leading text with at least one other overlong label.
        var longestSharedLen = [Int: Int]()
        for i in 0..<overlongIndices.count {
            for j in (i + 1)..<overlongIndices.count {
                let ia = overlongIndices[i], ib = overlongIndices[j]
                let pref = sharedPrefix(labels[ia], labels[ib])
                if width(pref) >= 20 {
                    longestSharedLen[ia] = max(longestSharedLen[ia] ?? 0, pref.count)
                    longestSharedLen[ib] = max(longestSharedLen[ib] ?? 0, pref.count)
                }
            }
        }

        return labels.enumerated().map { idx, raw in
            guard let sharedChars = longestSharedLen[idx], sharedChars < raw.count else {
                return middleEllipsis(raw, maxColumns: maxColumns)
            }
            let pref = String(raw.prefix(sharedChars))
            let distinct = String(raw.dropFirst(sharedChars)).trimmingCharacters(in: .whitespaces)
            guard !distinct.isEmpty else {
                return middleEllipsis(raw, maxColumns: maxColumns)
            }
            let headCols = min(18, max(10, maxColumns / 3))
            let compactHead = prefixColumns(pref, maxColumns: headCols)
                .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let remainBudget = max(12, maxColumns - width(compactHead) - 1)
            let compactDistinct = middleEllipsis(distinct, maxColumns: remainBudget)
            return "\(compactHead)…\(compactDistinct)"
        }
    }
}
