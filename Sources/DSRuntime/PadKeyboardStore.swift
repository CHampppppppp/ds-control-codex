import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL

/// KBD-SHIFT (B1): the emoji the floating keyboard's emoji page shows first — the ones typed most, kept on this Mac (the
/// app's own defaults), not in config.json: a habit, not a setting, so nothing to export, sync or edit by hand.
package struct PadEmojiRecents {
    package struct Entry: Codable, Equatable { var emoji: String; var count: Int; var last: Double }
    package static let key = "PadKeyboard.emojiRecent"
    /// The page's recent row holds 13; the 40 used last are kept (with their counts), so a newcomer can climb past
    /// one used often long ago.
    package static let kept = 40

    package let defaults: UserDefaults
    package init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    package var entries: [Entry] {
        guard let data = defaults.data(forKey: Self.key), let list = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return list
    }
    /// Most used first; of two used as often, the later one.
    package func top(_ count: Int = 13) -> [String] { Array(Self.ranked(entries).prefix(count).map(\.emoji)) }

    package func record(_ emoji: String, at now: Double = AppEngine.clock.wallNow.timeIntervalSince1970) {
        var list = entries
        if let index = list.firstIndex(where: { $0.emoji == emoji }) { list[index].count += 1; list[index].last = now }
        else { list.append(Entry(emoji: emoji, count: 1, last: now)) }
        list = Array(list.sorted { $0.last > $1.last }.prefix(Self.kept))
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Self.key) }
    }

    package static func ranked(_ list: [Entry]) -> [Entry] {
        list.sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
    }
}

/// KBD-SHIFT 补: where the person put the floating keyboard with the right stick (or the Agent with `dsctl keyboard
/// move`), one place a screen (`PadKeyboardFrame.screen(of:)`'s key: the display and its size). Kept on this Mac, not in
/// config.json. A place that no longer fits its screen is not used; the keyboard opens where it would by default.
package struct PadKeyboardPlaces {
    package static let key = "PadKeyboard.panelPlaces"
    package let defaults: UserDefaults
    package init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var all: [String: [Double]] { defaults.dictionary(forKey: Self.key) as? [String: [Double]] ?? [:] }
    package func origin(for screen: String) -> CGPoint? {
        guard let xy = all[screen], xy.count == 2 else { return nil }
        return CGPoint(x: xy[0], y: xy[1])
    }
    package func set(_ origin: CGPoint, for screen: String) {
        var places = all; places[screen] = [Double(origin.x), Double(origin.y)]; defaults.set(places, forKey: Self.key)
    }
    package func forget(_ screen: String) {
        var places = all; places[screen] = nil; defaults.set(places, forKey: Self.key)
    }

    /// KBD-MORE: the size the person made it on a screen (L2 + the right stick, `dsctl keyboard size`); nil: the screen's
    /// default (`PadKeyboardFrame.defaultScale`).
    package static let scaleKey = "PadKeyboard.panelScales"
    package func scale(for screen: String) -> Double? { (defaults.dictionary(forKey: Self.scaleKey) as? [String: Double])?[screen] }
    package func set(scale: Double?, for screen: String) {
        var scales = defaults.dictionary(forKey: Self.scaleKey) as? [String: Double] ?? [:]
        scales[screen] = scale; defaults.set(scales, forKey: Self.scaleKey)
    }
}
