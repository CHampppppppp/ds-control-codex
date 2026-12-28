import Foundation

/// KEY-ICONS (maintainer 2026-12-07): every key hint names a role, and the key that does that role now is drawn with
/// its icon. The table is `ui/src/components/input-icons/keys.json`, the same one the page's `KeyGlyph` reads;
/// `PadKeys+Table.swift` is generated from it. A screen draws `keys(for:swapConfirm:)` with `icons`; only text that
/// cannot hold an icon (CLI and Agent replies, combo sentences) uses `symbols`.
package enum PadKeys {
    /// The controller keys that do `role` now, after the confirm / back swap.
    package static func keys(for role: PadRole, swapConfirm: Bool) -> [String] {
        (swapConfirm ? swapped[role] : nil) ?? roles[role] ?? []
    }

    /// The same keys as plain characters (「✕」「← →」), for text that cannot hold an icon.
    package static func symbol(for role: PadRole, swapConfirm: Bool) -> String {
        keys(for: role, swapConfirm: swapConfirm).map { symbols[$0] ?? $0 }.joined(separator: " ")
    }
}
