// PanelPage.swift — the windows of the interface the user works in beside the main one, for both systems: where such a window
// opens, that it keeps its place, and what its page and its flow say to each other. The window itself is the system's
// (`PagePanel`, PAL); it takes the keyboard without bringing DS Control forward, so that it is back in the app the user was in
// when the window goes away.
import DSAudio
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore

/// On the engine.
package final class PanelPage {
    package struct Spec {
        package let window: PagePanelSpec
        /// Where `LocalStore` keeps its place. Without one it opens in `side` each time.
        package let key: String?
        /// Where it opens the first time: in the corner at the bottom right, or that far from the right, in the middle.
        package enum Side { case corner, right(Double) }
        package let side: Side
        /// Its page is there from the start and is never let go of: the window opens for words that are being spoken.
        package let ahead: Bool
        /// What the page holds that its flow does not know (`read`, a script with its value), handed back to the function `write`
        /// when the page has been let go of and is there again.
        package let kept: (read: String, write: String)?
        package init(_ window: PagePanelSpec, key: String?, side: Side, ahead: Bool = false, kept: (read: String, write: String)? = nil) {
            self.window = window; self.key = key; self.side = side; self.ahead = ahead; self.kept = kept
        }
    }
    private let spec: Spec, windows: any PageWindows, local: LocalStore
    /// In points; the user can size a card.
    private var size: CGSize
    /// Made the first time it opens: these pages hold a 3D scene, and many will never open them. The page is let go of when it
    /// has been away for a while: AIDA's holds some 180 MB on the Mac.
    private var page: FloatingPage?, panel: (any PagePanel)?
    package static let rest = 120.0
    private var resting: Cancellation?, held: Any?
    /// Shown, and not on its way out.
    package private(set) var open = false
    /// Where it stands, or stood last.
    package private(set) var frame: CGRect?
    package var heard: ([String: Any], @escaping (Any?, String?) -> Void) -> Void = { _, reply in reply(nil, "closed") }
    /// The page starts over; the user asks to close it.
    package var startedOver: () -> Void = {}, asked: () -> Void = {}
    /// The page has said that it listens, and its flow has heard it.
    package var ready: () -> Void = {}

    package init(_ spec: Spec, in windows: any PageWindows, local: LocalStore) {
        self.spec = spec; self.windows = windows; self.local = local; size = spec.window.size
        if spec.ahead { _ = make() }
    }

    /// `start`: where its way begins (`come`), so that it is not seen in its place first.
    package func show(from start: CGRect? = nil) {
        let panel = panel ?? make()
        resting?.cancel(); resting = nil; page?.stop()
        if page?.loaded == false { page?.load() } else if page?.outdated == true { reload() }
        open = true
        let at = frame.flatMap { spec.key != nil && seen($0) ? $0 : nil } ?? opening()
        put(at)
        if let start { panel.put(start, scale: screen(of: at)?.unitsPerPoint ?? 1) }
        panel.show()
    }
    /// `back`: it comes back by itself, so its page is kept however long that takes.
    package func hide(back: Bool = false) {
        open = false; page?.stop(); panel?.hide()
        if let frame { put(frame) }
        resting?.cancel(); resting = back || spec.ahead ? nil : AppEngine.loop.schedule(after: Self.rest) { [weak self] in self?.release() }
    }
    /// Away by a way of its own, `path` for so many seconds: the keyboard is back in the app at once.
    package func leave(for seconds: Double, back: Bool = false, _ path: @escaping @Sendable (Double) -> PageWindowLook) {
        guard open, let page, let panel else { return }
        open = false
        panel.handBack()
        page.animate(for: seconds, path) { [weak self] in self?.hide(back: back) }
    }
    /// Shown, and to its place on such a way.
    package func come(for seconds: Double, _ path: @escaping @Sendable (Double) -> PageWindowLook) {
        guard open, let page, let frame else { return }
        page.animate(for: seconds, path) { [weak self] in self?.put(frame) }
    }
    /// Where it is now, on its way or in its place.
    package var here: CGRect? { page?.look?.frame ?? frame }
    package var screen: Screen? { frame.flatMap(screen(of:)) }

    private func release() {
        resting = nil
        guard !open, let page, page.loaded else { return }
        func go(_ held: Any?) { self.held = held; page.unload(); startedOver() }
        guard let kept = spec.kept else { go(nil); return }
        page.window.run(kept.read) { [weak self] value in
            guard let self, !open else { return }
            go(value.flatMap { try? JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) })
        }
    }
    package func focus() { panel?.focus() }
    package var focused: Bool { panel?.focused == true }
    package func call(_ function: String, _ argument: Any?) { page?.call(function, argument) }

    private func make() -> any PagePanel {
        var made: (any PagePanel)!
        page = FloatingPage { [windows, spec] loaded in
            made = windows.panel(spec.window, .init(
                message: { [weak self] in if let self { hear($0, $1) } else { $1(nil, "closed") } }, loaded: loaded, ended: { [weak self] in self?.ended() },
                closing: { [weak self] in self?.asked() }, moved: { [weak self] in self?.moved(to: $0) }))
            return made
        }
        panel = made
        if spec.window.card != nil {
            dressing = ThemeHub.shared.follow { [weak self] in self?.dress($0) }
            if ThemeHub.shared.current == nil { dress(.fallback) }
        }
        return made
    }
    private var dressing: ThemeHub.Following?
    /// TASTE-802: a card is the theme's 底, flat in a flat theme, over the blur in holo and glow.
    private func dress(_ theme: DerivedTheme) {
        let paper = theme[.paper]
        panel?.dress(.init(red: paper.red, green: paper.green, blue: paper.blue, opacity: theme.texture == .flat ? 1 : 0.86, dark: theme.dark))
    }
    package func relock() { if page?.relock() == true { reload() } }
    private func reload() { startedOver(); page?.load() }
    private func ended() { if open || spec.ahead { reload() } else { page?.unload(); startedOver() } }
    private func hear(_ message: [String: Any], _ reply: @escaping (Any?, String?) -> Void) {
        heard(message, reply)
        guard message["type"] as? String == "ready" else { return }
        if let kept = spec.kept, let held, !(held is NSNull) { call(kept.write, held) }
        held = nil
        ready()
    }

    // MARK: Its place

    private func put(_ frame: CGRect) {
        self.frame = frame
        panel?.put(frame, scale: screen(of: frame)?.unitsPerPoint ?? 1)
    }
    /// What is to be seen of the window when it stands there, as large as on that screen.
    private func body(of frame: CGRect) -> CGRect {
        guard spec.window.card == nil else { return frame }
        let scale = frame.width / size.width, body = spec.window.solid.reduce(CGRect.null) { $0.union($1) }
        return CGRect(x: frame.minX + body.minX * scale, y: frame.minY + body.minY * scale, width: body.width * scale, height: body.height * scale)
    }
    private func screen(of frame: CGRect) -> Screen? { let body = body(of: frame); return windows.screens.screen(at: CGPoint(x: body.midX, y: body.midY)) }
    private func seen(_ frame: CGRect) -> Bool {
        let unit = screen(of: frame)?.unitsPerPoint ?? 1, body = body(of: frame).insetBy(dx: 40 * unit, dy: 40 * unit)
        return windows.screens.all.contains { $0.visibleFrame.intersects(body) }
    }
    private func sized(_ screen: Screen) -> CGSize { CGSize(width: size.width * screen.unitsPerPoint, height: size.height * screen.unitsPerPoint) }
    /// With its top left corner there, as large as the screen it is on wants it.
    private func standing(at corner: CGPoint) -> CGRect {
        let guess = CGPoint(x: corner.x + size.width / 2, y: corner.y + size.height / 2)
        return CGRect(origin: corner, size: windows.screens.screen(at: guess).map(sized) ?? size)
    }
    /// Where the user last put it, else its own place on the screen they work on.
    private func opening() -> CGRect {
        if let key = spec.key, let corner = Self.corner(local.string(forKey: key)) {
            let frame = standing(at: corner)
            if seen(frame) { return within(frame).frame }
        }
        guard let screen = windows.working ?? windows.screens.primary else { return CGRect(origin: .zero, size: size) }
        let area = screen.visibleFrame, size = sized(screen), unit = screen.unitsPerPoint
        // The middle: clear of the Dock or taskbar and of the corner the browser puts its downloads in.
        switch spec.side {
        case .corner: return CGRect(origin: CGPoint(x: area.maxX - size.width, y: area.maxY - size.height), size: size)
        case .right(let gap): return CGRect(origin: CGPoint(x: area.maxX - size.width - gap * unit, y: max(area.minY, area.midY - size.height / 2)), size: size)
        }
    }
    /// Kept on its screen, what can be seen of it: the clear margin around that need not. `edge`: it had to be held back.
    private func within(_ frame: CGRect, on screen: Screen? = nil) -> (frame: CGRect, edge: Bool) {
        guard let screen = screen ?? self.screen(of: frame) else { return (frame, false) }
        let body = body(of: frame), (to, edge) = PadKeyboardFrame.clamp(body.origin, size: body.size, in: screen.visibleFrame, margin: 0)
        return (frame.offsetBy(dx: to.x - body.minX, dy: to.y - body.minY), edge)
    }
    /// That much further right and up, in points; true when a side of its screen held it back.
    package func move(x: Double, y: Double) -> Bool {
        guard let frame, let screen = screen(of: frame) else { return false }
        let (to, edge) = within(frame.offsetBy(dx: x * screen.unitsPerPoint, dy: -y * screen.unitsPerPoint), on: screen)
        put(to)
        return edge
    }
    /// It stays where it is: it opens there the next time.
    package func placed() {
        guard let frame, let key = spec.key else { return }
        local.set([frame.minX, frame.minY].map { String(Int($0.rounded())) }.joined(separator: ","), forKey: key)
    }
    private func moved(to frame: CGRect) {
        guard spec.window.card != nil else { self.frame = standing(at: frame.origin); placed(); return }
        let unit = screen(of: frame)?.unitsPerPoint ?? 1
        self.frame = frame; size = CGSize(width: frame.width / unit, height: frame.height / unit)
        placed()
    }
    static func corner(_ text: String?) -> CGPoint? {
        let parts = (text ?? "").split(separator: ",").map { Int($0) }
        return parts.count == 2 ? parts[0].flatMap { x in parts[1].map { CGPoint(x: x, y: $0) } } : nil
    }
}

/// The note panel's window (design VOICE R16 §12; MEMO-RICH R8): the app's own note editor on a card at the right of the screen,
/// and the form to tidy up a recording. What it does: `MemoPanelFlow`.
package final class NotePage: MemoPanelSurface {
    private let panel: PanelPage
    private var line = ""
    package init(in windows: any PageWindows, local: LocalStore) {
        // SHAPE-11 (design.md §3.17 客场): a shell over other programs is rounded 16.
        panel = PanelPage(.init(.init(page: "memo-editor.html", title: "DS Control", size: CGSize(width: 440, height: 560), card: .init(margin: 18, corner: 16, least: CGSize(width: 320, height: 360))),
                                key: nil, side: .right(16), ahead: true), in: windows, local: local)
        panel.ready = { [weak self] in if let self, !line.isEmpty { hint(line) } }
    }
    package func attach(_ flow: MemoPanelFlow) {
        panel.heard = { [weak flow] in if let flow { flow.receive($0, reply: $1) } else { $1(nil, "closed") } }
        panel.startedOver = { [weak flow] in flow?.reloaded() }; panel.asked = { [weak flow] in flow?.cancel() }
    }
    package func show() { panel.show() }
    package func hide() { panel.hide() }
    package func focus() { panel.focus() }
    package var visible: Bool { panel.open }
    package func hint(_ text: String) { line = text; panel.call("window.__dsMemoEditor?.hint?.", text) }
    package func call(_ function: String, _ argument: Any?) { panel.call(function, argument) }
}

/// The first-run guide's window: a card, and over its top edge the controller. The user goes to
/// the system's settings, the browser and their own Agent on the way, and it stays beside them. What it does: `GuideFlow`.
package final class GuidePage: GuideSurface {
    private let panel: PanelPage
    package init(in windows: any PageWindows, local: LocalStore) {
        panel = PanelPage(.init(.init(page: "guide.html", title: "AIDA", size: CGSize(width: GuideShape.size.width, height: GuideShape.size.height),
                                      solid: [GuideShape.card, GuideShape.body], handle: GuideShape.handle), key: "guidePlace", side: .right(24)), in: windows, local: local)
    }
    package func attach(_ flow: GuideFlow) {
        panel.heard = { [weak flow] in if let flow { flow.receive($0, reply: $1) } else { $1(nil, "closed") } }
        panel.startedOver = { [weak flow] in flow?.reloaded() }; panel.asked = { [weak flow] in flow?.close() }
    }
    package func show() { panel.show() }
    package func hide() { panel.hide() }
    package func focus() { if panel.open { panel.show() } }
    package func relock() { panel.relock() }
    package var keyboard: Bool { panel.focused }
    package func call(_ function: String, _ argument: Any?) { panel.call(function, argument) }
}

/// AIDA's window: the page draws the chat's rounded shell and, over its top edge, the controller.
/// Closed, the page folds the shell into the controller and turns it over, and the window carries it up and down past the
/// screen's bottom edge. While its Agent acts, the shell becomes the step strip at the bottom left, and comes back from there.
package final class AidaPage: AidaSurface {
    private let panel: PanelPage, windows: any PageWindows
    package init(in windows: any PageWindows, local: LocalStore) {
        self.windows = windows
        let size = AidaShape.size, inset = AidaShape.inset
        let shell = CGRect(x: inset.left, y: inset.top, width: size.width - inset.left - inset.right, height: size.height - inset.top - inset.bottom)
        panel = PanelPage(.init(.init(page: "aida.html", title: "AIDA", size: CGSize(width: size.width, height: size.height), solid: [shell, AidaShape.handle], handle: AidaShape.handle),
                                key: "aidaPlace", side: .corner, kept: ("window.__dsAida?.draft() ?? null", "window.__dsAida?.restore")), in: windows, local: local)
    }
    package func attach(_ flow: AidaFlow) {
        panel.heard = { [weak flow] in if let flow { flow.receive($0, reply: $1) } else { $1(nil, "closed") } }
        panel.startedOver = { [weak flow] in flow?.reloaded() }; panel.asked = { [weak flow] in flow?.close() }
        panel.ready = { [weak panel] in panel?.call("window.__dsAida?.focus", nil) }
    }
    package func show() {
        panel.show()
        panel.call("window.__dsAida?.fold", "")
        panel.call("window.__dsAida?.focus", nil)
    }
    package func hide() -> Double? {
        guard panel.open, !windows.reduceMotion, let home = panel.here, let screen = panel.screen else { panel.hide(); return nil }
        let unit = screen.unitsPerPoint, floor = screen.frame.maxY
        panel.leave(for: AidaExit.time(toFall: (floor - home.minY) / unit)) { gone in
            // Cut at the edge, not only moved past it: another screen may stand below this one.
            let top = home.minY - AidaExit.up(gone) * unit
            return .init(frame: CGRect(x: home.minX, y: top, width: home.width, height: max(1, min(home.height, floor - top))), alpha: 1)
        }
        // As the middle of the controller passes the edge.
        return AidaExit.time(toFall: (floor - home.minY) / unit - AidaShape.handle.midY)
    }
    package var keyboard: Bool { panel.focused }
    package func call(_ function: String, _ argument: Any?) { panel.call(function, argument) }
    package func move(x: Double, y: Double) -> Bool { panel.move(x: x, y: y) }
    package func placed() { panel.placed() }

    /// The keyboard and the pointer are the app's at once, so the Agent's keys land there and not in the chat. The page draws
    /// the shell's change of shape (aida.css `.aida-fold`), the window its way across the screen; both take as long.
    package func fold(_ folded: Bool) {
        guard !windows.reduceMotion, let home = panel.frame, let strip = strip() else { if folded { panel.hide(back: true) } else { show() }; return }
        let time = ThemeScale.Motion.page / 1000, from = PageWindowLook(frame: folded ? panel.here ?? home : strip, alpha: 1), to = PageWindowLook(frame: folded ? strip : home, alpha: 1)
        if folded {
            panel.call("window.__dsAida?.fold", "in")
            panel.leave(for: time, back: true) { from.towards(to, ThemeCurve.ease($0 / time)) }
        } else {
            panel.show(from: strip)
            panel.come(for: time) { from.towards(to, ThemeCurve.ease($0 / time)) }
            panel.call("window.__dsAida?.fold", "out")
        }
    }
    /// Where the window stands when the shell in its bottom left corner is the strip (`PickStripPlace`), about as high as one
    /// with two steps; it is drawn there already.
    private func strip() -> CGRect? {
        guard let screen = panel.screen, let home = panel.frame else { return nil }
        let unit = screen.unitsPerPoint, area = screen.visibleFrame
        return CGRect(x: area.minX + (PickStripPlace.margin - AidaShape.inset.left) * unit, y: area.maxY - (PickStripPlace.margin - AidaShape.inset.bottom) * unit - home.height,
                      width: home.width, height: home.height)
    }
}
