// PICK-EGO state (device report 2026-12-03): ids that do not move when a panel opens or closes. An app element keeps
// its id for as long as the AX session knows its identity, even across reads it was left out of (a sheet or popover
// covered it). An element the app re-created (new identity) inherits the id of one that is gone only when both have
// the same fingerprint — kind, name and the ordinal among equal ones — and exactly one gone and one new element share
// that kind and name. Anything less certain gets a new id: an id never moves to another control.
import Foundation
import DSConfig

package enum PickIdCarry {
    package struct Item {
        package var id: String?
        package var identity: Int?
        package var kind: String
        package var label: String
        package init(id: String? = nil, identity: Int? = nil, kind: String, label: String) {
            self.id = id; self.identity = identity; self.kind = kind; self.label = label
        }
        package var base: String { "\(kind)\u{1F}\(label)" }
    }

    /// The id of each fresh item, in order. `known` (identity → id) is updated with what was handed out; `mint`
    /// makes a new id.
    package static func assign(fresh: [Item], base: [Item], known: inout [Int: String], mint: () -> String) -> [String] {
        var ids: [String?] = fresh.map { item in item.identity.flatMap { known[$0] } }
        let present = Set(fresh.compactMap(\.identity))
        let gone = base.filter { item in item.id != nil && item.identity.map { !present.contains($0) } ?? true && !ids.contains(item.id) }
        let newcomers = fresh.indices.filter { ids[$0] == nil }
        for (index, inherited) in matches(gone: gone, base: base, newcomers: newcomers, fresh: fresh) {
            ids[index] = inherited.id
            if let old = inherited.identity { known[old] = nil }
        }
        return fresh.indices.map { index in
            if let id = ids[index] { if let identity = fresh[index].identity { known[identity] = id }; return id }
            let id = mint()
            if let identity = fresh[index].identity { known[identity] = id }
            return id
        }
    }

    /// Pairs of (fresh index, gone item) whose kind and name are unique on both sides and whose ordinals match.
    private static func matches(gone: [Item], base: [Item], newcomers: [Int], fresh: [Item]) -> [(Int, Item)] {
        let goneByBase = Dictionary(grouping: gone, by: \.base)
        let newByBase = Dictionary(grouping: newcomers, by: { fresh[$0].base })
        return goneByBase.compactMap { key, lost in
            guard lost.count == 1, let arrived = newByBase[key], arrived.count == 1 else { return nil }
            let before = ordinal(of: lost[0], in: base), after = ordinal(at: arrived[0], in: fresh)
            return before == after ? (arrived[0], lost[0]) : nil
        }
    }

    private static func ordinal(of item: Item, in list: [Item]) -> Int? {
        guard let at = list.firstIndex(where: { $0.id == item.id }) else { return nil }
        return ordinal(at: at, in: list)
    }

    private static func ordinal(at index: Int, in list: [Item]) -> Int {
        list[..<index].filter { $0.base == list[index].base }.count
    }
}
