import Foundation

/// MT-01: tidying fixes a transcript, it never shortens it. The gate every tidy
/// write passes (`memo write --tidied`, each `--page`, and the runner's look after the Agent ends) and the route a note
/// takes: a short one is written whole, a long one page by page into a draft the note only takes once every page is in.
package enum MemoTidyGate {
    /// A tidied text keeps at least this share of the original's real characters.
    package static let keep = 0.9
    /// Above this many real characters a note is tidied page by page (the long route).
    package static let longCharacters = 6000
    /// About how many real characters one tidy page holds.
    package static let pageCharacters = 3000

    /// Filler words a tidy may leave out (嗯、对、就是 …): not counted on either side. Longest first.
    static let fillers = ["就是说", "就是", "然后", "那个", "这个", "的话", "嗯", "啊", "呃", "额", "哦", "噢", "诶", "欸", "唉", "哈", "呀", "嘛", "对"]   // l10n: data (words counted out of a transcript, never shown)

    /// The text as counted: no blanks, punctuation, symbols or Markdown marks, and no filler words.
    package static func real(_ text: String) -> [Character] {
        let skip = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        var kept = String(String.UnicodeScalarView(text.unicodeScalars.filter { !skip.contains($0) }))
        for word in fillers { kept = kept.replacingOccurrences(of: word, with: "") }
        return Array(kept)
    }
    package static func count(_ text: String) -> Int { real(text).count }

    /// How a tidied text falls short of its original.
    package struct Shortfall: Equatable {
        /// Real characters, before and after.
        package var original: Int
        package var tidied: Int
        /// Whole percent of the original kept (rounded down).
        package var percent: Int { original == 0 ? 100 : tidied * 100 / original }
        /// Where it first stops matching: about this many real characters into the original, and the original's
        /// words there (nil when every part is still found).
        package var at: Int?
        package var words: String?
    }

    /// Nil when `tidied` keeps enough of `original`.
    package static func check(original: String, tidied: String) -> Shortfall? {
        let was = count(original), now = count(tidied)
        guard Double(now) < Double(was) * keep else { return nil }
        let miss = firstMiss(original: original, tidied: tidied)
        return Shortfall(original: was, tidied: now, at: miss?.at, words: miss?.words)
    }

    /// The first stretch of the original (about 200 real characters, whole sentences) whose four-character runs are
    /// mostly not in the tidied text: where the tidy stopped following it.
    static func firstMiss(original: String, tidied: String) -> (at: Int, words: String)? {
        let theirs = Set(shingles(real(tidied)))
        var at = 0
        for part in sentences(original, about: 200) {
            let runs = shingles(real(part))
            if runs.count >= 8, Double(runs.filter(theirs.contains).count) < Double(runs.count) * 0.5 {
                let start = part.trimmingCharacters(in: .whitespacesAndNewlines)
                return (at, start.count > 24 ? String(start.prefix(24)) + "…" : start)
            }
            at += count(part)
        }
        return nil
    }
    static func shingles(_ chars: [Character]) -> [String] {
        chars.count < 4 ? [] : (0...(chars.count - 4)).map { String(chars[$0..<$0 + 4]) }
    }

    /// Where a sentence may end.
    static let ends: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "\n"]   // l10n: data (sentence ends in a transcript, never shown)

    /// The text cut into pieces of about `size` real characters, each ending at the first sentence end or line break
    /// past the size; joined they are the text again.
    package static func sentences(_ text: String, about size: Int) -> [String] {
        var pieces: [String] = [], piece = "", counted = 0
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            piece.append(ch)
            if !(ch.isWhitespace || ch.isPunctuation || ch.isSymbol) { counted += 1 }
            i += 1
            guard counted >= size, ends.contains(ch) else { continue }
            while i < chars.count, chars[i].isNewline { piece.append(chars[i]); i += 1 }
            pieces.append(piece); piece = ""; counted = 0
        }
        if !piece.isEmpty {
            if pieces.isEmpty || piece.contains(where: { !$0.isWhitespace }) { pieces.append(piece) } else { pieces[pieces.count - 1] += piece }
        }
        return pieces
    }

    /// The long route's pages, nil for a note short enough to write whole.
    package static func pages(_ text: String) -> [String]? {
        guard count(text) > longCharacters else { return nil }
        return sentences(text, about: pageCharacters)
    }
    /// The tidied pages as one text: each trimmed, a blank line between.
    package static func joined(_ pages: [String]) -> String {
        pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
