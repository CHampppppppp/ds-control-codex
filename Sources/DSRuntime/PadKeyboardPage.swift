// X2 (GH#4): the floating keyboard on screen, as its service sees it, and where it may sit. The window is the app's.
// The caps are named by macOS key codes on every system, as the page names them.
import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL

/// X2 (GH#4): what the service needs of the keyboard on screen (the page in its panel; a fake in tests).
package protocol PadKeyboardPage: AnyObject {
    /// Its size on screen: the page's own size times `scale`.
    var size: CGSize { get }
    /// KBD-MORE: how big it is drawn (1 = the page's own size), and drawing it that big with its bottom-left at `origin`.
    var scale: Double { get }
    func resize(to scale: Double, origin: CGPoint)
    /// KBD-SHIFT 补: where the panel is (its bottom-left, screen coordinates), and moving it there — at once while the
    /// right stick drags it, gliding for the Agent's `dsctl keyboard move`.
    var origin: CGPoint { get }
    func move(to origin: CGPoint, animated: Bool)
    func show(at origin: CGPoint)
    func hide()
    /// Shift held, the latched modifier caps, 中/英, ✕ and ○ swapped.
    func update(_ state: PadKeyboardLook)
    /// The focus to the home cap, a step, or onto a cap; nil when the page is not there (yet).
    func home(_ done: @escaping (PadKeyboardStep?) -> Void)
    func move(_ direction: PadKeyboard.Direction, _ done: @escaping (PadKeyboardStep?) -> Void)
    func focus(_ code: UInt16, _ done: @escaping (PadKeyboardStep?) -> Void)
    /// A cap was pressed: it dips for a moment.
    func press(_ code: UInt16)
    /// KBD-SHIFT: the emoji page's category back (-1) or on (1); the focus keeps its place.
    func section(_ step: Int, _ done: @escaping (PadKeyboardStep?) -> Void)
    /// KBD-SHIFT: the focus onto `emoji` on the emoji page (its category turned up); nil when the page has none.
    func find(_ emoji: String, _ done: @escaping (PadKeyboardStep?) -> Void)
    /// KBD-GLIDE: the focus as far as a finger slid on the touchpad (in keys).
    func slide(_ slide: PadKeyboardGlide.Slide, _ done: @escaping (PadKeyboardStep?) -> Void)
}
/// Shift held, the latched modifier caps, 中/英, ✕ and ○ swapped; KBD-SHIFT: the emoji page up and the recent emoji.
package struct PadKeyboardLook: Equatable {
    package var open = false, shift = false, latched: [UInt16] = [], chinese = false, swapConfirm = false
    package var emoji = false, recent: [String] = []
    package init(open: Bool = false, shift: Bool = false, latched: [UInt16] = [], chinese: Bool = false, swapConfirm: Bool = false,
                 emoji: Bool = false, recent: [String] = []) {
        self.open = open; self.shift = shift; self.latched = latched; self.chinese = chinese; self.swapConfirm = swapConfirm
        self.emoji = emoji; self.recent = recent
    }
}
/// Where the focus is after a step: the cap's code, where it sits (-1 left … 1 right); `wall` when nothing was that way;
/// `text` the emoji on an emoji cap (KBD-SHIFT).
package struct PadKeyboardStep: Equatable {
    package var code: UInt16, pan: Double, wall: Bool, text: String?
    package init(code: UInt16, pan: Double, wall: Bool = false, text: String? = nil) {
        self.code = code; self.pan = pan; self.wall = wall; self.text = text
    }
}

/// The panel's size and place. Screen coordinates have y up, from the bottom left of the first screen (as AppKit's).
package enum PadKeyboardFrame {
    /// The main block and the arrows of the Mac keyboard at the picker's cap size, the hint row, room for the focus.
    package static let baseSize = CGSize(width: 780, height: 372)
    /// KBD-MORE: L2 + the right stick, `dsctl keyboard size`: from 80 % to 200 %, a tenth a step.
    package static let minScale = 0.8, maxScale = 2.0, scaleStep = 0.1
    package static func sized(_ scale: Double) -> CGSize { CGSize(width: baseSize.width * scale, height: baseSize.height * scale) }

    /// KBD-SHIFT 补: `origin` kept inside `visible` (a margin from each side) for a panel of `size`; `edge` when it had to be
    /// held back. Pure, for tests.
    package static func clamp(_ origin: CGPoint, size: CGSize, in visible: CGRect, margin: CGFloat = 8) -> (origin: CGPoint, edge: Bool) {
        let x = min(max(origin.x, visible.minX + margin), max(visible.minX + margin, visible.maxX - size.width - margin))
        let y = min(max(origin.y, visible.minY + margin), max(visible.minY + margin, visible.maxY - size.height - margin))
        return (CGPoint(x: x, y: y), abs(x - origin.x) > 0.01 || abs(y - origin.y) > 0.01)
    }
    /// Whether a panel at `origin` sits wholly on `visible` (a remembered place still fits).
    package static func fits(_ origin: CGPoint, size: CGSize, in visible: CGRect) -> Bool {
        visible.contains(CGRect(origin: origin, size: size))
    }

    /// KBD-MORE: the size it first opens at on a screen: as big as the screen is wide past a laptop's (1800 points wide
    /// and under: 100 %; 2560: 140 %), a tenth a step, and never more than fits the screen.
    package static func defaultScale(for visible: CGRect) -> Double {
        let wanted = (max(1, visible.width / 1800) * 10).rounded() / 10
        return min(min(wanted, maxScale), largest(in: visible))
    }
    /// KBD-MORE: the biggest step that still fits `visible` with the margin all round.
    package static func largest(in visible: CGRect, margin: CGFloat = 8) -> Double {
        let fit = min((visible.width - 2 * margin) / baseSize.width, (visible.height - 2 * margin) / baseSize.height)
        return max(minScale, min(maxScale, (Double(fit) * 10).rounded(.down) / 10))
    }

    /// Room left under (or over) the caret for the input method's candidate bar, which shows there.
    package static let candidateRoom: CGFloat = 56
    /// Pure, for tests: `anchor` is in the accessibility API's coordinates (top-left of the primary screen, y down).
    package static func place(_ size: CGSize, anchor: CGRect?, screens: [(frame: CGRect, visible: CGRect)], primaryHeight: CGFloat,
                      pointer: CGPoint? = nil) -> (origin: CGPoint, byField: Bool) {
        let gap = Self.candidateRoom, margin: CGFloat = 8
        let ns = anchor.map { CGRect(x: $0.minX, y: primaryHeight - $0.maxY, width: $0.width, height: $0.height) }
        let screen = ns.flatMap { rect in screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) } }
            ?? pointer.flatMap { at in screens.first { $0.frame.contains(at) } } ?? screens.first
        guard let visible = screen?.visible else { return (.zero, false) }
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, visible.minX + margin), visible.maxX - size.width - margin) }
        if let ns {
            let x = clampX(ns.midX - size.width / 2)
            let below = ns.minY - gap - size.height
            if below >= visible.minY + margin { return (CGPoint(x: x, y: below), true) }
            let above = ns.maxY + gap
            if above + size.height <= visible.maxY - margin { return (CGPoint(x: x, y: above), true) }
        }
        return (CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 24), false)
    }
}

extension PadKeyboard {
    package static var langCode: UInt16 { langKey.macCode.map(UInt16.init) ?? 0 }
}
extension PadKeyboard.Stroke {
    package init(code: UInt16, shift: Bool = false, option: Bool = false) { self.init(key: Key(macCode: Int(code))!, shift: shift, option: option) }
    package var code: UInt16 { key.macCode.map(UInt16.init) ?? 0 }
    package var keys: [UInt16] { chord.compactMap(\.macCode).map(UInt16.init) }
}
