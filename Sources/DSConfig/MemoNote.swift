import DSBase
import Foundation

/// AC-COVER B9: one note of 随手记 as text: the header DS Control writes between two `---` lines, and the Markdown
/// under it. Everything here is worked out from the text alone: the file name, the files the text links (`图片/…`,
/// `附件/…`), how long it is. The App's `MemoStore` keeps the folder; `dsctl memo` reads the same rules.
package struct MemoNote: Equatable {
    /// The note's own name in commands: the recording's (`20261127-210512`). Nil in a note written before notes had
    /// one, until the App gives it one (`MemoStore.assignIDs`).
    package var id: String?
    package var title = ""
    package var time: Date?
    package var seconds = 0.0
    package var tags: [String] = []
    /// `录音/20261127-210512.m4a`.
    package var audio: String?
    package var text = ""
    /// Links of the issues raised from the note.
    package var issues: [String] = []
    /// Header lines DS Control does not write itself (the user's, another app's), kept as they are.
    package var extra: [String] = []
    /// The file has the header at all.
    package var headed = false

    package init(id: String? = nil, title: String = "", time: Date? = nil, seconds: Double = 0, tags: [String] = [], audio: String? = nil,
                 text: String = "", issues: [String] = [], extra: [String] = [], headed: Bool = true) {
        self.id = id; self.title = title; self.time = time; self.seconds = seconds; self.tags = tags; self.audio = audio
        self.text = text; self.issues = issues; self.extra = extra; self.headed = headed
    }

    // MARK: The file

    package static func quoted(_ value: String) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes])) ?? Data(), encoding: .utf8)
            .map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }
    private static func minutes() -> DateFormatter {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH:mm"
        return format
    }

    /// The whole file. `time` falls back to `fallback` (a note written before it had one).
    package func file(time fallback: Date = Date()) -> String {
        var header = id.map { ["id: " + $0] } ?? []
        header += ["title: " + Self.quoted(title), "time: " + Self.minutes().string(from: time ?? fallback), "duration: \(Int(seconds.rounded()))",
                   "tags: [" + tags.map(Self.quoted).joined(separator: ", ") + "]", "audio: " + Self.quoted(audio ?? "")]
        if !issues.isEmpty { header.append("issues: [" + issues.map(Self.quoted).joined(separator: ", ") + "]") }
        return (["---"] + header + extra + ["---", "", text, ""]).joined(separator: "\n")
    }

    package static func parse(_ file: String) -> MemoNote {
        var note = MemoNote(headed: false), lines = file.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { note.text = file; return note }
        note.headed = true
        func string(_ value: Substring) -> String? { "[\(value)]".data(using: .utf8).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String] }?.first }
        func list(_ value: Substring) -> [String] { value.data(using: .utf8).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String] } ?? [] }
        let format = minutes()
        for line in lines[1..<end] {
            if line.hasPrefix("id: ") {
                let value = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
                note.id = (string(Substring(value)) ?? value).nilIfEmpty
            } else if line.hasPrefix("title: ") { note.title = string(line.dropFirst(7)) ?? "" }
            else if line.hasPrefix("time: ") { note.time = format.date(from: String(line.dropFirst(6))) }
            else if line.hasPrefix("duration: ") { note.seconds = Double(line.dropFirst(10)) ?? 0 }
            else if line.hasPrefix("tags: ") { note.tags = list(line.dropFirst(6)) }
            else if line.hasPrefix("issues: ") { note.issues = list(line.dropFirst(8)) }
            else if line.hasPrefix("audio: ") { note.audio = string(line.dropFirst(7)).flatMap { $0.isEmpty ? nil : $0 } }
            else { note.extra.append(String(line)) }
        }
        var body = lines[(end + 1)...]
        if body.first == "" { body = body.dropFirst() }
        note.text = String(body.joined(separator: "\n").reversed().drop { $0 == "\n" }.reversed())
        return note
    }

    // MARK: The id

    /// `20261127-210512`: a recording's name, and so its note's id.
    package static func id(_ time: Date) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyyMMdd-HHmmss"
        return format.string(from: time)
    }
    /// An id is a plain name, so it can also name a folder: 1–64 of `A–Z a–z 0–9 . _ -`, not starting with a dot.
    package static func validID(_ id: String) -> Bool {
        (1...64).contains(id.count) && !id.hasPrefix(".")
            && id.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-").contains($0) }
    }
    /// The id a note without one is given: its recording's name, else the minute it was made, else `fallback`.
    package func idBase(fallback: Date) -> String {
        if let audio, audio.hasPrefix("录音/") {   // l10n: data (a name on disk and in note links, never translated)
            let stem = ((audio as NSString).lastPathComponent as NSString).deletingPathExtension
            if Self.validID(stem) { return stem }
        }
        return Self.id(time ?? fallback)
    }
    /// `base`, else `base-2`, `base-3`… the first one `taken` does not have.
    package static func unused(_ base: String, taken: Set<String>) -> String {
        var id = base, copy = 2
        while taken.contains(id) { id = "\(base)-\(copy)"; copy += 1 }
        return id
    }
    /// The file with its id set and nothing else touched: the `id:` line replaced, or put first in the header. Nil
    /// when the file has no header.
    package static func setting(id: String, in file: String) -> String? {
        var lines = file.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        if let line = lines[1..<end].firstIndex(where: { $0.hasPrefix("id: ") }) { lines[line] = "id: " + id } else { lines.insert("id: " + id, at: 1) }
        return lines.joined(separator: "\n")
    }

    // MARK: Names

    /// `2026-11-16 1530`: the start of every default title and every file name.
    package static func stamp(_ time: Date) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HHmm"
        return format.string(from: time)
    }
    /// What no file name may hold on macOS or Windows; the notes have the same names on both, as the folder may be shared.
    private static let notInAName = CharacterSet(charactersIn: "/:\\*?\"<>|").union(.newlines)
        .union(CharacterSet(charactersIn: "\u{0}"..."\u{1F}")).union(CharacterSet(charactersIn: "\u{7F}"..."\u{9F}"))   // not `.controlCharacters`: that has the joiner inside 👨‍👩‍👧 too
    /// Always starts with the stamp, without repeating it when the title already does. The stamp also keeps it from being
    /// one of the names Windows has for devices (`CON`), and the `.md` after it from ending in a dot or a blank.
    package static func fileName(title: String, time: Date) -> String {
        let stamp = stamp(time)
        var safe = title.components(separatedBy: notInAName).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if safe.hasPrefix(stamp) { safe = safe.dropFirst(stamp.count).trimmingCharacters(in: .whitespaces) }
        return stamp + (safe.isEmpty ? "" : " " + String(safe.prefix(40)))
    }
    /// The title is still the one the review window starts with (`MemoDialog`): the stamp, then the text's first 20
    /// characters with blanks made single spaces.
    package var defaultTitle: Bool {
        guard let time else { return title.isEmpty }
        let stamp = Self.stamp(time)
        guard title.hasPrefix(stamp) else { return title.isEmpty }
        let after = title.dropFirst(stamp.count).trimmingCharacters(in: .whitespaces)
        let start = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return after.isEmpty || (after.count <= 20 && start.hasPrefix(after))
    }

    // MARK: Links

    // Design MEMO-MD: images inserted into a note sit in `图片/`; the text points at them as `![](图片/name)`.
    // Design MEMO-RICH R7: any other file sits in `附件/` under (nearly) its own name, as `[name](附件/name)`.
    package static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
    static let unsafe = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/\\()[]<>#%?:*\"|"))
    package static func imageName(_ name: String) -> Bool {
        attachmentName(name) && imageTypes.contains((name as NSString).pathExtension.lowercased())
    }
    package static func attachmentName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.unicodeScalars.allSatisfy { !unsafe.contains($0) && !CharacterSet.controlCharacters.contains($0) }
    }
    private static let imageReference = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]\(图片/([^)\s]+)\)"#)   // l10n: data (a name on disk and in note links, never translated)
    private static let attachmentReference = try! NSRegularExpression(pattern: #"(?<!!)\[[^\]\n]*\]\(附件/([^)\s]+)\)"#)   // l10n: data (a name on disk and in note links, never translated)
    private static func names(_ pattern: NSRegularExpression, in text: String, valid: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }.filter { valid($0) && seen.insert($0).inserted }
    }
    /// The images a note's text shows, by file name, in order, each once.
    package static func images(in text: String) -> [String] { names(imageReference, in: text, valid: imageName) }
    /// The attachments a note's text links, by file name, in order, each once.
    package static func attachments(in text: String) -> [String] { names(attachmentReference, in: text, valid: attachmentName) }
    /// Every stored file the text points at, as `图片/name` or `附件/name`.
    package static func files(in text: String) -> [String] { images(in: text).map { "图片/" + $0 } + attachments(in: text).map { "附件/" + $0 } }   // l10n: data (a name on disk and in note links, never translated)
    /// A file's own name made safe for a Markdown link and the folder: blanks and link characters become `-`.
    package static func attachmentFileName(_ original: String) -> String {
        var name = String(String.UnicodeScalarView(original.unicodeScalars.map { unsafe.contains($0) || CharacterSet.controlCharacters.contains($0) ? "-" : $0 }))
        while name.hasPrefix(".") { name.removeFirst() }
        while name.hasSuffix(".") { name.removeLast() }                     // Windows drops it, and the link would point at nothing
        if Files.namesDevice(name) { name = "-" + name }
        return name.isEmpty || (name as NSString).deletingPathExtension.isEmpty ? "附件" + (name.isEmpty ? "" : name) : name   // l10n: data (a name on disk and in note links, never translated)
    }

    // MARK: Size

    /// Characters, not counting blanks and line breaks.
    package static func characters(_ text: String) -> Int { text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count }
    /// Blocks of text between blank lines.
    package static func paragraphs(_ text: String) -> Int {
        text.components(separatedBy: "\n").split { $0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
