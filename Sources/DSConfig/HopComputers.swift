import Foundation

/// HOP-WHEEL: a computer of this one's round, as `local.json` keeps it (`handoff.computers`, by `key`): what the person
/// calls it, its symbol, and its place on the wheel of computers (设置 › 多机切换, and the 「多机切换」 entry of a loadout).
package struct HopComputer: Equatable {
    /// Its address as it was typed; `""` is this computer; `=` and its name is one only found on the network (the id it
    /// says is new at every launch).
    package var key: String
    /// The person's own name for it; nil: the one it says.
    package var name: String?
    package var symbol: String?
    package var slot: WheelSlot?
    /// The name it said last, for while it is off.
    package var seen: String?
    package init(key: String, name: String? = nil, symbol: String? = nil, slot: WheelSlot? = nil, seen: String? = nil) {
        self.key = key; self.name = name; self.symbol = symbol; self.slot = slot; self.seen = seen
    }
    package static let own = "", longestName = 20
    package var isOwn: Bool { key == Self.own }
    /// Only found on the network: there is no address to dial.
    package var isFound: Bool { key.hasPrefix("=") }
    /// An IPv4 address or a name that can be dialled. The hop uses IPv4 only, and nothing else has a colon.
    package static func validAddress(_ text: String) -> Bool { text.utf8.allSatisfy { $0 > 32 && $0 < 127 && $0 != 47 && $0 != 58 } }
    package var icon: String { symbol ?? (isOwn ? "house" : "laptop") }
    /// What to call it: the person's name for it, the one it says or said, its address.
    package func called(_ says: String? = nil) -> String { name ?? says ?? seen ?? (isFound ? String(key.dropFirst()) : key) }

    /// This computer included: the wheel's eight places.
    package static let most = 8
    /// The places of a wheel of so many computers. The six are all in the eight, so growing moves nobody.
    package static func places(_ count: Int) -> Int { count > 6 ? 8 : 6 }

    /// Everyone on a place of their own, clockwise from this computer: the order the action goes round, and the order the
    /// addresses are stored in. A computer without a place (or on a taken one) gets the next free one after the computer
    /// listed before it.
    package static func arrange(_ computers: [HopComputer]) -> [HopComputer] {
        var all = Array(computers.prefix(most))
        let layout = WheelSlot.layout(places(all.count))
        var taken = Set<WheelSlot>()
        for i in all.indices {
            if let slot = all[i].slot, layout.contains(slot), taken.insert(slot).inserted { continue }
            all[i].slot = nil
        }
        for i in all.indices where all[i].slot == nil {
            let before = i > 0 ? layout.firstIndex(of: all[i - 1].slot!)! + 1 : 0
            let slot = (0..<layout.count).map { layout[(before + $0) % layout.count] }.first { !taken.contains($0) }!
            all[i].slot = slot; taken.insert(slot)
        }
        let from = all.first { $0.isOwn }.flatMap { layout.firstIndex(of: $0.slot!) } ?? 0
        func turn(_ c: HopComputer) -> Int { (layout.firstIndex(of: c.slot!)! - from + layout.count) % layout.count }
        return all.sorted { turn($0) < turn($1) }
    }
    /// In this order, whatever places they had: they are kept when they already go round this way.
    package static func seat(_ computers: [HopComputer]) -> [HopComputer] {
        let kept = arrange(computers)
        guard kept.map(\.key) != computers.map(\.key) else { return kept }
        return arrange(computers.map { var c = $0; if !c.isOwn { c.slot = nil }; return c })
    }

    package static func validName(_ text: String) -> Bool {
        (1...longestName).contains(text.count) && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
            && !text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
    /// As `local.json` holds it; nil when there is nothing to remember.
    package var stored: [String: Any]? {
        var out: [String: Any] = [:]
        if let name { out["name"] = name }
        if let symbol { out["symbol"] = symbol }
        if let slot { out["slot"] = slot.rawValue }
        if let seen { out["seen"] = seen }
        return out.isEmpty ? nil : out
    }
    package init(key: String, stored: [String: Any]) {
        self.init(key: key, name: (stored["name"] as? String).flatMap { Self.validName($0) ? $0 : nil },
                  symbol: (stored["symbol"] as? String).flatMap { WheelSymbols.names.contains($0) ? $0 : nil },
                  slot: (stored["slot"] as? String).flatMap(WheelSlot.init(rawValue:)), seen: stored["seen"] as? String)
    }
}
