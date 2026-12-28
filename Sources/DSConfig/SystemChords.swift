import Foundation

/// XP-104, after the maintainer's decision of 2026-12-22: a chord written on one system, pressed on the other.
///
/// Keys are stored by role (⌘ is Primary, which is Ctrl on Windows), so most chords mean the same on both systems
/// as they stand. The system's own shortcuts do not: ⌘Tab on a Mac is Alt+Tab on Windows, not Ctrl+Tab. Those are
/// in this table, both ways. A system shortcut the other system has nothing for, and a key it does not have (the
/// Windows key on a Mac, Fn on Windows), is not guessed: the chord has no counterpart there, nothing is pressed, and
/// the page asks for one to be chosen on that system, which is then kept beside the original (`keys` per system).
package enum SystemChords {
    /// The modifiers held (by role, left and right alike) and the last key, pressed under them.
    package struct Shape: Hashable, Sendable {
        package let held: KeyModifiers, key: Key
        package init(_ held: KeyModifiers, _ key: Key) { self.held = held; self.key = key }
        package init(_ chord: [Key]) {
            self.init(chord.dropLast().reduce(into: KeyModifiers()) { held, item in
                if let role = item.role { held.insert(KeyModifiers(role)) }
            }, chord.last!)
        }
        /// The left key of each role, as `KeyPlan(key:modifiers:)` orders them, then the key.
        package var chord: [Key] {
            let order: [(KeyModifiers, KeyCatalog.Role)] = [(.primary, .primary), (.shift, .shift), (.alt, .alt), (.control, .control),
                                                            (.system, .system), (.fn, .fn)]
            return order.compactMap { held.contains($0.0) ? Key.left($0.1) : nil } + [key]
        }
    }

    private static func k(_ name: String) -> Key { Key(name: name)! }
    private static func s(_ held: KeyModifiers, _ name: String) -> Shape { Shape(held, k(name)) }

    /// A Mac shortcut and what does the same on Windows; nil where Windows has nothing for it.
    package static let pairs: [(mac: Shape, win: Shape?)] = {
        var pairs: [(mac: Shape, win: Shape?)] = []
        for row in SemanticActions.rows {
            func shape(_ cell: SemanticActions.Cell) -> Shape? {
                switch cell {
                case .chord(let key, let held): Shape(held, key)
                case .hold(let held, let step): Shape(held, step)
                case .system: nil
                }
            }
            guard let mac = shape(row.mac) else { continue }
            let win = shape(row.win)
            if win != mac { pairs.append((mac, win)) }
        }
        pairs += [
            (s([.control, .primary], "KeyQ"), s(.system, "KeyL")),          // lock the screen
            (s(.primary, "Space"), s([], "SystemLeft")),                     // search
            (s([.primary, .shift], "Digit5"), s([.system, .shift], "KeyS")), // screenshot tools
            (s([.primary, .alt], "Escape"), s([.primary, .shift], "Escape")), // force quit / Task Manager
            (s(.control, "ArrowLeft"), s([.system, .primary], "ArrowLeft")),  // the desktop to the left
            (s(.control, "ArrowRight"), s([.system, .primary], "ArrowRight")),
            (s(.control, "ArrowUp"), s(.system, "Tab")),                     // Mission Control / Task View
            (s(.primary, "KeyM"), s(.system, "ArrowDown")),                  // minimize
            (s(.primary, "KeyH"), nil),                                      // hide the app
            (s(.control, "ArrowDown"), nil),                                 // the app's windows
            (s([.primary, .shift], "KeyQ"), nil),                            // log out
            (s([.control, .primary], "KeyF"), nil),                          // full screen
            (s([.primary, .alt], "KeyD"), nil),                              // the Dock
        ]
        return pairs
    }()
    private static let toWin: [Shape: Shape?] = Dictionary(pairs.map { ($0.mac, $0.win) }, uniquingKeysWith: { a, _ in a })
    private static let toMac: [Shape: Shape] = Dictionary(pairs.compactMap { pair in pair.win.map { ($0, pair.mac) } }, uniquingKeysWith: { a, _ in a })

    /// What `chord`, written on `source`, presses on `target`; nil when nothing there does the same.
    package static func translate(_ chord: [Key], from source: KeyCatalog.System, to target: KeyCatalog.System) -> [Key]? {
        guard source != target else { return chord }
        let shape = Shape(chord)
        switch source {
        case .mac:
            if let found = toWin[shape] { return found?.chord }
        case .win:
            if let found = toMac[shape] { return found.chord }
            // The Windows key is the system's own: anything held with it is Windows' shortcut.
            if shape.held.contains(.system) { return nil }
        }
        return chord.allSatisfy(target.has) ? chord : nil
    }
}

extension Configuration.KeyPlan {
    /// The keys this plan presses on `system`: its own list there, or the one it was written with, as that system has
    /// it (`SystemChords`); nil when that system has nothing for it.
    package func keys(on system: KeyCatalog.System = .current) -> [Key]? {
        if source == system { return chord }
        if let own = otherSystems[system] { return own }
        return SystemChords.translate(chord, from: source, to: system)
    }
}
