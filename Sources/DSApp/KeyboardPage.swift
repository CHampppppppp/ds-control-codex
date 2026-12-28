// KeyboardPage.swift — X2 (GH#4): the floating keyboard on screen: the App's Mac keyboard on the page `keyboard.html`, in a
// window that never takes focus and lets clicks through, like the wheel's (the app in front keeps its focus and its caret).
// What it does is `PadKeyboardService` (DSRuntime), whose screen has y up from the bottom left of the primary screen, in
// that screen's points; the page is drawn at the same size on every screen.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

package struct KeyboardParts {
    /// Goes to the next input source; false when there is none.
    package let switchInput: (PadKeyboardService) -> Bool
    package let inputSource: () -> (name: String, method: Bool)
    /// Where the text cursor of the app in front is, or its focused field, as `Screen` counts; nil when it does not say.
    package let caret: () -> CGRect?
    package init(switchInput: @escaping (PadKeyboardService) -> Bool, inputSource: @escaping () -> (name: String, method: Bool), caret: @escaping () -> CGRect?) {
        self.switchInput = switchInput; self.inputSource = inputSource; self.caret = caret
    }
}

/// On the engine.
package final class KeyboardPage: PadKeyboardPage {
    private let windows: any PageWindows
    private var page: FloatingPage!
    package private(set) var scale = 1.0, origin = CGPoint.zero
    package var size: CGSize { PadKeyboardFrame.sized(scale) }
    private var alpha = 0.0

    package init(in windows: any PageWindows) {
        self.windows = windows
        page = FloatingPage("keyboard.html", size: PadKeyboardFrame.baseSize, shadow: true, in: windows) { [weak self] in self?.again() }
    }

    // MARK: Its place

    private var unit: Double { windows.screens.primary?.unitsPerPoint ?? 1 }
    private var height: Double { (windows.screens.primary.map { Double($0.frame.height) } ?? 0) / unit }
    /// From the service's space to the screens' and back.
    private func up(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX / unit, y: height - rect.maxY / unit, width: rect.width / unit, height: rect.height / unit)
    }
    private func down(_ origin: CGPoint) -> CGRect {
        CGRect(x: origin.x * unit, y: (height - origin.y - size.height) * unit, width: size.width * unit, height: size.height * unit)
    }
    /// Under the caret (or the focused text field) of the app in front, kept on that screen; above it when there is no
    /// room below; at the bottom centre of the screen when there is no field to find or no room either way.
    package func place(_ size: CGSize, caret: CGRect?) -> (origin: CGPoint, byField: Bool) {
        let unit = unit, height = height
        return PadKeyboardFrame.place(size, anchor: caret.map { CGRect(x: $0.minX / unit, y: $0.minY / unit, width: $0.width / unit, height: $0.height / unit) },
                                      screens: windows.screens.all.map { (up($0.frame), up($0.visibleFrame)) }, primaryHeight: height,
                                      pointer: windows.pointer.map { CGPoint(x: $0.x / unit, y: height - $0.y / unit) })
    }
    /// KBD-SHIFT 补: the screen a panel at `rect` is on (the one holding its middle, else the main one): a key that names
    /// the display and its size (a new resolution is a new key), and its visible frame.
    package func screen(of rect: CGRect) -> (key: String, visible: CGRect)? {
        let middle = CGPoint(x: rect.midX, y: rect.midY)
        guard let screen = windows.screens.all.first(where: { up($0.frame).contains(middle) }) ?? windows.screens.primary else { return nil }
        return ("\(screen.id)@\(Int(screen.frame.width))x\(Int(screen.frame.height))", up(screen.visibleFrame))
    }

    // MARK: Its window

    package func resize(to scale: Double, origin: CGPoint) {
        self.scale = scale; self.origin = origin
        page.window.put(down(origin), scale: scale * unit)
        if page.look != nil { go(from: origin, to: alpha) }
    }
    package func move(to origin: CGPoint, animated: Bool) {
        let from = here
        self.origin = origin
        if animated { go(from: from, to: alpha) } else { page.window.put(down(origin), scale: scale * unit); if page.look != nil { go(from: origin, to: alpha) } }
    }
    /// Fades in over the theme's focus time. The fade is the window's, not the page's: a CSS fade in a page loaded while
    /// its window was never on screen stayed at nothing the first time (12-08, the first panel of a run was blank).
    package func show(at origin: CGPoint) {
        let seen = seen
        self.origin = origin
        page.window.fade(seen); page.window.put(down(origin), scale: scale * unit); page.window.show()
        go(from: origin, to: 1, seen: seen)
    }
    package func hide() { go(from: here, to: 0) { [weak self] in self?.page.window.hide() } }

    private var here: CGPoint {
        guard let frame = page.look?.frame else { return origin }
        return CGPoint(x: frame.minX / unit, y: height - frame.maxY / unit)
    }
    private var seen: Double { page.look?.alpha ?? alpha }
    private func go(from: CGPoint, to end: Double, seen: Double? = nil, _ done: @escaping () -> Void = {}) {
        let from = PageWindowLook(frame: down(from), alpha: seen ?? self.seen), to = PageWindowLook(frame: down(origin), alpha: end)
        let time = ThemeScale.Motion.focus / 1000
        alpha = end
        page.animate(for: time, { from.towards(to, ThemeCurve.ease($0 / time)) }) { [weak self] in
            guard let self else { return }
            page.window.put(down(origin), scale: scale * unit); page.window.fade(end)
            done()
        }
    }

    // MARK: The page

    private var state: PadKeyboardLook?, focused: PadKeyboardStep?
    /// The page has started over (its process ended). By itself it draws the keyboard as at first, with the focus on G and without
    /// Shift, held modifiers or the emoji: what it showed, if it is in use, so that it and the service mean the same key.
    private func again() {
        guard let state, state.open else { return }
        update(state)
        guard let focused else { return }
        if state.emoji, let text = focused.text { find(text) { _ in } } else { focus(focused.code) { _ in } }
    }
    package func update(_ state: PadKeyboardLook) {
        self.state = state
        call("update", [["open": state.open, "shift": state.shift, "latched": state.latched.map(Int.init), "chinese": state.chinese,
                         "swapConfirm": state.swapConfirm, "emoji": state.emoji, "recent": state.recent] as [String: Any]])
    }
    package func home(_ done: @escaping (PadKeyboardStep?) -> Void) { call("home", [], done) }
    package func move(_ direction: PadKeyboard.Direction, _ done: @escaping (PadKeyboardStep?) -> Void) { call("move", [direction.rawValue], done) }
    package func focus(_ code: UInt16, _ done: @escaping (PadKeyboardStep?) -> Void) { call("focus", [Int(code)], done) }
    package func press(_ code: UInt16) { call("press", [Int(code)]) }
    package func section(_ step: Int, _ done: @escaping (PadKeyboardStep?) -> Void) { call("section", [step], done) }
    package func find(_ emoji: String, _ done: @escaping (PadKeyboardStep?) -> Void) { call("find", [emoji], done) }
    package func slide(_ slide: PadKeyboardGlide.Slide, _ done: @escaping (PadKeyboardStep?) -> Void) { call("slide", [slide.x, slide.y, slide.fresh], done) }

    private func call(_ function: String, _ arguments: [Any], _ done: ((PadKeyboardStep?) -> Void)? = nil) {
        guard let json = PageCall.json(arguments) else { done?(nil); return }
        let script = "window.__dsKeyboard?.\(function)(...\(json))"
        guard let done else { page.window.run(script, nil); return }
        page.window.run(script + " ?? null") { [weak self] answer in
            guard let step = answer.flatMap({ try? JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) }) as? [String: Any],
                  let code = (step["code"] as? NSNumber)?.intValue, let pan = (step["pan"] as? NSNumber)?.doubleValue else { done(nil); return }
            let next = PadKeyboardStep(code: UInt16(code), pan: pan, wall: (step["wall"] as? Bool) ?? false, text: step["text"] as? String)
            self?.focused = next
            done(next)
        }
    }
}

extension PageWindowLook {
    /// That part of the way to another place, as large as it is there.
    func towards(_ end: PageWindowLook, _ part: Double) -> PageWindowLook {
        .init(frame: CGRect(x: frame.minX + (end.frame.minX - frame.minX) * part, y: frame.minY + (end.frame.minY - frame.minY) * part, width: end.frame.width, height: end.frame.height),
              alpha: alpha + (end.alpha - alpha) * part)
    }
}

/// The interface's one easing curve (`--motion-ease`), for what moves outside a page.
package enum ThemeCurve {
    /// How far along something is when `part` of its time is over (0 to 1).
    package static func ease(_ part: Double) -> Double { bezier(ThemeScale.ease, part) }
    static func bezier(_ points: [Double], _ part: Double) -> Double {
        guard part > 0 else { return 0 }
        guard part < 1 else { return 1 }
        func at(_ t: Double, _ a: Double, _ b: Double) -> Double { let s = 1 - t; return 3 * s * s * t * a + 3 * s * t * t * b + t * t * t }
        // x grows with t, so halving finds it; 20 times is a millionth.
        var low = 0.0, high = 1.0
        for _ in 0..<20 { let middle = (low + high) / 2; if at(middle, points[0], points[2]) < part { low = middle } else { high = middle } }
        return at((low + high) / 2, points[1], points[3])
    }
}
