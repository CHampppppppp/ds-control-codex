import DSBase
import Foundation

/// HARNESS on Windows: DeepSeek Harness's shell there. Its PowerShell tool runs a program of our choice in place of
/// PowerShell (`pwshPath`), and that is `dsctl` itself. No shell runs at all: the words of the one `dsctl` command are
/// taken from the text (`command`), and `dsctl` is started with them.
///
/// The tool's sandbox stays on, and it keeps every program in it from DS Control's pipe. So the `dsctl` in the sandbox
/// only hands the text out (`ask`), as a file in the turn's folder, and `dsctl --agent-run`, which started the Agent and
/// is outside, looks at it (`AgentGate`), runs the one command and hands back what it said (`serve`).
package enum AgentDoor {
    /// The folder of one turn's door, in the environment of the Agent `dsctl --agent-run` starts.
    package static let marker = "DS_CONTROL_AGENT_DOOR"
    package struct Command: Equatable { package var words: [String], input: String? }
    package struct Answer: Codable {
        package var code: Int32, out: Data, err: Data
        package init(code: Int32, out: Data, err: Data) { self.code = code; self.out = out; self.err = err }
    }

    package static func refusal(_ scope: AgentGate.Scope) -> String {
        "DS Control: only one plain `dsctl\(scope == .memo ? " memo" : "") …` command may run here, written for PowerShell: no `;`, no variable, no redirect, no other command. For text on standard input put a here-string before it: @'⏎…⏎'@ | dsctl … --file -"
    }

    /// Makes PowerShell send text to a program as UTF-8. The one other line that may stand before a command.
    package static let utf8 = "$OutputEncoding = [System.Text.UTF8Encoding]::new($false)"

    /// The text of the command in the words PowerShell is started with, without the line that sets its output to UTF-8.
    package static func text(_ arguments: [String]) -> String? {
        guard let at = arguments.firstIndex(of: "-Command"), at + 2 == arguments.count else { return nil }
        let text = arguments[at + 1], last = utf8 + "; "
        guard text.hasPrefix("[Console]::OutputEncoding = "), let end = text.range(of: last) else { return text }
        return String(text[end.upperBound...])
    }

    /// The one `dsctl` command in `text`, written for PowerShell, maybe with text for its input before it
    /// (`@'…'@ | dsctl …`). Nil when there is anything else in it.
    package static func command(_ text: String, _ scope: AgentGate.Scope, dsctl: String) -> Command? {
        var s = Array(text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)[...], input: String?
        func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" }
        func skip(lines: Bool = false) { while let c = s.first, isSpace(c) || (lines && c == "\n") { s.removeFirst() } }
        func starts(_ word: String) -> Bool { s.starts(with: word.unicodeScalars) }
        /// A quoted text, from its opening mark to its closing one; nil when it does not end or something in it is worked out.
        func quoted() -> String? {
            var out = String.UnicodeScalarView()
            if s.first == "@" {
                guard starts("@'\n") || starts("@\"\n"), let mark = s.dropFirst().first else { return nil }
                s = s.dropFirst(2)   // the line break stays: an empty text ends at once
                while !(starts("\n") && s.dropFirst().starts(with: [mark, "@"])) {
                    guard let c = s.popFirst(), mark == "'" || (c != "$" && c != "`") else { return nil }
                    out.append(c)
                }
                s = s.dropFirst(3)
                return String(out.dropFirst())
            }
            guard let mark = s.popFirst() else { return nil }
            while let c = s.popFirst() {
                if c == mark { if s.first == mark { s.removeFirst() } else { return String(out) } }
                else if mark == "\"", c == "$" || c == "`" { return nil }
                out.append(c)
            }
            return nil
        }
        func isMark(_ c: Unicode.Scalar?) -> Bool { c == "'" || c == "\"" }

        skip(lines: true)
        if starts(utf8) {
            s = s.dropFirst(utf8.unicodeScalars.count); skip()
            guard let c = s.popFirst(), c == "\n" || c == ";" else { return nil }
            skip(lines: true)
        }
        if isMark(s.first) || s.first == "@" {
            guard let given = quoted() else { return nil }
            skip()
            guard s.popFirst() == "|" else { return nil }
            input = given + "\n"
            skip(lines: true)
        }
        // A program named in quotes is only a text without this.
        let called = s.first == "&"
        if called { s.removeFirst(); skip() } else if isMark(s.first) { return nil }
        var words: [String] = []
        while let c = s.first, c != "\n" {
            if isSpace(c) { skip(); continue }
            if starts("`\n") { s = s.dropFirst(2); continue }
            if c == "@" { guard let word = quoted() else { return nil }; words.append(word); if let next = s.first, !isSpace(next), next != "\n" { return nil }; continue }
            var word = ""
            while let c = s.first, !isSpace(c), c != "\n" {
                if isMark(c) { guard let part = quoted() else { return nil }; word += part; continue }
                if ";|&<>(){}$`@,#\r\0".unicodeScalars.contains(c) { return nil }
                word.unicodeScalars.append(c); s.removeFirst()
            }
            words.append(word)
        }
        skip(lines: true)
        guard s.isEmpty, AgentGate.allows(words, scope, dsctl: dsctl) else { return nil }
        return Command(words: Array(words.dropFirst()), input: input)
    }

    // MARK: Through the door

    /// Between two looks into the folder.
    private static let pause: TimeInterval = 0.02
    /// Inside: hands `text` out and waits for the answer. Nil when nobody answers any more.
    package static func ask(_ text: String, door: String, patience: TimeInterval = 600) -> Answer? {
        let name = door + "/" + UUID().uuidString
        guard (try? JSONEncoder().encode([text]).write(to: URL(fileURLWithPath: name + ".ask"))) != nil else { return nil }
        for _ in 0..<Int(patience / pause) {
            guard FileManager.default.fileExists(atPath: door) else { return nil }
            if let answer = (try? Data(contentsOf: URL(fileURLWithPath: name + ".answer"))).flatMap({ try? JSONDecoder().decode(Answer.self, from: $0) }) { return answer }
            Thread.sleep(forTimeInterval: pause)
        }
        return nil
    }

    /// Outside, for as long as the Agent runs: each text that comes is given to `run` once, one at a time.
    package static func serve(_ door: String, while isOpen: () -> Bool, run: (String) -> Answer) {
        var done: Set<String> = []
        while isOpen() {
            for file in ((try? FileManager.default.contentsOfDirectory(atPath: door)) ?? []).sorted() where file.hasSuffix(".ask") && !done.contains(file) {
                // Not whole yet: looked at again.
                guard let text = (try? Data(contentsOf: URL(fileURLWithPath: door + "/" + file))).flatMap({ try? JSONDecoder().decode([String].self, from: $0) })?.first else { continue }
                done.insert(file)
                try? JSONEncoder().encode(run(text)).write(to: URL(fileURLWithPath: door + "/" + file.dropLast(4) + ".answer"))
            }
            Thread.sleep(forTimeInterval: pause)
        }
    }
}
