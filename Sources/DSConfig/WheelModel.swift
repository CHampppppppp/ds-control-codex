import Foundation

// AC-CORE: moved from SkillWheel.swift (`wheel` / `wheels` in the configuration hold these); `SkillWheel.Slot` and
// `SkillWheel.Cell` are aliases of them in the App.
/// Places around the centre. 6 (as shipped) is a honeycomb: one straight up, one straight down, four on the
/// diagonals; 4 is a cross; 8 is every 45°.
package enum WheelSlot: String, CaseIterable, Hashable {
    case up, upRight, right, downRight, down, downLeft, left, upLeft
    package static let counts = [4, 6, 8]
    package static func layout(_ count: Int) -> [WheelSlot] {
        switch count {
        case 4: [.up, .right, .down, .left]
        case 8: allCases
        default: [.up, .upRight, .downRight, .down, .downLeft, .upLeft]
        }
    }
    /// Degrees, counterclockwise from the right, up positive (as the stick reports it), in a wheel of `count`.
    package func angle(in count: Int) -> Double {
        let honeycomb = count == 6
        switch self {
        case .up: return 90
        case .down: return -90
        case .right: return 0
        case .left: return 180
        case .upRight: return honeycomb ? 30 : 45
        case .downRight: return honeycomb ? -30 : -45
        case .downLeft: return honeycomb ? -150 : -135
        case .upLeft: return honeycomb ? 150 : 135
        }
    }
    package var angle: Double { angle(in: 6) }
    /// Left (-1) to right (+1) on the voice coils: the slot's horizontal place (R8).
    package func pan(in count: Int) -> Double { (cos(angle(in: count) * .pi / 180) * 100).rounded() / 100 }
    package var pan: Double { pan(in: 6) }
}
package struct WheelCell: Equatable {
    package enum Content: Equatable { case action(Configuration.Action), folder([WheelSlot: WheelCell]) }
    /// TB-04: the droplet's icon is a Lucide symbol (`WheelSymbols.names`) or, instead, a picture; never both.
    package var symbol: String?, name: String, content: Content
    /// CFG-WHEEL: an image asset (`assets/…png|svg`: an app's own icon or an imported picture) shown instead of a symbol (then nil).
    package var image: String? = nil
    package init(symbol: String? = nil, name: String, content: Content, image: String? = nil) {
        self.symbol = image == nil ? symbol ?? WheelSymbols.fallback : nil; self.name = name; self.content = content; self.image = image
    }
}
