// GO-6: the pointer and the key a drag uses (state/PickDrag.swift). `live` (ds-pad, Desktop+Sender.swift) is the one input
// layer (GO-1): `Desktop` and the Agent's keyboard, signed `.agent`; wiring/ injects it, tests swap it.
import Foundation

/// The pointer and the key a drag uses. `live` is the one input layer (GO-1), signed `.agent`; tests swap it.
package struct PickDragPointer {
    package var cursor: () -> CGPoint
    package var move: (CGPoint) -> Void
    package var button: (_ down: Bool, _ at: CGPoint) -> Void
    package var escape: () -> Void
    /// Puts the pointer back without a move event (nothing on the way is hovered).
    package var warp: (CGPoint) -> Void

    package init(cursor: @escaping () -> CGPoint, move: @escaping (CGPoint) -> Void, button: @escaping (_ down: Bool, _ at: CGPoint) -> Void,
                 escape: @escaping () -> Void, warp: @escaping (CGPoint) -> Void) {
        self.cursor = cursor; self.move = move; self.button = button; self.escape = escape; self.warp = warp
    }
    package static let none = PickDragPointer(cursor: { .zero }, move: { _ in }, button: { _, _ in }, escape: {}, warp: { _ in })

}
