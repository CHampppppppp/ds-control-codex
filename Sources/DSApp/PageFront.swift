// PageFront.swift — keeps DS Control's floating windows in front (Luna, 2026-12-27): the loadout, the floating keyboard, the
// Agent's marks, Snap Memo, AIDA and the first-run guide. When a window comes to the front, what makes it come there again and
// which lies over which is decided here, once, for every one of them and for both systems. A system only knows how
// (`PageSpot.appear`, `rise`, `vanish`) and when something else came in front (`PageWindows.onFront`).
import DSRuntime
import Foundation
import PAL

/// On the engine.
package final class PageFront {
    package static let shared = PageFront()
    /// A program that has just come in front fills the screen a moment later.
    package static let later = 1.0
    /// A window that takes the keyboard may be put in front by the system a moment after it was asked (a Mac does, over an overlay
    /// on its level): all of them come again after each of these. By the last one it stands.
    package static let settling = [0.05, 0.2]
    private struct Seen { weak var spot: (any PageSpot)? }
    /// What is shown, in the order it came.
    private var seen: [Seen] = [], following: Any?, second: Cancellation?, again: [Cancellation] = []
    package init() {}

    package func follow(_ windows: any PageWindows) { following = windows.onFront { [weak self] in self?.changed() } }

    package func show(_ spot: any PageSpot) {
        drop(spot)
        seen.append(Seen(spot: spot))
        spot.appear()
        // What is only looked at lies over what the user works in: the keyboard types into AIDA.
        guard spot is any PagePanel else { return }
        overlays.forEach { $0.rise() }
        again.forEach { $0.cancel() }
        again = Self.settling.map { AppEngine.loop.schedule(after: $0) { [weak self] in self?.rise() } }
    }
    package func hide(_ spot: any PageSpot) { drop(spot); spot.vanish() }

    private func changed() {
        second?.cancel(); second = nil
        guard !seen.isEmpty else { return }
        rise()
        second = AppEngine.loop.schedule(after: Self.later) { [weak self] in self?.rise() }
    }
    private func rise() { (shown.filter { $0 is any PagePanel } + overlays).forEach { $0.rise() } }
    private var shown: [any PageSpot] { seen.compactMap(\.spot) }
    private var overlays: [any PageSpot] { shown.filter { !($0 is any PagePanel) } }
    private func drop(_ spot: any PageSpot) { seen.removeAll { $0.spot == nil || $0.spot === spot } }
}

/// Not asked of a system: no window has a way of its own to the front.
extension PageSpot {
    package func show() { PageFront.shared.show(self) }
    package func hide() { PageFront.shared.hide(self) }
}
