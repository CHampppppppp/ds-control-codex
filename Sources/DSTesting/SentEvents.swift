// What reaches the system, as tests read it: one value for each key, button, move and scroll. Keys have macOS numbers on every system.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// One intent an injector was asked for.
struct SentEvent: Equatable {
    enum Kind { case keyDown, keyUp, flagsChanged, leftMouseDown, leftMouseUp, rightMouseDown, rightMouseUp, otherMouseDown, otherMouseUp, mouseMoved, leftMouseDragged, scrollWheel, warp }
    let intent: InputIntent
    private static let modifiers: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
    init(_ intent: InputIntent) { self.intent = intent }

    var type: Kind {
        switch intent {
        // A Mac says of a modifier's own key that the flags changed, whoever asked for it.
        case .key(let key, let down, _, let report): return report == .modifierChange || Self.modifiers.contains(key.code) ? .flagsChanged : down ? .keyDown : .keyUp
        case .text(_, let down): return down ? .keyDown : .keyUp
        case .button(.left, let down, _, _): return down ? .leftMouseDown : .leftMouseUp
        case .button(.right, let down, _, _): return down ? .rightMouseDown : .rightMouseUp
        case .button(.middle, let down, _, _): return down ? .otherMouseDown : .otherMouseUp
        case .pointerMove(_, _, let held): return held.contains(.left) ? .leftMouseDragged : .mouseMoved
        case .scroll: return .scrollWheel
        case .warp: return .warp
        }
    }
    /// The key's macOS number; 0 for what is not a key, and for a run of characters.
    var code: Int64 { if case .key(let key, _, _, _) = intent { return Int64(key.code) }; return 0 }
    var flags: InputModifiers { if case .key(_, _, let held, _) = intent { return held }; return [] }
    /// The characters a press of text carries.
    var text: String { if case .text(let text, true) = intent { return text }; return "" }
    var clicks: Int { if case .button(_, _, let clicks, _) = intent { return clicks }; return 0 }
    /// Whole points of a move or a scroll.
    var dx: Int64 { Int64(amount.dx.rounded()) }
    var dy: Int64 { Int64(amount.dy.rounded()) }
    private var amount: Vector {
        switch intent {
        case .pointerMove(_, let delta, _): return delta
        case .scroll(let pixels, _, _, _, _): return pixels
        default: return Vector(dx: 0, dy: 0)
        }
    }
}

enum KeyboardEventObservation {
    static func code(_ event: SentEvent) -> Int64 { event.code }
    static func isRelease(_ event: SentEvent) -> Bool {
        event.code == 55 ? event.type == .flagsChanged && event.flags == [] : event.type == .keyUp
    }
    static func isDown(_ event: SentEvent) -> Bool {
        event.type == .keyDown || (event.type == .flagsChanged && event.code == 55 && event.flags.contains(.primary))
    }
    static func commandHeld(_ events: [SentEvent]) -> Bool {
        events.reduce(false) { held, event in event.type == .flagsChanged && event.code == 55 ? event.flags.contains(.primary) : held }
    }
}

/// Hands every intent to `post`, which may refuse it, as a system may.
final class SentInjector: InputInjector {
    private let post: (SentEvent) throws -> Void
    var pointerLocation = CGPoint(x: 5, y: 5)
    init(post: @escaping (SentEvent) throws -> Void) { self.post = post }
    func submit(_ intents: [InputIntent]) throws { for intent in intents { try post(SentEvent(intent)) } }
    func releaseAll() {}
}

extension HIDCode {
    /// `kIOReturnError`: a write that failed.
    static let error = HIDResult(bitPattern: 0xE00002BC)
    /// `kIOReturnNotPermitted`: the system keeps the controller.
    static let notPermitted = HIDResult(bitPattern: 0xE00002E2)
    /// `kIOReturnExclusiveAccess`: another program has the controller to itself.
    static let exclusive = HIDResult(bitPattern: 0xE00002C5)
}
