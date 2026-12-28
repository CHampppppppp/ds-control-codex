import Foundation

/// AC-CORE: the key tables a configuration is checked and planned with, moved from `KeyboardOutput` (which keeps
/// `Shortcut`, `Symbol`, `modifierFlag` and `validText` under their old names) and `Desktop.keyPlan`.
/// XP-104: the keys are the neutral `Key`; the App turns them into its system's codes (`ds-pad/MacKeys.swift`).
package enum KeyTable {
    package enum Shortcut: String, CaseIterable {
        case paste, copy, cut, undo, selectAll, redo, save, interrupt, zoomIn, zoomOut, reset, screenshot_full, screenshot_area
        /// The shipped chord on macOS (`SemanticActions` has every system's).
        package var chord: (Key, KeyModifiers) {
            switch self {
            case .paste: return (Key(name: "KeyV")!, .primary)
            case .copy: return (Key(name: "KeyC")!, .primary)
            case .undo: return (Key(name: "KeyZ")!, .primary)
            case .selectAll: return (Key(name: "KeyA")!, .primary)
            case .redo: return (Key(name: "KeyZ")!, [.primary, .shift])
            case .cut: return (Key(name: "KeyX")!, .primary)
            case .save: return (Key(name: "KeyS")!, .primary)
            case .interrupt: return (Key(name: "KeyC")!, .control)
            case .zoomIn: return (Key(name: "Equal")!, .primary)
            case .zoomOut: return (Key(name: "Minus")!, .primary)
            case .reset: return (Key(name: "Digit0")!, .primary)
            case .screenshot_full: return (Key(name: "Digit3")!, [.primary, .shift])
            case .screenshot_area: return (Key(name: "Digit4")!, [.primary, .shift])
            }
        }
    }
    package enum Symbol { case slash, at }
    /// The modifier a key holds down, if it is one.
    package static func modifier(for key: Key) -> KeyModifiers? { key.role.map(KeyModifiers.init) }
    package static func validText(_ text: String) -> Bool {
        !text.isEmpty && text.utf16.count <= 512 && !text.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
        }
    }
}
