import Foundation

extension WheelSymbols {
    /// What a droplet wears when nothing else is said (and what an unknown emoji from an older file becomes).
    package static let fallback = "star", folder = "folder"

    /// TB-04: the symbol an emoji from a file written before TB-04 is read as. The emoji presentation selector is ignored.
    package static func symbol(forEmoji text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let hit = fromEmoji[t] { return hit }
        let bare = String(String.UnicodeScalarView(t.unicodeScalars.filter { $0.value != 0xFE0F }))
        return fromEmoji.first { String(String.UnicodeScalarView($0.key.unicodeScalars.filter { $0.value != 0xFE0F })) == bare }?.value ?? fallback
    }

    /// The names that contain `word` (any case), in the picker's order.
    package static func matching(_ word: String) -> [String] {
        let w = word.lowercased().trimmingCharacters(in: .whitespaces)
        return groups.flatMap(\.names).filter { w.isEmpty || $0.contains(w) }
    }

    /// Up to three names close to a name that is not a symbol: those it starts or that contain it, else those sharing a word.
    package static func near(_ word: String) -> [String] {
        let w = word.lowercased()
        let all = groups.flatMap(\.names)
        let starts = all.filter { $0.hasPrefix(w) || w.hasPrefix($0) }, contains = all.filter { $0.contains(w) }
        let parts = Set(w.split(separator: "-").map(String.init))
        let shares = all.filter { !parts.isDisjoint(with: $0.split(separator: "-").map(String.init)) }
        var out: [String] = []
        for name in starts + contains + shares where !out.contains(name) { out.append(name) }
        return Array(out.prefix(3))
    }
}
