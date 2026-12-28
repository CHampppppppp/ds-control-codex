import Foundation

/// What an Agent calls a version: when it was made, in this Mac's local time — `2026-11-27T15:52:08` — and
/// `original` for what there was before the history's first line. Inside, a version stays the content hash
/// (`Configuration.version`): the base check, the operation ids and the version files all use it. Only the tool's
/// replies and arguments are translated, here, at the edge.
///
/// Every emitted version name is a single shell-safe token (no spaces or parentheses), shortened to `15:52:08` today
/// or `11-27T15:52:08` earlier this year whenever that still names a single line. Two lines made in the same second
/// are told apart by `.2`: `15:52:08` is the first of them, `15:52:08.2` the second, and `15:52` neither (it is the
/// minute of both). Inputs also accept spaces (`2026-11-27 15:52:08`) and legacy ` (2)` suffixes. Every name a reply
/// shows names its own line. The same content reached twice (a revert) is one hash with two times; its name is the
/// newer, and either names it. A content the history never recorded (the file changed while nothing was watching) has
/// no time: the App records it first (`ConfigTransaction.observe`); offline it is `unrecorded`.
package struct ToolVersions {
    package static let unrecorded = "unrecorded"
    package static let original = "original"

    private var names: [String: String] = [:]
    /// Every name, oldest first, with its hash and its history line (nil for `original`).
    private var all: [(name: String, hash: String, seq: Int?)] = []
    package let current: String

    package init(history: ConfigHistory?, current: String) {
        self.current = current
        let entries = history?.all ?? []
        if let first = entries.first { add(Self.original, first.parent, nil) }
        var used: [String: Int] = [:]
        for entry in entries {
            var name = Self.name(time: entry.time) ?? "line-\(entry.seq)"
            used[name, default: 0] += 1
            if let n = used[name], n > 1 { name += ".\(n)" }
            add(name, entry.after, entry.seq)
        }
        if entries.isEmpty { add(Self.original, current, nil) }
    }
    private mutating func add(_ name: String, _ hash: String, _ seq: Int?) {
        names[hash] = name
        all.append((name, hash, seq))
    }

    private static let iso: ISO8601DateFormatter = ISO8601DateFormatter()
    private static let local: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()
    /// A history line's time (ISO 8601, UTC) as this Mac's local time (`yyyy-MM-ddTHH:mm:ss`).
    package static func name(time: String) -> String? { iso.date(from: time).map(local.string) }

    /// The name of a version hash; nil for one the history does not have.
    package func name(_ hash: String) -> String? { names[hash] }
    /// The name of one history line (the same content made twice has two lines, each with its own name).
    package func name(line seq: Int) -> String? { all.last { $0.seq == seq }?.name }
    package var currentName: String { names[current] ?? Self.unrecorded }

    /// Shortens `raw` for display (`HH:mm:ss[.N]` today, `MM-ddTHH:mm:ss[.N]` this year) only as far as it still
    /// uniquely resolves back to the same history line or version hash.
    package func display(_ raw: String, now: Date) -> String {
        let short = CLIText.version(raw, now: now)
        guard short != raw else { return raw }
        if all.isEmpty || line(short) != nil || hash(short) != nil { return short }
        let normalized = Self.plain(raw)
        if normalized.count >= 19, short.count < normalized.count - 5 {
            let monthDay = String(normalized.dropFirst(5))
            if line(monthDay) != nil || hash(monthDay) != nil { return monthDay }
        }
        return normalized
    }

    /// A name, the end of one (`15:52:08`, `15:52`), `current`, `original`, or (for old scripts) a full hash → the
    /// hash. Nil when it names nothing, or more than one version.
    package func hash(_ text: String) -> String? {
        let text = Self.plain(text)
        if text == "current" { return current }
        if Self.isHash(text) { return text }
        let matching = Set(named(text).map(\.hash))
        return matching.count == 1 ? matching.first : nil
    }

    /// The history line a name (or the end of one) names; nil for `original`, `current`, a hash, or an end that more
    /// than one line shares. `undo` and `history` go by the line: the same content made twice is two lines.
    package func line(_ text: String) -> Int? {
        let found = named(Self.plain(text))
        return found.count == 1 ? found[0].seq : nil
    }

    package static func plain(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespaces)
        // Legacy same-second suffix `" (2)"` -> `".2"`
        if s.hasSuffix(")"), let open = s.lastIndex(of: "("), open > s.startIndex {
            let digits = s[s.index(after: open)..<s.index(before: s.endIndex)]
            if !digits.isEmpty, digits.allSatisfy(\.isNumber) {
                let prefix = s[..<open].trimmingCharacters(in: .whitespaces)
                s = "\(prefix).\(digits)"
            }
        }
        // Normalize whitespace separator between date and time (`12-01 13:19:02` -> `12-01T13:19:02`)
        s = s.replacingOccurrences(of: #"\s+"#, with: "T", options: .regularExpression)
        if s.hasPrefix("lineT") { s = "line-" + s.dropFirst(5) }
        return s
    }

    private static func splitMark(_ name: String) -> (base: String, mark: String) {
        if let dot = name.lastIndex(of: ".") {
            let after = name[name.index(after: dot)...]
            if let n = Int(after), n >= 2, String(n) == after {
                return (String(name[..<dot]), String(name[dot...]))
            }
        }
        return (name, "")
    }

    private static func matchesSuffix(_ target: String, suffix: String) -> Bool {
        if target == suffix { return true }
        guard target.count > suffix.count, target.hasSuffix(suffix) else { return false }
        let boundary = target[target.index(target.endIndex, offsetBy: -(suffix.count + 1))]
        return boundary == "T" || boundary == "-"
    }

    /// The names `text` is, or is the end of: the time, with or without the date or the seconds. The mark of a later
    /// one in the same second is part of its name (`15:52:08` is not `15:52:08.2`); without the seconds, it is the
    /// minute of both.
    private func named(_ text: String) -> [(name: String, hash: String, seq: Int?)] {
        if let exact = all.last(where: { $0.name == text }) { return [exact] }
        let (given, mark) = Self.splitMark(text)
        guard given.count >= 4 else { return [] }
        return all.filter { entry in
            let (plain, own) = Self.splitMark(entry.name)
            if own == mark && Self.matchesSuffix(plain, suffix: given) { return true }
            if mark.isEmpty && plain.count > 3 && Self.matchesSuffix(String(plain.dropLast(3)), suffix: given) { return true }
            return false
        }
    }

    static func isHash(_ text: String) -> Bool { text.count == 64 && text.allSatisfy { $0.isHexDigit } }
}
