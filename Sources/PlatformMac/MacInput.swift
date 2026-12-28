// Input intents as CGEvents (XP-108, design §3.2): each intent becomes the event the App made for it before, field
// for field (ds-pad's KeyboardOutput.swift and Desktop.swift are the reference; the equivalence test in
// ds-padTests/InputEquivalenceTests compares the two).
//
//   .key, report .key             keyboard event of the key's code; flags = the intent's modifiers; a release has its
//                                 text cleared (so no character is inferred from the layout)
//   .key, report .modifierChange  the same event with type flagsChanged; text untouched
//   .text                         keyboard event of code 0, no flags; the press carries the characters, the release
//                                 has its text cleared
//   .button                       mouse down/up of that button at the point; the click state is set when `clicks` > 0
//   .pointerMove                  mouseMoved, or leftMouseDragged while the left button is held; the deltas are set
//   .scroll (.pixel, no phase)    scrollWheelEvent2, pixel units, wheel1 = dy, wheel2 = dx
//   .warp                         CGWarpMouseCursorPosition

import CoreGraphics
import Foundation
import PAL

public final class MacInjector: InputInjector {
    /// The source every event is made from; the App's has always been the HID system state.
    public static let source = CGEventSource(stateID: .hidSystemState)

    private let source: CGEventSource?
    private let post: (CGEvent) throws -> Void
    /// Makes the event of a mouse button; a seam for tests.
    private let makeButton: (CGEventSource?, CGEventType, CGPoint, CGMouseButton) -> CGEvent?
    /// A reason when the target cannot be reached now; nil when it can. A release is sent regardless.
    public var unreachable: () -> String? = { nil }
    /// GO-1: a scroll is placed at its intent's point (the Agent scrolls at an element, not under the cursor); the
    /// controller's scrolls go where the cursor is, as they always did.
    public var placesScrolls = false
    private var heldKeys: [(key: InputKey, report: KeyReport)] = []
    private var heldButtons: MouseButtons = []

    public init(source: CGEventSource? = MacInjector.source,
                makeButton: @escaping (CGEventSource?, CGEventType, CGPoint, CGMouseButton) -> CGEvent? = {
                    CGEvent(mouseEventSource: $0, mouseType: $1, mouseCursorPosition: $2, mouseButton: $3)
                },
                post: @escaping (CGEvent) throws -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.source = source; self.makeButton = makeButton; self.post = post
    }

    public var pointerLocation: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    public static func flags(_ modifiers: InputModifiers) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers.contains(.primary) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.alt) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.fn) { flags.insert(.maskSecondaryFn) }
        if modifiers.contains(.capsLock) { flags.insert(.maskAlphaShift) }
        return flags
    }

    private static func clearText(_ event: CGEvent) {
        // A nil pointer asks CGEvent to infer the layout character; a non-nil pointer with zero length clears it.
        var empty: UniChar = 0
        event.keyboardSetUnicodeString(stringLength: 0, unicodeString: &empty)
    }

    /// The event for one intent; nil when the system could not make it, or the intent has no event (a warp).
    public func event(for intent: InputIntent) -> CGEvent? {
        switch intent {
        case .key(let key, let down, let modifiers, let report):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key.code), keyDown: down) else { return nil }
            if report == .modifierChange { event.type = .flagsChanged }
            event.flags = Self.flags(modifiers)
            if report == .key, !down { Self.clearText(event) }
            return event
        case .text(let text, let down):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return nil }
            event.flags = []
            let units = Array(text.utf16)
            if down, !units.isEmpty { event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
            if !down { Self.clearText(event) }
            return event
        case .button(let button, let down, let clicks, let at):
            let type: CGEventType, cgButton: CGMouseButton
            switch button {
            case .left: type = down ? .leftMouseDown : .leftMouseUp; cgButton = .left
            case .right: type = down ? .rightMouseDown : .rightMouseUp; cgButton = .right
            case .middle: type = down ? .otherMouseDown : .otherMouseUp; cgButton = .center
            }
            guard let event = makeButton(source, type, at, cgButton) else { return nil }
            if clicks > 0 { event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
            return event
        case .pointerMove(let to, let delta, let held):
            let type: CGEventType = held.contains(.left) ? .leftMouseDragged : .mouseMoved
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: .left) else { return nil }
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.dx.rounded()))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.dy.rounded()))
            return event
        case .scroll(let pixels, _, _, let at, let mode):
            let event = CGEvent(scrollWheelEvent2Source: source, units: mode == .pixel ? .pixel : .line, wheelCount: 2,
                                wheel1: Int32(pixels.dy.rounded()), wheel2: Int32(pixels.dx.rounded()), wheel3: 0)
            if placesScrolls { event?.location = at }
            return event
        case .warp: return nil
        }
    }

    public func submit(_ intents: [InputIntent]) throws {
        for intent in intents {
            if !intent.isRelease, let reason = unreachable() { throw InjectionRefusal.unreachable(reason) }
            if case .warp(let to) = intent {
                guard CGWarpMouseCursorPosition(to) == .success else { throw InjectionRefusal.failed("CGWarpMouseCursorPosition") }
                continue
            }
            guard let event = event(for: intent) else { throw InjectionRefusal.failed("CGEvent could not be made") }
            do { try post(event) } catch { throw InjectionRefusal.failed("\(error)") }
            note(intent)
        }
    }

    private func note(_ intent: InputIntent) {
        switch intent {
        case .key(let key, let down, _, let report):
            heldKeys.removeAll { $0.key == key }
            if down { heldKeys.append((key, report)) }
        case .button(let button, let down, _, _):
            if down { heldButtons.insert(MouseButtons(button)) } else { heldButtons.remove(MouseButtons(button)) }
        case .text, .pointerMove, .scroll, .warp: break
        }
    }

    /// Releases what went down through this injector and has not come up: keys in the reverse of their order (each
    /// as the kind of event it went down as), then buttons. What cannot be released now stays on the books for the next call.
    public func releaseAll() {
        for held in heldKeys.reversed() {
            try? submit([.key(held.key, down: false, modifiers: [], report: held.report)])
        }
        let location = pointerLocation
        for button in MouseButton.allCases where heldButtons.contains(MouseButtons(button)) {
            try? submit([.button(button, down: false, clicks: 0, at: location)])
        }
    }
}
