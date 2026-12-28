// PICK-PAD (design §2.3): the direction rules of `browser-extension/lib/ds_gamepad_core.js`, ported word for word so a
// step feels the same in an app as on a web page. `Tests/Fixtures/pick-direction-cases.json` is read by the Swift and
// the JS tests both: change a rule on one side and the other side's tests fail.
import Foundation
import DSBase
import PAL

/// A rectangle as the web model writes it: left, top (y grows downwards), width, height. Screen points for AX.
package struct PickRect: Equatable, Hashable {
    package var left, top, width, height: Double
    package init(left: Double, top: Double, width: Double, height: Double) {
        self.left = left; self.top = top; self.width = width; self.height = height
    }
    package init(_ rect: CGRect) { self.init(left: rect.minX, top: rect.minY, width: rect.width, height: rect.height) }
    package var cgRect: CGRect { CGRect(x: left, y: top, width: width, height: height) }
    package var center: CGPoint { CGPoint(x: left + width / 2, y: top + height / 2) }
}

package enum PickRules {
    package enum Direction: String, CaseIterable { case up, down, left, right }

    /// The numbers inside `pickNext`, named. `DsGamepadCore.rules` holds the same four; the shared case file pins both.
    package struct Constants: Equatable {
        /// Half-angle of the cone ahead, in degrees.
        package var coneDegrees = 60.0
        /// Sideways offset costs this many times the distance along the direction.
        package var sideWeight = 3.0
        /// Taken off the score of an item in the same row (or column).
        package var bandBonus = 1e4
        /// How far (a fraction of its smaller side) an item's near edge may reach back past our centre.
        package var overlap = 0.25
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(coneDegrees: Double = 60.0, sideWeight: Double = 3.0, bandBonus: Double = 1e4, overlap: Double = 0.25) {
            self.coneDegrees = coneDegrees; self.sideWeight = sideWeight; self.bandBonus = bandBonus; self.overlap = overlap
        }
    }
    package static let standard = Constants()

    /// The JS `visible(rect, viewport)`, with the viewport a rectangle (the web one sits at 0, 0).
    package static func visible(_ rect: PickRect, in viewport: PickRect) -> Bool {
        rect.left + rect.width > viewport.left && rect.top + rect.height > viewport.top &&
            rect.left < viewport.left + viewport.width && rect.top < viewport.top + viewport.height
    }

    /// Where the selection starts: the focused item if visible, otherwise the visible item nearest the top-left third.
    package static func pickInitial(_ items: [PickRect], viewport: PickRect, focused: Int?) -> Int? {
        if items.isEmpty { return nil }
        if let focused, items.indices.contains(focused), visible(items[focused], in: viewport) { return focused }
        let anchor = CGPoint(x: viewport.left + viewport.width / 3, y: viewport.top + viewport.height / 3)
        return nearest(items, to: anchor) { visible($0, in: viewport) }
    }

    package static func nearest(_ items: [PickRect], to point: CGPoint, allowed: (PickRect) -> Bool = { _ in true }) -> Int? {
        var best: Int?, bestDistance = Double.infinity
        for (index, item) in items.enumerated() where allowed(item) {
            let c = item.center
            let d = hypot(c.x - point.x, c.y - point.y)
            if d < bestDistance { bestDistance = d; best = index }
        }
        return best
    }

    /// The next item in a direction, or nil for a wall. See `ds_gamepad_core.js` `pickNext` for the words.
    package static func pickNext(_ items: [PickRect], current: Int, direction: Direction, rules: Constants = standard) -> Int? {
        guard items.indices.contains(current) else { return nil }
        let from = items[current], c = from.center
        let axis: (Double, Double) = switch direction {
        case .up: (0, -1)
        case .down: (0, 1)
        case .left: (-1, 0)
        case .right: (1, 0)
        }
        let cone = tan(rules.coneDegrees * Double.pi / 180)
        var best: Int?, bestScore = Double.infinity
        for (index, r) in items.enumerated() where index != current {
            let p = r.center
            let dx = p.x - c.x, dy = p.y - c.y
            let along = dx * axis.0 + dy * axis.1
            let side = abs(dx * axis.1 - dy * axis.0)
            if along <= 0 { continue }
            let nearEdge = axis.0 > 0 ? r.left - c.x : axis.0 < 0 ? c.x - (r.left + r.width)
                : axis.1 > 0 ? r.top - c.y : c.y - (r.top + r.height)
            if nearEdge < -min(r.width, r.height) * rules.overlap { continue }
            if side > along * cone { continue }
            let band = axis.0 != 0
                ? r.top < from.top + from.height && r.top + r.height > from.top
                : r.left < from.left + from.width && r.left + r.width > from.left
            let score = along + rules.sideWeight * side - (band ? rules.bandBonus : 0)
            if score < bestScore { bestScore = score; best = index }
        }
        return best
    }

    /// After scrolling: keep the selection if visible, otherwise the visible item nearest where it was.
    package static func snap(_ items: [PickRect], current: Int?, viewport: PickRect, lastCenter: CGPoint?) -> (index: Int?, snapped: Bool) {
        if let current, items.indices.contains(current), visible(items[current], in: viewport) { return (current, false) }
        let point = lastCenter ?? CGPoint(x: viewport.left + viewport.width / 2, y: viewport.top + viewport.height / 2)
        let clamped = CGPoint(x: max(viewport.left, min(viewport.left + viewport.width, point.x)),
                              y: max(viewport.top, min(viewport.top + viewport.height, point.y)))
        let index = nearest(items, to: clamped) { visible($0, in: viewport) }
        return (index, index != nil && index != current)
    }
}
