import DSBase
import Foundation

/// HARNESS: what an Agent's shell tool may run when DS Control started the Agent and the Agent has no rule of its own
/// for single commands (Claude Code has: `Bash(dsctl *)`). DeepSeek Harness is given a `bash` that asks here first
/// (`script`), ZCode asks DS Control before each command (`ZCodeTurn`).
///
/// One command passes: `dsctl`, by name or by its full path, with plain words, quoted words and at most one
/// here-document whose end word is quoted (`<<'NOTE'`), so the shell expands nothing. Everything else is refused, also
/// what might be harmless: a pipe, a variable, a second command.
package enum AgentGate {
    package enum Scope: String {
        /// The tidy job: `dsctl memo …` (which note is the engine's to say, `CLIMemoTidy.gate`).
        case memo
        /// AIDA: any `dsctl …`.
        case dsctl
    }
    /// Said to the Agent, in English like every reply for it.
    package static func refusal(_ scope: Scope) -> String {
        "DS Control: only one plain `dsctl\(scope == .memo ? " memo" : "") …` command may run here: no pipe, no `;` or `&&`, no variable, no redirect; a here-document needs a quoted end word (<<'EOF')."
    }

    package static func allows(_ command: String, _ scope: Scope, dsctl: String) -> Bool {
        words(command).map { allows($0, scope, dsctl: dsctl) } ?? false
    }
    static func allows(_ words: [String], _ scope: Scope, dsctl: String) -> Bool {
        guard let first = words.first, first == "dsctl" || isSame(first, dsctl) else { return false }
        return scope == .dsctl || (words.count > 1 && words[1] == "memo")
    }
    /// The same program: on Windows a path is written with either slash, in any case, with or without `.exe`.
    private static func isSame(_ word: String, _ dsctl: String) -> Bool {
        guard dsctl.lowercased().hasSuffix(".exe") else { return word == dsctl }
        func plain(_ path: String) -> String {
            let path = path.replacingOccurrences(of: "\\", with: "/").lowercased()
            return path.hasSuffix(".exe") ? String(path.dropLast(4)) : path
        }
        return plain(word) == plain(dsctl) || plain(word) == "dsctl"
    }

    /// The words of the one simple command in `text`, nil when there is anything more in it than that.
    static func words(_ text: String) -> [String]? {
        let s = Array(text.unicodeScalars)
        var words: [String] = [], word: String.UnicodeScalarView?, i = 0, end: String?
        func add(_ c: Unicode.Scalar) { word = word ?? .init(); word?.append(c) }
        func close() { if let done = word { words.append(String(done)); word = nil } }
        scan: while i < s.count {
            let c = s[i]
            switch c {
            case " ", "\t": close()
            case "\n":
                close()
                if words.isEmpty { break }   // empty lines before the command
                i += 1
                break scan
            case "'":
                word = word ?? .init()
                guard let close = s[(i + 1)...].firstIndex(of: "'") else { return nil }
                s[(i + 1)..<close].forEach(add); i = close
            case "\"":
                word = word ?? .init(); i += 1
                while i < s.count, s[i] != "\"" {
                    if s[i] == "$" || s[i] == "`" { return nil }
                    if s[i] == "\\", i + 1 < s.count {
                        i += 1
                        // A line break is joined; before anything but these four the backslash stays.
                        if s[i] == "\n" { i += 1; continue }
                        if !["\"", "\\", "$", "`"].contains(s[i]) { add("\\") }
                    }
                    add(s[i]); i += 1
                }
                guard i < s.count else { return nil }
            case "\\":
                i += 1
                guard i < s.count else { return nil }
                if s[i] != "\n" { add(s[i]) }
            case "<":
                // <<'END', once, and not glued to a word (`2<<'END'` is another thing).
                guard end == nil, word == nil, !words.isEmpty, i + 3 < s.count, s[i + 1] == "<", s[i + 2] == "'" || s[i + 2] == "\"",
                      let close = s[(i + 3)...].firstIndex(of: s[i + 2]) else { return nil }
                let tag = s[(i + 3)..<close]
                guard !tag.isEmpty, tag.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "_") }),
                      close + 1 == s.count || [" ", "\t", "\n"].contains(s[close + 1]) else { return nil }
                end = tag.map(String.init).joined(); i = close
            case ";", "&", "|", ">", "(", ")", "$", "`", "#", "{", "}", "*", "?", "[", "]", "!", "\r", "\0": return nil
            default: add(c)
            }
            i += 1
        }
        close()
        guard i < s.count else { return end == nil ? words : nil }
        var rest = s[i...]
        if let end {
            // The document's lines, to the first that is its end word.
            while true {
                let stop = rest.firstIndex(of: "\n") ?? rest.endIndex
                let line = rest[rest.startIndex..<stop].map(String.init).joined()
                if stop == rest.endIndex { rest = []; if line == end { break }; return nil }
                rest = rest[(stop + 1)...]
                if line == end { break }
            }
        }
        return rest.allSatisfy { [" ", "\t", "\n"].contains($0) } ? words : nil
    }

    /// The `bash` DeepSeek Harness finds first on its PATH: it asks `dsctl` (`--agent-gate`), then is the system's own.
    package static func script(_ scope: Scope, dsctl: String) -> String {
        let quoted = "'" + dsctl.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
            #!/bin/sh
            # Made by DS Control: the shell of an Agent it started. Only `dsctl` runs (AgentGate).
            if [ "$#" -eq 1 ] && [ "$1" = "--version" ]; then exec /bin/bash --version; fi
            if [ "$#" -eq 2 ] && [ "$1" = "-c" ] && \(quoted) --agent-gate \(scope.rawValue) "$2"; then exec /bin/bash -c "$2"; fi
            exit 126

            """
    }
}
