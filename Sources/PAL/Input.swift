// What the runtime asks the system to do with the pointer and the keyboard.
// The runtime decides *what* is sent, in this neutral form; each system's injector turns it into its own
// events (macOS: CGEvent, exactly as the App posted them before; Windows: SendInput, P2).
//
// Points are in the global space of Desktop.swift (top-left origin, desktop units).

import Foundation
import DSBase

/// One key as an injector needs it: the neutral name the configuration uses, and this system's own code for it
/// (macOS: the virtual key code; Windows: the set-1 scan code, 0xE0xx for an extended key), which the runtime looked
/// up in the key table. PAL cannot see that table (it lives with the configuration), so the code travels with the name.
public struct InputKey: Hashable, Sendable, Codable {
    public var name: String
    public var code: UInt16
    public init(name: String, code: UInt16) { self.name = name; self.code = code }
}

/// The modifiers an event reports as held, by role. The bits are those of the configuration's `KeyModifiers`.
public struct InputModifiers: OptionSet, Hashable, Sendable, Codable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    /// ⌘ on macOS, Ctrl on Windows.
    public static let primary = InputModifiers(rawValue: 1 << 0)
    public static let control = InputModifiers(rawValue: 1 << 1)
    public static let alt = InputModifiers(rawValue: 1 << 2)
    public static let shift = InputModifiers(rawValue: 1 << 3)
    /// The Windows key.
    public static let system = InputModifiers(rawValue: 1 << 4)
    public static let fn = InputModifiers(rawValue: 1 << 5)
    public static let capsLock = InputModifiers(rawValue: 1 << 6)
}

public enum MouseButton: String, Sendable, CaseIterable, Codable { case left, right, middle }

public struct MouseButtons: OptionSet, Hashable, Sendable, Codable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let left = MouseButtons(rawValue: 1 << 0)
    public static let right = MouseButtons(rawValue: 1 << 1)
    public static let middle = MouseButtons(rawValue: 1 << 2)
    public init(_ button: MouseButton) {
        switch button {
        case .left: self = .left
        case .right: self = .right
        case .middle: self = .middle
        }
    }
}

/// Where a scroll gesture is: none for a plain wheel step, as the App sends today.
public enum ScrollPhase: String, Sendable, Codable { case none, began, changed, ended, cancelled }
public enum MomentumPhase: String, Sendable, Codable { case none, began, changed, ended }
public enum ScrollMode: String, Sendable, Codable {
    /// The amount is in desktop units.
    case pixel
    /// The amount is in lines (wheel notches).
    case line
}

/// How a key event presents itself. macOS tells a modifier's change apart from an ordinary key event, and the App has
/// always sent both kinds (a held modifier and a chord's modifiers as changes; the ⌘ of the app switcher as a key);
/// Windows has one kind and ignores this.
public enum KeyReport: String, Sendable, Codable { case key, modifierChange }

/// Codable so that what was sent can be kept in a file and compared (the golden answers of XP-108).
public enum InputIntent: Equatable, Sendable, Codable {
    /// The pointer goes to `to`; `delta` is the same move as a relative amount, for whoever listens for those.
    /// `held` are the buttons down during it (a drag).
    case pointerMove(to: CGPoint, delta: Vector, held: MouseButtons)
    /// `clicks`: 1 for a single click, 2 for the second of a double click, and so on (0 where it does not apply).
    case button(MouseButton, down: Bool, clicks: Int, at: CGPoint)
    case scroll(pixels: Vector, phase: ScrollPhase, momentum: MomentumPhase, at: CGPoint, mode: ScrollMode)
    /// `modifiers` is what the event says is held, which is the sender's to decide (a key's release in the app
    /// switcher still says ⌘).
    case key(InputKey, down: Bool, modifiers: InputModifiers, report: KeyReport)
    /// A run of characters that arrives as one key press, whatever the keyboard layout: the press carries the
    /// characters, the release none.
    case text(String, down: Bool)
    /// The pointer jumps to a point without a move being reported.
    case warp(to: CGPoint)

    /// A release: letting go of a key or a button. Always allowed, whatever else is refused.
    public var isRelease: Bool {
        switch self {
        case .button(_, let down, _, _), .text(_, let down): return !down
        case .key(_, let down, let modifiers, let report): return report == .modifierChange ? modifiers.isEmpty : !down
        case .pointerMove, .scroll, .warp: return false
        }
    }
}

/// Why the system did not take an intent.
public enum InjectionRefusal: Error, Equatable {
    /// The target cannot be reached from here (a secure desktop, a window of a higher privilege, a locked session);
    /// the text says which.
    case unreachable(String)
    /// The system refused or failed, with its own reason.
    case failed(String)
}

public protocol InputInjector: AnyObject {
    /// Sends the intents in order, with no other input of this process between them. Throws at the first one the
    /// system does not take; those before it were sent. A release is never refused for being unreachable.
    func submit(_ intents: [InputIntent]) throws
    /// Lets go of every key and button this injector still holds. Safe to call at any time, any number of times.
    func releaseAll()
    /// Where the pointer is now.
    var pointerLocation: CGPoint { get }
}
