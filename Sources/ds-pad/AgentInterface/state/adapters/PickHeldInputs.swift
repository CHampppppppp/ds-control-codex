// PICK-GO (GO-3) adapter: what is held down now, for the status line every reply ends with (§三 `@`). Read from the
// system, so it says what the person holds as well as anything the Agent left down.
import AppKit
import CoreGraphics

enum PickHeldInputs {
    /// Modifier flags and their key names (the names `k` takes; data, not prose).
    static let modifiers: [(CGEventFlags, String)] = [
        (.maskCommand, "cmd"), (.maskShift, "shift"), (.maskAlternate, "option"), (.maskControl, "ctrl"), (.maskSecondaryFn, "fn"),  // l10n: data (key names)
    ]
    /// Mouse buttons by their bit in `NSEvent.pressedMouseButtons`.
    static let buttons: [(Int, String)] = [(0, "mouse-left"), (1, "mouse-right"), (2, "mouse-middle")]  // l10n: data (button names)

    static func names(flags: CGEventFlags, mouse: Int) -> [String] {
        modifiers.filter { flags.contains($0.0) }.map(\.1) + buttons.filter { mouse & (1 << $0.0) != 0 }.map(\.1)
    }

    static func live() -> [String] {
        names(flags: CGEventSource.flagsState(.combinedSessionState), mouse: NSEvent.pressedMouseButtons)
    }
}
