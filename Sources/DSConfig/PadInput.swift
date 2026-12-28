import Foundation

// AC-CORE: moved from DesktopInput.swift and Desktop.swift (a binding names these buttons, mouse buttons and keys; the
// validator and the catalog read them). The App keeps its old names as typealiases (`DesktopInput.Button` …).

/// The controller's buttons, as desktop input sees them, named for the buttons printed on the DualSense.
/// KBD-SHIFT (12-09): these used to carry GameController's names — `options` for Create and `menu` for Options — and the
/// floating keyboard drew the Options icon for a switch that Create worked. The decoded frame (`PadFrame.buttonMap`)
/// and the icons (`keys.json`) now say the same name for the same button.
package enum PadButton: CaseIterable, Hashable {
    case cross, circle, square, triangle, l1, r1, options, create, l3, home, up, down, left, right
    /// The binding slot a button is under.
    package static func slot(_ button: PadButton) -> String {
        button == .options ? "options" : String(describing: button)
    }
}
package enum DeskMouse: CaseIterable, Hashable { case left, right, center }
package enum DeskKey: Equatable { case enter, lineBreak, backspace, window, app, tab, backTab, escape, space, up, down, left, right }

/// TSK-INPUT: the shipped hold time and double-press window of a combo (`parameters` may change both).
package enum ComboTiming {
    package static let holdTime = 0.4, doubleWindow = 0.25
}

/// CFG-AGENT: the kinds of notice an external script can send (`ds-pad notify`).
package enum AgentKind: String, CaseIterable {
    case done, approval, error
    /// The haptic event and light state of the same name (`HapticCues.swift`, `LightStates.swift`).
    package var event: String { "agent-" + rawValue }
}

extension KeyTable {
    /// The key and modifiers a desktop key sends; `window` is the configuration's `cmd_grave` plan. XP-104: neutral
    /// keys (the App's `KeyTable.plan` turns them into its codes).
    package static func chord(for key: DeskKey, window: () -> (Key, KeyModifiers)) -> (Key, KeyModifiers) {
        switch key {
        case .enter: (.enter, [])
        case .lineBreak: (.enter, .shift)
        case .backspace: (.backspace, [])
        case .window: window()
        case .app: (.tab, .primary)
        case .tab: (.tab, [])
        case .escape: (.escape, [])
        case .space: (.space, [])
        case .backTab: (.tab, .shift)
        case .up: (.arrowUp, [])
        case .down: (.arrowDown, [])
        case .left: (.arrowLeft, [])
        case .right: (.arrowRight, [])
        }
    }
}

/// Spec §7.1's `pad.key` (moved from PadMode.swift).
package enum PadKey: String, CaseIterable {
    case up, down, left, right, confirm, back, primary, options, prevTab, nextTab, prevSection, nextSection, home
}

/// R7: the keyboard's media keys (moved from MacroRunner.swift; the App sends them).
package enum MediaKey: String {
    case volume_up, volume_down, volume_mute, media_play, media_next, media_prev
}

extension KeyTable {
    /// What `open:` may name: an absolute or home path, a URL with a scheme, or an app name (moved from MacroRunner).
    package static func validOpen(_ target: String) -> Bool {
        guard (1...1024).contains(target.utf8.count),
              !target.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        if target.hasPrefix("/") || target.hasPrefix("~") { return true }
        // XP-105: an app written for a system (`mac:`, `win:`) or by alias (`app:`).
        if AppRef.isPrefixed(target) { return AppRef.isValidPrefixed(target) }
        if target.contains(":") { return URL(string: target)?.scheme != nil }
        return target.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }
}
