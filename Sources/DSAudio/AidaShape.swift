// AIDA's window (DSApp's `AidaPage`): how large it is, where the page draws the shell in it,
// and the way out. The page (aida.css, moods.ts `leave`) goes by the same numbers.
import Foundation

package enum AidaShape {
    /// The page draws the shell this far inside the clear window (aida.css): room for its shadow and the controller.
    package static let size = (width: 408.0, height: 684.0), inset = (top: 116.0, left: 24.0, bottom: 28.0, right: 24.0)
    /// The controller over the shell: the handle the window is moved by. From the top left.
    package static let handle = CGRect(x: 16, y: 0, width: 176, height: 120)
}

/// The first-run guide's window (DSApp's `GuidePage`; guide.css): the card, and the controller over it.
package enum GuideShape {
    package static let size = (width: 456.0, height: 740.0)
    package static let card = CGRect(x: 24, y: 232, width: 408, height: 480), body = CGRect(x: 78, y: 20, width: 300, height: 205)
    /// The chapter's name on the card: the handle the window is moved by. The controller itself is there to be clicked.
    package static let handle = CGRect(x: 24, y: 232, width: 300, height: 44)
}

/// The way out. The page folds the shell into the controller and turns it over (moods.ts `leave`); the window carries it:
/// straight up, then straight down, head first past the screen's bottom edge.
package enum AidaExit {
    /// The page is done folding and crouching at `jump`; the leap is `height` points high and takes `rise` seconds to the top.
    package static let jump = 0.2, height = 100.0, rise = 0.28
    package static let gravity = 2 * height / (rise * rise), speed = 2 * height / rise
    /// How far up the window is, `s` seconds in.
    package static func up(_ s: Double) -> Double { let u = max(0, s - jump); return speed * u - gravity * u * u / 2 }
    /// When it has fallen `drop` points below where it began.
    package static func time(toFall drop: Double) -> Double { jump + (speed + (speed * speed + 2 * gravity * max(0, drop)).squareRoot()) / gravity }
}
