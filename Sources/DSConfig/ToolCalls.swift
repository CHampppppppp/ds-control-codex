import DSBase
import Foundation

/// AC-CLI, AC-TEXT: `history/calls.jsonl`, one line per `dsctl` call: reads, refusals and refused peers too, so the
/// maintainer can see what an Agent tried and where it was turned away (`dsctl usage`). Written by the App, and by an
/// offline `dsctl` (no App, so no other writer); each line goes in one `O_APPEND` write. Past 2 MiB the file becomes
/// `calls.1.jsonl` (one old file kept).
///
/// A line: `time`, `source` (`app` / `offline`), `words` (what came after `dsctl`), `agent`, `ok`, `code`, `subject`,
/// `version` (the configuration's after the call), `ms`, `peerPid`, and for `apply` the file's `lines`. Words longer
/// than 1 KiB become their size; nothing from `local.json` is ever a word.
package enum ToolCalls {
    package static let rotateAt = 2 * 1024 * 1024
    package static let valueLimit = ConfigHistory.inlineLimit
    /// At most this many of an `apply` file's lines are kept.
    package static let lineLimit = 100

    package static func file(in history: URL) -> URL { history.appendingPathComponent("calls.jsonl") }

    /// AC-RED H4/H5 (I9): names a secret goes by. The hand-off passphrase is never configuration, but an Agent may
    /// still try to set it (and be refused): the call is recorded, its value is not.
    static let secretNames = ["passphrase", "password", "secret", "token", "apikey", "api_key", "密码", "口令"]   // l10n: data (words a secret's name may contain, matched, never shown)

    /// Whether a value, or a name in it, says it is a secret (a macro called 「输入 Mac mini 密码」 types one).
    package static func namesSecret(_ value: Any) -> Bool {
        let text = CanonicalJSON.encode(value).lowercased()
        return secretNames.contains(where: text.contains)
    }
    /// What a secret value is shown as: how long it is, never what it is.
    package static func hiddenValue(_ value: Any) -> Any { ["$hidden": CanonicalJSON.encode(value).utf8.count] }

    /// The words as recorded. When anything in the call names a secret, only the command, its subcommand and the
    /// option names stay; every other word becomes `(hidden N)`, its size. A word over 1 KiB becomes `(N bytes)`.
    package static func words(_ words: [String], secret: Bool) -> [String] {
        let kept = Set(words.prefix(1)).union(words.first == "macro" ? Set(words.dropFirst().prefix(1)) : [])
        return words.enumerated().map { index, word in
            let size = word.utf8.count
            if secret, !(index < 2 && kept.contains(word)), !word.hasPrefix("--") { return "(hidden \(size))" }   // l10n: data (a log marker, never shown to the user)
            return size > valueLimit ? "(\(size) bytes)" : word   // l10n: data (a log marker)
        }
    }

    package static func line(source: String, request: CLIRequest?, reply: CLIReply, ms: Int, peerPid: Int32? = nil,
                             now: Date = Date()) -> [String: Any] {
        let secret = request.map { namesSecret($0.words) || namesSecret($0.lines ?? []) } ?? false
        var o: [String: Any] = ["time": ISO8601DateFormatter().string(from: now), "source": source, "ok": reply.ok, "code": reply.code, "ms": ms]
        if let request {
            o["words"] = words(request.words, secret: secret)
            if let agent = request.agent { o["agent"] = agent }
            if let lines = request.lines {
                o["lines"] = lines.prefix(lineLimit).map { secret ? "(hidden \($0.utf8.count))" : $0.utf8.count > valueLimit ? "(\($0.utf8.count) bytes)" : $0 }   // l10n: data (log markers)
                if lines.count > lineLimit { o["lineCount"] = lines.count }
            }
        }
        // What the refusal was about: a word of the call, kept only when the call names no secret (a setting's or a
        // human-only name always stays: it says what was tried, not a value).
        if let subject = reply.subject, !secret || reply.code == "HUMAN_ONLY" || CLISettings.table.contains(where: { $0.name == subject }) {
            o["subject"] = subject.utf8.count > valueLimit ? "(\(subject.utf8.count) bytes)" : subject   // l10n: data (a log marker)
        }
        if let version = reply.version { o["version"] = version }
        if let peerPid { o["peerPid"] = Int(peerPid) }
        return o
    }

    /// Appends one line. Failures are swallowed: the record must never stop a call.
    package static func append(_ line: [String: Any], in history: URL) {
        let manager = FileManager.default
        let target = file(in: history)
        try? Files.makePrivateFolder(history.path)
        if let size = (try? manager.attributesOfItem(atPath: target.path))?[.size] as? Int, size >= rotateAt {
            let old = history.appendingPathComponent("calls.1.jsonl")
            try? manager.removeItem(at: old)
            try? manager.moveItem(at: target, to: old)
        }
        let data = Data((CanonicalJSON.encode(line) + "\n").utf8)
        // XP-103: DSBase's private append, one write. It refuses a link where the log is (the POSIX call followed one).
        try? Files.appendPrivate(data, to: target.path)
    }
}
