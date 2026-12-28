import DSBase
import Foundation

/// XP-104 (design.md §4.1): the neutral key model. A key is named by its W3C `KeyboardEvent.code` (`KeyC`, `Digit1`,
/// `ArrowLeft`) or by a neutral modifier (`PrimaryLeft`: ⌘ on macOS, Ctrl on Windows; `SystemLeft`: the Windows key).
/// The table (`KeyCatalog.rows`) is generated from `config/keys.json`; each system turns a key into its own code
/// where it posts the event (macOS: `mac`, Windows: `win`). A schema-1 configuration stores `mac`, so those numbers are
/// also how an old file is read and written.
package enum KeyCatalog {
    /// What a modifier key is for; the same role on every system even where the key differs (Primary).
    package enum Role: String, CaseIterable, Sendable { case primary, control, alt, shift, system, fn, capsLock }
    package struct Row: Sendable, Equatable {
        package let name: String
        /// USB HID keyboard-page usage; nil for a role that is not one HID key (Primary, Fn).
        package let hid: Int?
        /// macOS virtual key code (ANSI positions); nil when a Mac keyboard has no such key.
        package let mac: Int?
        /// Windows set-1 scan code, 0xE0xx for an extended key; nil when Windows has no such key (Fn).
        package let win: Int?
        package let modifier: Role?
        package init(name: String, hid: Int?, mac: Int?, win: Int?, modifier: Role?) {
            self.name = name; self.hid = hid; self.mac = mac; self.win = win; self.modifier = modifier
        }
    }
    static let byName: [String: Row] = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
    static let byMac: [Int: Row] = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.mac.map { ($0, row) } })

    /// The systems a configuration names keys for (v2's `{"mac": […], "win": […]}`).
    package enum System: String, CaseIterable, Sendable {
        case mac, win
        /// The system this build runs on.
        package static var current: System { Runtime.windows ? .win : .mac }
        /// Whether this system has the key at all (`keys.system`, `keys.fn` in the handshake).
        package func has(_ key: Key) -> Bool { self == .mac ? key.row.mac != nil : key.row.win != nil }
    }
}

/// One physical key (or neutral modifier), by name.
package struct Key: Hashable, Sendable, CustomStringConvertible {
    package let name: String
    /// Only names in the table make a key.
    package init?(name: String) {
        guard KeyCatalog.byName[name] != nil else { return nil }
        self.name = name
    }
    /// A schema-1 key code (the macOS virtual key code).
    package init?(macCode: Int) {
        guard let row = KeyCatalog.byMac[macCode] else { return nil }
        name = row.name
    }
    var row: KeyCatalog.Row { KeyCatalog.byName[name]! }
    package var macCode: Int? { row.mac }
    package var windowsScanCode: Int? { row.win }
    package var hidUsage: Int? { row.hid }
    package var role: KeyCatalog.Role? { row.modifier }
    package var description: String { name }
}

/// XP-104: the held modifiers of a key plan, by role (replaces `CGEventFlags` in the configuration).
package struct KeyModifiers: OptionSet, Hashable, Sendable {
    package let rawValue: UInt8
    package init(rawValue: UInt8) { self.rawValue = rawValue }
    package static let primary = KeyModifiers(rawValue: 1 << 0)
    package static let control = KeyModifiers(rawValue: 1 << 1)
    package static let alt = KeyModifiers(rawValue: 1 << 2)
    package static let shift = KeyModifiers(rawValue: 1 << 3)
    package static let system = KeyModifiers(rawValue: 1 << 4)
    package static let fn = KeyModifiers(rawValue: 1 << 5)
    package static let capsLock = KeyModifiers(rawValue: 1 << 6)
    package init(_ role: KeyCatalog.Role) {
        switch role {
        case .primary: self = .primary
        case .control: self = .control
        case .alt: self = .alt
        case .shift: self = .shift
        case .system: self = .system
        case .fn: self = .fn
        case .capsLock: self = .capsLock
        }
    }
}

extension Key {
    // The keys the configuration itself names (desktop keys, the shipped shortcuts).
    package static let primaryLeft = Key(name: "PrimaryLeft")!, controlLeft = Key(name: "ControlLeft")!
    package static let altLeft = Key(name: "AltLeft")!, shiftLeft = Key(name: "ShiftLeft")!, systemLeft = Key(name: "SystemLeft")!
    package static let fn = Key(name: "Fn")!, enter = Key(name: "Enter")!, backspace = Key(name: "Backspace")!
    package static let tab = Key(name: "Tab")!, escape = Key(name: "Escape")!, space = Key(name: "Space")!
    package static let arrowLeft = Key(name: "ArrowLeft")!, arrowRight = Key(name: "ArrowRight")!
    package static let arrowDown = Key(name: "ArrowDown")!, arrowUp = Key(name: "ArrowUp")!
    package static let backquote = Key(name: "Backquote")!
    /// The left key of a role, which `KeyPlan(key:modifiers:)` presses for it.
    package static func left(_ role: KeyCatalog.Role) -> Key {
        switch role {
        case .primary: .primaryLeft
        case .control: .controlLeft
        case .alt: .altLeft
        case .shift: .shiftLeft
        case .system: .systemLeft
        case .fn: .fn
        case .capsLock: Key(name: "CapsLock")!
        }
    }
    /// `KeyC` → the key with that name; a letter or digit alone is accepted too (`c`, `1`).
    package static func letter(_ text: String) -> Key? { Key(name: "Key" + text.uppercased()) ?? Key(name: "Digit" + text) }
}
