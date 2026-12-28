import DSConfig

/// HOP-WHEEL: the computers as the skill wheel shows them: what a droplet with the `computers` action opens. The hop
/// runtime makes it (`Handoff.Runtime.wheel`): here from this computer's own list, and while another computer's
/// controller drives this one, from that computer's.
package struct HopWheel: Equatable {
    package var slots = 6
    package var cells: [WheelSlot: WheelCell] = [:]
    /// What `Handoff.Runtime.go` takes; none for a computer that is not linked.
    package var ids: [WheelSlot: String] = [:]
    /// Not linked: drawn faint.
    package var off: Set<WheelSlot> = []
    /// Driven by another computer: the way to its computers, for a wheel here that has none of its own. Its place there,
    /// else the first free one.
    package var lent: (slot: WheelSlot, cell: WheelCell)?
    package init() {}

    package static func == (a: HopWheel, b: HopWheel) -> Bool {
        a.slots == b.slots && a.cells == b.cells && a.ids == b.ids && a.off == b.off && a.lent?.slot == b.lent?.slot && a.lent?.cell == b.lent?.cell
    }

    /// A wheel's first level with the lent way in it. A full wheel stays as it is.
    package func adding(to cells: [WheelSlot: WheelCell], places: [WheelSlot]) -> [WheelSlot: WheelCell] {
        guard let lent, !Self.leads(cells),
              let slot = ([lent.slot] + places).first(where: { places.contains($0) && cells[$0] == nil }) else { return cells }
        var cells = cells
        cells[slot] = lent.cell
        return cells
    }
    /// Some droplet of these opens the computers.
    package static func leads(_ cells: [WheelSlot: WheelCell]) -> Bool { Configuration.wheelActions(cells, "").contains { $0.1 == .computers } }
}
