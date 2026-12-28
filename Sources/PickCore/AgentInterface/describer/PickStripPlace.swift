// PICK-EGO describer: where the Agent's step strip stands (GO-8). Bottom left of each screen's usable area, or bottom
// right while that corner is where the announced step's target is. Pure; the page on Windows does the same
// (ui/src/pick/place.ts `corner`).
import Foundation

/// What the strip keeps clear of, as decided at one announcement. The strip chooses its corner when `serial` changes
/// and keeps it until the next announcement: a reply that makes it taller never moves it.
package struct PickStripClear: Equatable {
    package var serial = 0
    /// Global points from the top left: the target, a drag's other end. Empty: nothing, or not known.
    package var boxes: [CGRect] = []

    package init(serial: Int = 0, boxes: [CGRect] = []) { self.serial = serial; self.boxes = boxes }
}

package enum PickStripPlace {
    /// The strip's fixed width and its distance from the usable area's edges, in points.
    package static let width = 340.0
    package static let margin = 24.0

    package enum Corner: Equatable { case left, right }

    /// The strip's frame in `usable` (y grows downward): its bottom stays where it is, whatever its height.
    package static func frame(height: Double, in usable: CGRect, corner: Corner) -> CGRect {
        let x = corner == .left ? Double(usable.minX) + margin : Double(usable.maxX) - margin - width
        return CGRect(x: x, y: Double(usable.maxY) - margin - height, width: width, height: height)
    }

    /// Left, unless a box is under it there and none is on the right.
    package static func corner(height: Double, in usable: CGRect, clearOf boxes: [CGRect]) -> Corner {
        func covers(_ corner: Corner) -> Bool {
            let strip = frame(height: height, in: usable, corner: corner)
            return boxes.contains { $0.intersects(strip) }
        }
        return covers(.left) && !covers(.right) ? .right : .left
    }
}
