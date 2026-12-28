import Foundation

/// Where something sits in a window, as one of the registry's nine position words.
package enum PickPosition {
    /// The 9-grid word (`top-left` … `bottom-right`) for a point inside a window; `center` for an empty window.
    package static func of(midX: Double, midY: Double, windowX: Double, windowY: Double, windowWidth: Double, windowHeight: Double) -> String {
        guard windowWidth > 0, windowHeight > 0 else { return "center" }
        func third(_ fraction: Double, _ low: String, _ high: String) -> String {
            fraction < 1.0 / 3.0 ? low : (fraction > 2.0 / 3.0 ? high : "")
        }
        let col = third((midX - windowX) / windowWidth, "left", "right")
        let row = third((midY - windowY) / windowHeight, "top", "bottom")
        switch (row.isEmpty, col.isEmpty) {
        case (true, true): return "center"
        case (true, false): return col
        case (false, true): return row
        case (false, false): return row + "-" + col
        }
    }
}
