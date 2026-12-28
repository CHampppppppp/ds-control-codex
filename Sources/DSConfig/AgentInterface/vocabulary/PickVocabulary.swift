import Foundation

/// How `pick` words are written: element ids, seconds, and words from the registry's lists. The one place that reads
/// and writes them; the entry and the describer both call here.
package enum PickVocabulary {
    /// An element id is `<generation>:<index>` (`1:0`, `12:34`): generation from 1, no leading zeros.
    package static func isElementID(_ word: String) -> Bool {
        let parts = word.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let g = Int(parts[0]), let i = Int(parts[1]), g >= 1, i >= 0 else { return false }
        return String(g) == parts[0] && String(i) == parts[1]
    }

    /// Digits on both sides of one `:` (`0:0`, `01:0`) that still break the id rules: refused, never searched for.
    package static func isMalformedElementID(_ word: String) -> Bool {
        guard !isElementID(word) else { return false }
        let parts = word.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        return parts.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// Seconds written as `1.5` or `1.5s`; nil when it is not a finite number.
    package static func seconds(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let value = Double(cleaned.hasSuffix("s") ? String(cleaned.dropLast()) : cleaned), value.isFinite else { return nil }
        return value
    }

    /// The word as the registry spells it (lower case), when it is one of `list`.
    package static func word(_ raw: String, in list: [String]) -> String? {
        let lower = raw.lowercased()
        return list.contains(lower) ? lower : nil
    }
}
