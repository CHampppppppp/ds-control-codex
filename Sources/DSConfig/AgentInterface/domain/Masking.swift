import Foundation

/// Cleaning and masking the values read from fields: zero-width characters removed, secure fields never shown.
package enum PickMasking {
    /// What a secure field with a value shows in place of the value.
    package static let mask = "••••"
    /// A one-line preview is cut to this many characters (the last one an ellipsis).
    package static let maxPreviewChars = 32

    /// Removes zero-width characters (`U+200B`–`U+200D`, `U+FEFF`) that break substring matching in rich text.
    package static func stripZeroWidth(_ raw: String) -> String {
        let zeroWidth: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}"]
        var out = String.UnicodeScalarView()
        out.append(contentsOf: raw.unicodeScalars.filter { !zeroWidth.contains($0) })
        return String(out)
    }

    /// A one-line preview: whitespace folded, cut to `maxPreviewChars`; the mask for a secure field.
    package static func preview(_ raw: String?, secure: Bool) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if secure { return mask }
        let folded = stripZeroWidth(raw).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !folded.isEmpty else { return nil }
        return folded.count > maxPreviewChars ? String(folded.prefix(maxPreviewChars - 1)) + "…" : folded
    }

    /// The whole value up to `PickRegistry.maxFullValueChars`; the mask for a secure field.
    package static func full(_ raw: String?, secure: Bool) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if secure { return mask }
        let cleaned = stripZeroWidth(raw)
        guard !cleaned.isEmpty else { return nil }
        let max = PickRegistry.maxFullValueChars
        return cleaned.count > max ? String(cleaned.prefix(max)) + "…" : cleaned
    }
}
