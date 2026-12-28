// PICK-PAD (design §2.5): the input behind AX picking — a click (or right click) where the AX action
// did not work, scrolling at the selected element, and Esc. Global points, top-left origin (CGEvent space).
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import DSConfig
import Foundation

enum PickInput {
    /// GO-1: pick builds no events of its own. Its clicks, scrolls, Esc and keys go through `Desktop` (pointer) and
    /// `Desktop.agentKeyboard` (keys), signed `.agent`, which is how `PickPersonInput` tells them from the person's.
    /// How a scroll reaches the element under the selection (supervisor change 5): `Desktop.ScrollDelivery`, one
    /// switch, checked on the real machine.
    static var scrollMode = Desktop.ScrollDelivery.atLocation

    static let liveClick: (CGPoint) -> Void = { click(at: $0, right: false) }
    static let liveScroll: (Double, Double, CGPoint) -> Void = { scroll(dx: $0, dy: $1, at: $2) }
    private static var keyboard: KeyboardOutput { Desktop.agentKeyboard }

    /// A click at `point`: the cursor goes there for it and back afterwards.
    static func click(at point: CGPoint, right: Bool) {
        let back = Desktop.cursorLocation()
        let button: CGMouseButton = right ? .right : .left
        Desktop.moveCursor(to: point, as: .agent)
        Desktop.mouseButton(button, down: true, at: point, as: .agent)
        Desktop.mouseButton(button, down: false, at: point, as: .agent)
        // A right click leaves a menu open under the cursor: putting the cursor back must not hover over its items,
        // so it goes back without a move event.
        Desktop.warp(back)
    }

    /// Scrolls by `dx`, `dy` pixels (the web layer's signs: +dy shows what is further down) at `point`.
    static func scroll(dx: Double, dy: Double, at point: CGPoint) {
        Desktop.scroll(dx: Int32(-dx.rounded()), dy: Int32(-dy.rounded()), at: point, as: .agent, delivery: scrollMode)
    }

    static func escape() { keyboard.send(code: 53) }

    /// Resolves the physical virtual keycode that produces `character` under the active keyboard layout (so `⌘A` works
    /// on AZERTY / QWERTZ / Dvorak instead of sending `⌘Q` via hardcoded QWERTY keycode 0).
    static var keyCodeForCharacter: (Character) -> CGKeyCode? = { target in
        let want = String(target).lowercased()
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            let kbType = UInt32(LMGetKbdType())
            for code in UInt16(0)..<128 {
                var deadKeys: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, kbType,
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
                if status == noErr, length > 0,
                   String(utf16CodeUnits: chars, count: length).lowercased() == want {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }

    /// One key, the flags on it alone (as the person presses a chord), through the Agent's keyboard.
    private static func postKey(_ code: CGKeyCode, flags: CGEventFlags = []) { keyboard.send(code: code, flags: flags) }
    /// Text as key events, in chunks of at most 20 UTF-16 units (never splitting a surrogate pair).
    private static func postText(_ text: String) { keyboard.send(text: text, checked: false) { true } }

    /// Enters `text` into the currently focused native input control without touching `NSPasteboard`.
    /// - `.fill`: selects all (`⌘A`), clears (`Delete`), then types `text` via UTF-16 `CGEvent` chunks.
    /// - `.insert`: collapses any active selection to its trailing edge (`→`) when `collapseSelection` is true, then inserts `text`.
    static func enterText(_ text: String, mode: PickTextMode, collapseSelection: Bool = true) {
        switch mode {
        case .fill:
            let selectAllCode = keyCodeForCharacter("a") ?? 0
            postKey(selectAllCode, flags: .maskCommand)  // ⌘A: select existing field text (layout-aware)
            postKey(51)                                  // Delete: clear selection cleanly even when `text` is empty
        case .insert:
            if collapseSelection {
                postKey(124)                             // RightArrow: collapse auto-selected text to its end without deleting
            }
        }

        let segments = text.components(separatedBy: "\n")
        for (segIdx, segment) in segments.enumerated() {
            postText(segment)
            if segIdx < segments.count - 1 {
                // Option+Return inserts a newline in multi-line fields without firing a dialog's default OK button.
                postKey(36, flags: .maskAlternate)
            }
        }
    }

    /// PICK-KEYS: one key combination, as key codes (`KeyNames`): the modifiers are held as flags on the one other key.
    /// A letter, digit or symbol key is looked up in the active keyboard layout, so `cmd+a` is ⌘A on AZERTY too.
    static func chord(_ codes: [Int]) {
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        for code in codes {
            if let flag = KeyTable.modifierFlag(for: CGKeyCode(code)) { flags.insert(flag); continue }
            let name = KeyNames.name(code)
            key = (name.count == 1 ? name.first.flatMap(keyCodeForCharacter) : nil) ?? CGKeyCode(code)
        }
        guard let key else { return }
        postKey(key, flags: flags)
    }

    /// PICK-KEYS: one line of text as key events to whatever has the keyboard: no ⌘A, no selection change, no line end.
    static func type(_ text: String) { postText(text) }

    /// The D1 write fallback for a page field that refused the value: the person's clipboard is saved, `text` put on
    /// it (marked transient, so clipboard managers skip it), ⌘A for `fill`, ⌘V, and after `restoreAfter` (the app reads
    /// the clipboard on its own time) the saved items go back, unless something else wrote the clipboard meanwhile.
    static func paste(_ text: String, mode: PickTextMode, restoreAfter: Double = 0.35, _ done: @escaping () -> Void) {
        let board = NSPasteboard.general
        let saved: [NSPasteboardItem] = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        board.clearContents()
        board.setString(text, forType: .string)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ours = board.changeCount
        if mode == .fill { postKey(keyCodeForCharacter("a") ?? 0, flags: .maskCommand) }
        postKey(keyCodeForCharacter("v") ?? 9, flags: .maskCommand)
        AppEngine.loop.schedule(after: restoreAfter) {
            if board.changeCount == ours {
                board.clearContents()
                if !saved.isEmpty { board.writeObjects(saved) }
            }
            done()
        }
    }
}
