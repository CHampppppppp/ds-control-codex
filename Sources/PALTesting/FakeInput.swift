// An injector for tests (XP-108): keeps what it was sent, in order; knows what is held; can refuse.

import Foundation
import DSBase
import PAL

public final class FakeInjector: InputInjector {
    /// Every intent taken, in order.
    public private(set) var sent: [InputIntent] = []
    /// Every intent offered, taken or not.
    public private(set) var offered: [InputIntent] = []
    /// When set, the target cannot be reached: everything but a release is refused with this reason.
    public var unreachable: String?
    /// Refuses an intent when it answers true (a release too: the system itself failed).
    public var fails: (InputIntent) -> Bool = { _ in false }
    public private(set) var heldKeys: [InputKey] = []
    public private(set) var heldButtons: MouseButtons = []
    public private(set) var textHeld = false
    public private(set) var releaseAllCalls = 0
    public var pointerLocation: CGPoint

    public init(pointer: CGPoint = .zero) { pointerLocation = pointer }

    public func submit(_ intents: [InputIntent]) throws {
        for intent in intents {
            offered.append(intent)
            if fails(intent) { throw InjectionRefusal.failed("refused by the test") }
            if let reason = unreachable, !intent.isRelease { throw InjectionRefusal.unreachable(reason) }
            take(intent)
        }
    }

    private func take(_ intent: InputIntent) {
        sent.append(intent)
        switch intent {
        case .pointerMove(let to, _, _), .warp(let to): pointerLocation = to
        case .button(let button, let down, _, _):
            if down { heldButtons.insert(MouseButtons(button)) } else { heldButtons.remove(MouseButtons(button)) }
        case .key(let key, let down, _, _):
            heldKeys.removeAll { $0 == key }
            if down { heldKeys.append(key) }
        case .text(_, let down): textHeld = down
        case .scroll: break
        }
    }

    /// Releases what is held: keys in the reverse of the order they went down, then buttons. Nothing when nothing is.
    public func releaseAll() {
        releaseAllCalls += 1
        for key in heldKeys.reversed() { sent.append(.key(key, down: false, modifiers: [], report: .key)) }
        heldKeys = []
        for button in MouseButton.allCases where heldButtons.contains(MouseButtons(button)) {
            sent.append(.button(button, down: false, clicks: 0, at: pointerLocation))
        }
        heldButtons = []
        if textHeld { sent.append(.text("", down: false)); textHeld = false }
    }

    /// Forgets what was recorded, keeping what is held.
    public func clear() { sent = []; offered = [] }
    public var nothingHeld: Bool { heldKeys.isEmpty && heldButtons.isEmpty && !textHeld }
}
