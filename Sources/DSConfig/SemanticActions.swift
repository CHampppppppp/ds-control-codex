import Foundation

/// XP-104 (design.md §4.2): what each built-in system action does on each system. A cell is a chord of neutral keys,
/// a held modifier with a key stepped under it (the app switcher), or a system call the platform makes
/// (`SystemCommands`, design.md §3.3). The macOS column is exactly what the configuration ships today (a test holds
/// it to `Configuration.defaultMacros`); the Windows column is what the Windows platform layer will send.
///
/// The configuration still stores the macOS chords of the shortcut actions in `macros` (a user may change them). On
/// Windows the platform takes the Windows cell of an action whose macro is unchanged; a changed macro is the user's
/// keys and is sent as written.
package enum SemanticActions {
    package enum Cell: Equatable, Sendable {
        case chord(Key, KeyModifiers)
        /// Hold `modifier`, tap `key` to step (Tab; the arrows move too), release to choose.
        case hold(KeyModifiers, step: Key)
        /// Done by a system call, named for `SystemCommands`.
        case system(String)
    }
    package struct Row: Sendable {
        /// The action's schema-2 name (`SchemaV2.renamedActions` maps the two renamed ones back).
        package let action: String
        package let mac: Cell
        package let win: Cell
        package func cell(on system: KeyCatalog.System) -> Cell { system == .mac ? mac : win }
    }

    private static func k(_ name: String) -> Key { Key(name: name)! }

    package static let rows: [Row] = {
        var rows = KeyTable.Shortcut.allCases.map { shortcut -> Row in
            let (key, held) = shortcut.chord
            let mac = Cell.chord(key, held)
            let win: Cell
            switch shortcut {
            // Windows' own keys for these; the rest are the same letter under Ctrl (Primary).
            case .redo: win = .chord(k("KeyY"), .primary)
            case .screenshot_full: win = .chord(k("PrintScreen"), .system)
            case .screenshot_area: win = .chord(k("KeyS"), [.system, .shift])
            default: win = mac
            }
            return Row(action: shortcut.rawValue, mac: mac, win: win)
        }
        rows += [
            Row(action: "app_switch", mac: .hold(.primary, step: .tab), win: .hold(.alt, step: .tab)),
            Row(action: "window_cycle", mac: .chord(.backquote, .primary), win: .system("window_cycle")),
            Row(action: "lock_screen", mac: .system("lock_screen"), win: .system("lock_screen")),
            Row(action: "close_window", mac: .chord(k("KeyW"), .primary), win: .chord(k("KeyW"), .primary)),
            Row(action: "quit_app", mac: .chord(k("KeyQ"), .primary), win: .chord(k("F4"), .alt)),
        ]
        return rows
    }()
    static let byAction: [String: Row] = Dictionary(uniqueKeysWithValues: rows.map { ($0.action, $0) })
    package static func row(_ action: String) -> Row? { byAction[SchemaV2.renamedActions[action] ?? action] }

    /// Actions whose cells are the same keys on one system (the known one: `copy` and `interrupt` are both Ctrl+C on
    /// Windows; in a terminal that copies with a selection and interrupts without one). Design.md §4.2 leaves whether
    /// Windows' `copy` should be Ctrl+Insert to a measurement in XP-104 that needs a person at the machine: not made.
    package static func collisions(on system: KeyCatalog.System) -> [[String]] {
        var byCell: [String: [String]] = [:]
        for row in rows {
            guard case .chord(let key, var held) = row.cell(on: system) else { continue }
            // On Windows Primary is Ctrl: the two roles are one key there.
            if system == .win, held.contains(.primary) { held.remove(.primary); held.insert(.control) }
            byCell["\(key.name)|\(held.rawValue)", default: []].append(row.action)
        }
        return byCell.values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }
}
