// PICK-PAD (design §2.4): the highlight for picking outside the page, apart from how it is drawn: what the bar, the
// bubble and the banner say, and which of them changed since they were last shown. Drawing is the app's `PickCanvas`.
import DSBase
import DSConfig
import DSRuntime
import Foundation

/// `#rrggbb` (the `appearance.web` value) as parts from 0 to 1; the page's default blue otherwise.
package struct PickColor: Equatable {
    package var red: Double, green: Double, blue: Double
    package init(_ hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.first == "#" { text.removeFirst() }
        let value = (text.count == 6 ? UInt32(text, radix: 16) : nil) ?? 0x4b6bfb
        red = Double(value >> 16 & 0xff) / 255; green = Double(value >> 8 & 0xff) / 255; blue = Double(value & 0xff) / 255
    }
}

/// What the hint bar says.
package struct PickBar: Equatable {
    package var title: String
    package var hints: [Hint]
    /// What is selected (an element's name, as the app gives it); drawn apart from the hints, after a divider.
    package var label: String
    /// What `label` is (「选中」「目标」), from the dictionary; empty: the label stands alone after the divider.
    package var labelTitle = ""
    /// Centred along the bottom of this rectangle (the window, as the page's bar sits at the bottom of the page).
    package var anchor: CGRect
    /// The anchor is a menu, which the bar would cover: it goes below, or above where there is no room.
    package var outside = false
    /// KEY-ICONS: whether confirm and back are swapped (`parameters.swapConfirm`); the hints' keys follow it.
    package var swapConfirm = false
    package init(title: String, hints: [Hint], label: String, labelTitle: String = "", anchor: CGRect, outside: Bool = false, swapConfirm: Bool = false) {
        self.title = title; self.hints = hints; self.label = label; self.labelTitle = labelTitle
        self.anchor = anchor; self.outside = outside; self.swapConfirm = swapConfirm
    }
    /// A role and what it does here; never a key character (the bar draws whatever key does the role now).
    package struct Hint: Equatable {
        package var role: PadRole, word: String
        package init(role: PadRole, word: String) { self.role = role; self.word = word }
    }
    /// The controller keys `hint` is drawn with.
    package func keys(_ hint: Hint) -> [String] { PadKeys.keys(for: hint.role, swapConfirm: swapConfirm) }

    /// Along the bottom of `anchor`; `outside`: below it, or above where there is no room. Kept 8 points inside the screen.
    package static func place(size: CGSize, along anchor: CGRect, outside: Bool, in screen: CGRect) -> CGRect {
        let below = anchor.maxY + 12
        let top = !outside ? anchor.maxY - 16 - size.height : below + size.height <= screen.maxY - 8 ? below : anchor.minY - 12 - size.height
        return PickBanner.centred(size: size, over: anchor, top: top, in: screen)
    }
}

/// PICK-AGENT (design §3.2): callout bubble placed beside an element in `guide` (or `confirm` / `direct`),
/// dynamically sizing to show the Agent's full reason and any exact text to be filled/inserted without stealing focus.
package struct PickBubble: Equatable {
    package var title: String
    package var text: String
    package var payloadLabel: String?
    package var payload: String?
    package var target: PickRect?
    package var anchor: CGRect?
    /// True while waiting for human approval/choice (`confirm` / `guide`): plays the 3-pulse + 0.5 s rest rim glow.
    package var pulse: Bool = false

    package init(
        title: String,
        text: String,
        target: PickRect,
        payloadLabel: String? = nil,
        payload: String? = nil,
        pulse: Bool = false
    ) {
        self.title = title
        self.text = text
        self.target = target
        self.anchor = nil
        self.payloadLabel = payloadLabel
        self.payload = payload
        self.pulse = pulse
    }

    package init(
        title: String,
        text: String,
        anchor: CGRect,
        payloadLabel: String? = nil,
        payload: String? = nil,
        pulse: Bool = false
    ) {
        self.title = title
        self.text = text
        self.target = nil
        self.anchor = anchor
        self.payloadLabel = payloadLabel
        self.payload = payload
        self.pulse = pulse
    }

    /// Places a bubble of `size` near `target` inside `screen`, preferring above -> below -> right -> left,
    /// then clamping within `margin` of `screen`'s edges.
    package static func place(size: CGSize, around target: CGRect, in screen: CGRect, gap: CGFloat = 12, margin: CGFloat = 12) -> CGRect {
        let safe = screen.insetBy(dx: margin, dy: margin)
        func clamped(_ origin: CGPoint) -> CGRect {
            let x = max(safe.minX, min(max(safe.minX, safe.maxX - size.width), origin.x))
            let y = max(safe.minY, min(max(safe.minY, safe.maxY - size.height), origin.y))
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
        // 1. Above target, horizontally centred
        if target.minY - gap - size.height >= safe.minY {
            return clamped(CGPoint(x: target.midX - size.width / 2, y: target.minY - gap - size.height))
        }
        // 2. Below target, horizontally centred
        if target.maxY + gap + size.height <= safe.maxY {
            return clamped(CGPoint(x: target.midX - size.width / 2, y: target.maxY + gap))
        }
        // 3. Right of target, vertically centred
        if target.maxX + gap + size.width <= safe.maxX {
            return clamped(CGPoint(x: target.maxX + gap, y: target.midY - size.height / 2))
        }
        // 4. Left of target, vertically centred
        if target.minX - gap - size.width >= safe.minX {
            return clamped(CGPoint(x: target.minX - gap - size.width, y: target.midY - size.height / 2))
        }
        // Fallback: whichever vertical side has more room, clamped inside screen
        let roomAbove = target.minY - safe.minY
        let roomBelow = safe.maxY - target.maxY
        if roomAbove > roomBelow {
            return clamped(CGPoint(x: target.midX - size.width / 2, y: target.minY - gap - size.height))
        }
        return clamped(CGPoint(x: target.midX - size.width / 2, y: target.maxY + gap))
    }

    /// Places a window-level bubble (e.g. for `scroll` confirmation when no single element is targeted) centred above the bottom bar.
    package static func placeInWindow(size: CGSize, anchor: CGRect, in screen: CGRect, margin: CGFloat = 12) -> CGRect {
        let safe = screen.insetBy(dx: margin, dy: margin)
        let desiredX = anchor.midX - size.width / 2
        let desiredY = anchor.maxY - 16 - 40 - 12 - size.height
        let x = max(safe.minX, min(max(safe.minX, safe.maxX - size.width), desiredX))
        let y = max(safe.minY, min(max(safe.minY, safe.maxY - size.height), desiredY))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

/// GO-6: a drag's arrow, from the source's centre to where it lets go; global points, top-left origin.
package struct PickArrow: Equatable {
    package var from: CGPoint
    package var to: CGPoint
    package init(from: CGPoint, to: CGPoint) { self.from = from; self.to = to }
}

/// PICK-AGENT (requirement 17): non-intrusive top notice ("Agent 想要介入") shown when an Agent pick arrives while the
/// user is actively driving the selection layer.
package struct PickBanner: Equatable {
    package var text: String
    package var anchor: CGRect
    package init(text: String, anchor: CGRect) { self.text = text; self.anchor = anchor }

    /// In the middle of `anchor`'s top, clear of the menu bar.
    package static func place(size: CGSize, over anchor: CGRect, in screen: CGRect) -> CGRect {
        centred(size: size, over: anchor, top: max(screen.minY + 36, anchor.minY + 18), in: screen)
    }
    static func centred(size: CGSize, over anchor: CGRect, top: CGFloat, in screen: CGRect) -> CGRect {
        let safe = screen.insetBy(dx: 8, dy: 8)
        return CGRect(x: max(safe.minX, min(anchor.midX - size.width / 2, safe.maxX - size.width)), y: max(safe.minY, min(top, safe.maxY - size.height)), width: size.width, height: size.height)
    }
}

/// Where the overlay draws; global points, top-left origin. Tests count the calls.
package protocol PickCanvas: AnyObject {
    func setDots(_ rects: [CGRect], hidden: Int?, color: PickColor)
    func setDot(_ index: Int, hidden: Bool)
    func placeRing(_ rect: CGRect?, color: PickColor)
    func setCandidates(_ rects: [CGRect], color: PickColor)
    func setBar(_ bar: PickBar?)
    func setBubble(_ bubble: PickBubble?, color: PickColor)
    func setBanner(_ banner: PickBanner?)
    func setPulse(_ active: Bool, color: PickColor)
    func setArrow(_ arrow: PickArrow?, color: PickColor)
    func setVisible(_ visible: Bool)
    /// True once what was set so far is on the screen; false when it is not there soon, or was taken away before.
    func settled(_ done: @escaping (Bool) -> Void)
}

package final class PickOverlay {
    package let canvas: PickCanvas
    private var dots: [PickRect]?, color: String?, selected: Int?, ring: PickRect??, bar: PickBar?
    private var candidates: [PickRect] = [], candidatesColor: String?
    private var bubble: PickBubble?, bubbleColor: String?, banner: PickBanner?
    private var pulsing = false, pulseColor: String?
    private var arrow: PickArrow?, arrowColor: String?
    private var layerActive = false
    package private(set) var visible = false
    /// How often the dots were laid out, and the ring moved: a snapshot shown again unchanged adds to neither.
    package private(set) var dotLayouts = 0, ringMoves = 0, dotToggles = 0

    package enum BannerUpdate {
        case keep
        case set(PickBanner?)
    }

    package init(canvas: PickCanvas) { self.canvas = canvas }

    package func show(_ rects: [PickRect], selected: Int?, color hex: String, bar: PickBar?, bubble: PickBubble? = nil, banner: BannerUpdate = .keep, candidates: [PickRect] = [], pulse: Bool = false, arrow: PickArrow? = nil) {
        layerActive = true
        let ink = PickColor(hex)
        if rects != dots || hex != color {
            canvas.setDots(rects.map(\.cgRect), hidden: selected, color: ink)
            dots = rects; dotLayouts += 1
        } else if selected != self.selected {
            if let old = self.selected, rects.indices.contains(old) { canvas.setDot(old, hidden: false); dotToggles += 1 }
            if let new = selected { canvas.setDot(new, hidden: true); dotToggles += 1 }
        }
        let place: PickRect? = selected.flatMap { rects.indices.contains($0) ? rects[$0] : nil }
        if ring == nil || ring! != place || hex != color {
            canvas.placeRing(place?.cgRect, color: ink)
            ring = .some(place); ringMoves += 1
        }
        if candidates != self.candidates || (!candidates.isEmpty && hex != candidatesColor) {
            canvas.setCandidates(candidates.map(\.cgRect), color: ink)
            self.candidates = candidates; candidatesColor = hex
        }
        if bar != self.bar { canvas.setBar(bar); self.bar = bar }
        if bubble != self.bubble || (bubble != nil && hex != bubbleColor) {
            canvas.setBubble(bubble, color: ink)
            self.bubble = bubble; bubbleColor = hex
        }
        if arrow != self.arrow || (arrow != nil && hex != arrowColor) {
            canvas.setArrow(arrow, color: ink)
            self.arrow = arrow; arrowColor = hex
        }
        if pulse != pulsing || (pulse && hex != pulseColor) {
            canvas.setPulse(pulse, color: ink)
            pulsing = pulse; pulseColor = hex
        }
        if case let .set(nextBanner) = banner, nextBanner != self.banner {
            canvas.setBanner(nextBanner)
            self.banner = nextBanner
        }
        self.selected = selected; color = hex
        if !visible { canvas.setVisible(true); visible = true }
    }

    private func clearStaleLayerIfInactive() {
        guard !layerActive else { return }
        let ink = PickColor(color ?? "")
        if let existingDots = dots, !existingDots.isEmpty {
            canvas.setDots([], hidden: nil, color: ink)
            dots = []
        }
        if let existingRing = ring, existingRing != nil {
            canvas.placeRing(nil, color: ink)
            ring = .some(nil)
        }
        if !candidates.isEmpty {
            canvas.setCandidates([], color: ink)
            candidates = []
        }
        if bar != nil {
            canvas.setBar(nil)
            bar = nil
        }
        selected = nil
    }

    /// Updates only the top banner (e.g. while Chrome's own extension overlay is drawing the dots/ring).
    package func setBanner(_ banner: PickBanner?) {
        if banner != nil { clearStaleLayerIfInactive() }
        if banner != self.banner {
            canvas.setBanner(banner)
            self.banner = banner
        }
        if banner != nil {
            if !visible { canvas.setVisible(true); visible = true }
        } else if !layerActive && bubble == nil {
            hide()
        }
    }

    /// Updates only the callout bubble (e.g. alongside Chrome's extension overlay in `guide` / `confirm` tiers).
    package func setBubble(_ bubble: PickBubble?, color hex: String) {
        if bubble != nil { clearStaleLayerIfInactive() }
        let ink = PickColor(hex)
        if bubble != self.bubble || (bubble != nil && hex != bubbleColor) {
            canvas.setBubble(bubble, color: ink)
            self.bubble = bubble; bubbleColor = hex
        }
        if bubble != nil {
            if !visible { canvas.setVisible(true); visible = true }
        } else if !layerActive && banner == nil {
            hide()
        }
    }

    package func hide() {
        layerActive = false
        if pulsing { canvas.setPulse(false, color: PickColor(color ?? "")); pulsing = false }
        if arrow != nil { canvas.setArrow(nil, color: PickColor(color ?? "")); arrow = nil }
        if !candidates.isEmpty { canvas.setCandidates([], color: PickColor(color ?? "")); candidates = [] }
        if bubble != nil { canvas.setBubble(nil, color: PickColor(color ?? "")); bubble = nil }
        if banner != nil { canvas.setBanner(nil); banner = nil }
        guard visible else { return }
        canvas.setVisible(false); visible = false
    }
}
