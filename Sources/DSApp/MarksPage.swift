// MarksPage.swift — what the Agent's picking shows over other programs, for both systems (ONE-APP 3.4): the marks, the hint bar,
// the bubble, the glow round each screen and the step strip, each in a spot of its own, all drawn by one page
// (`PageGroup`; ui/src/pick/main.ts). Here is what each says and where it stands; the page says how large the words made it.
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore

/// On the engine.
package final class MarksPage: PickCanvas, PickPresenceDisplay {
    /// Round what is drawn, in points: the widest glow and shadow end inside it.
    static let margin = 60.0
    /// The strip's shadow is narrower; its window is this tall from the start, so that growing is the page's alone.
    static let stripMargin = 32.0, stripRoom = 420.0
    /// The pages go after this long with nothing to show.
    static let rest = 30.0
    /// What was asked to be seen (`settled`) and is not by then counts as not shown.
    static let patience = 3.0

    private let windows: any PageWindows
    private var group: (any PageGroup)!, kept: [Any] = [], resting: Cancellation?
    private enum State { case empty, loading, there }
    private var state = State.empty, screens: [Screen] = []
    /// A drawing is planned; one is with the page; another is wanted after it.
    private var planned = false, busy = false, again = false, drawing = 0
    /// The windows on the screen and where they stand.
    private var shown: [String: CGRect] = [:]
    private var corners: [Int: (serial: Int, corner: PickStripPlace.Corner)] = [:]
    private var waiting: [Int: (Bool) -> Void] = [:], asked: [Int: [Int]] = [:], numbers = 0

    // What there is to draw, as last said.
    private var dots: (rects: [CGRect], hidden: Int?, color: PickColor) = ([], nil, PickColor("")), candidates: [CGRect] = []
    private var ring: (rect: CGRect, color: PickColor)?, bar: PickBar?, bubble: (what: PickBubble, color: PickColor)?, banner: PickBanner?, arrow: PickArrow?
    private var pulsing = false, visible = false
    private var edge: (header: PickPresenceHeader, level: PickControlLevel, color: String)?

    package init(in windows: any PageWindows) {
        self.windows = windows
        group = windows.group("pick.html", part: "pick-part.html", .init(
            message: { [weak self] in if $0["type"] as? String == "drawn", let serial = $0["serial"] as? Int { self?.drawn(serial) } },
            loaded: { [weak self] in self?.loaded() }, ended: { [weak self] in self?.ended() }))
        kept.append(windows.screens.onChange { [weak self] in self?.change() })
        kept.append(ThemeHub.shared.follow { [weak self] in self?.wear($0) })
    }
    deinit { group.close() }

    // MARK: PickCanvas

    package func setDots(_ rects: [CGRect], hidden: Int?, color: PickColor) { dots = (rects, hidden, color); change() }
    package func setDot(_ index: Int, hidden: Bool) { if hidden { dots.hidden = index } else if dots.hidden == index { dots.hidden = nil }; change() }
    package func placeRing(_ rect: CGRect?, color: PickColor) { ring = rect.map { ($0, color) }; change() }
    package func setCandidates(_ rects: [CGRect], color: PickColor) { candidates = rects; if !rects.isEmpty { dots.color = color }; change() }
    package func setBar(_ bar: PickBar?) { self.bar = bar; change() }
    package func setBubble(_ bubble: PickBubble?, color: PickColor) { self.bubble = bubble.map { ($0, color) }; change() }
    package func setBanner(_ banner: PickBanner?) { self.banner = banner; change() }
    package func setPulse(_ active: Bool, color: PickColor) { pulsing = active; change() }
    package func setArrow(_ arrow: PickArrow?, color: PickColor) { self.arrow = arrow; if arrow != nil { dots.color = color }; change() }
    package func setVisible(_ visible: Bool) { self.visible = visible; change() }
    package func settled(_ done: @escaping (Bool) -> Void) {
        numbers += 1
        let number = numbers
        waiting[number] = done
        AppEngine.loop.schedule(after: Self.patience) { [weak self] in self?.answer([number], false) }
        change()
    }

    // MARK: PickPresenceDisplay

    package func showEdge(_ header: PickPresenceHeader?, level: PickControlLevel, color: String) { edge = header.map { ($0, level, color) }; change() }
    /// Nothing round the target: the glow is enough.
    package func showTarget(_ pid: ProcessID?, color: String) {}
    package func pulseTarget(_ pid: ProcessID, color: String) {}

    // MARK: The pages

    private func load() {
        away(); asked = [:]
        screens = windows.screens.all
        state = .loading; busy = false; again = false; drawing += 1
        group.load([], parts: names)
    }
    /// Every window, the lowest first.
    private var names: [String] {
        func each(_ part: String) -> [String] { screens.indices.map { "\(part)-\($0)" } }
        return each("edge") + each("marks") + ["ring", "bar", "bubble", "banner"] + each("strip")
    }
    private func loaded() {
        guard state == .loading else { return }
        state = .there
        wear(ThemeHub.shared.current)
        draw()
    }
    /// Their process went: what is to be seen is drawn again by new ones.
    private func ended() {
        // Whoever waits is asked for again: these pages cannot answer any more.
        state = .empty; shown = [:]; asked = [:]; busy = false; drawing += 1
        change()
    }
    private func wear(_ theme: DerivedTheme?) { if state == .there, let script = theme.flatMap(PageCall.wear) { group.run(script, nil) } }
    private func away() {
        for name in shown.keys { group.spot(name)?.hide() }
        shown = [:]; corners = [:]
    }

    // MARK: Drawing

    /// Several things change together: one drawing for all of them.
    private func change() {
        guard !planned else { return }
        planned = true
        AppEngine.loop.post { [weak self] in self?.planned = false; self?.draw() }
    }
    private func draw() {
        let anything = edge != nil || visible && (!dots.rects.isEmpty || !candidates.isEmpty || ring != nil || bar != nil || bubble != nil || banner != nil || arrow != nil)
        guard anything else { clear(); return }
        resting?.cancel(); resting = nil
        guard state != .empty, screens == windows.screens.all else { load(); return }
        guard state == .there else { return }
        guard !busy else { again = true; return }
        let parts = parts(), gone = shown.keys.filter { parts[$0] == nil }
        var contents: [String: Any] = parts.mapValues(\.content)
        for name in gone { contents[name] = NSNull() }
        guard let arguments = PageCall.json([contents, accents]) else { return }
        busy = true; drawing += 1
        let drawing = drawing
        group.run("window.__dsPick?.update(...\(arguments))") { [weak self] in
            guard let self, drawing == self.drawing else { return }
            busy = false
            let sizes = $0.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: [Double]]
            for name in gone { group.spot(name)?.hide(); shown[name] = nil }
            // In their order: the one shown last lies on top.
            var whole = sizes != nil
            for name in names { if let part = parts[name], !stand(name, part, sizes?[name].flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil }) { whole = false } }
            // The page did not draw it all: nobody is told that it is seen. It could not answer: its process may just have ended, and
            // new pages answer (`ended`); if none come, the time runs out.
            if again { again = false; draw() } else if whole { ask() } else if sizes != nil { answer(unasked, false) }
        }
    }
    private func stand(_ name: String, _ part: Part, _ size: CGSize?) -> Bool {
        guard let spot = group.spot(name), let frame = part.frame(size) else { return false }
        if shown[name] != frame { spot.put(frame, scale: part.screen.unitsPerPoint); shown[name] = frame }
        // Each time: a menu that opened since lies on top.
        spot.show()
        return true
    }
    /// Gone at once, without waiting for the page.
    private func clear() {
        answer(Array(waiting.keys), false)
        guard !shown.isEmpty || resting == nil && state != .empty else { return }
        let names = Array(shown.keys)
        away()
        busy = false; again = false; drawing += 1
        if state == .there, let arguments = PageCall.json([Dictionary(uniqueKeysWithValues: names.map { ($0, NSNull()) }), accents]) {
            group.run("window.__dsPick?.update(...\(arguments))", nil)
        }
        resting?.cancel()
        resting = AppEngine.loop.schedule(after: Self.rest) { [weak self] in
            guard let self else { return }
            resting = nil; state = .empty
            group.unload()
        }
    }

    // MARK: Seen

    /// What stands there now is on the screen: whoever waits for that is told once the windows have shown a frame of it.
    private func ask() {
        let waiting = unasked
        guard !waiting.isEmpty, let arguments = PageCall.json([drawing, Array(shown.keys)]) else { return }
        asked[drawing] = waiting
        group.run("window.__dsPick?.drawn(...\(arguments))", nil)
    }
    private var unasked: [Int] { waiting.keys.filter { number in !asked.values.contains { $0.contains(number) } } }
    private func drawn(_ serial: Int) { if let numbers = asked.removeValue(forKey: serial) { answer(numbers, true) } }
    private func answer(_ numbers: [Int], _ seen: Bool) { for number in numbers.sorted() { waiting.removeValue(forKey: number)?(seen) } }

    // MARK: The parts

    /// `frame`: the window's, as `Screen` counts, from the size its words took in points.
    private struct Part { let content: [String: Any], screen: Screen, frame: (CGSize?) -> CGRect? }

    private var accents: [String] {
        // The red and the user's always, seen or not: the islands keep one look, and nothing in them is ever taken for either.
        let all = [PickColor(PickGlowTone.dangerColor).hex, dots.color.hex] + [bubble?.color.hex, edge.map { PickColor($0.color).hex }].compactMap { $0 }
        return all.enumerated().filter { all.firstIndex(of: $1) == $0 }.map(\.element)
    }
    private func parts() -> [String: Part] {
        var parts: [String: Part] = [:]
        let still = windows.reduceMotion
        if let edge {
            for (index, screen) in screens.enumerated() {
                let glow: [String: Any] = ["size": Self.round([screen.frame.width / screen.unitsPerPoint, screen.frame.height / screen.unitsPerPoint]),
                                           "glow": PickGlowStyle.edge(edge.level, reduceMotion: still).json, "color": PickGlowColor.edge(PickColor(edge.color).hex)]
                parts["edge-\(index)"] = Part(content: glow, screen: screen) { _ in screen.frame }
                parts["strip-\(index)"] = strip(edge.header, edge.color, index, still)
            }
        }
        guard visible else { return parts }
        for (index, screen) in screens.enumerated() { parts["marks-\(index)"] = marks(screen) }
        if let ring, let screen = home(ring.rect) {
            // Whole units, so that a jump moves only the window.
            let rect = ring.rect.integral, unit = screen.unitsPerPoint, frame = rect.insetBy(dx: -Self.margin * unit, dy: -Self.margin * unit).integral
            let glow = pulsing ? still ? PickGlowStyle.ring.steady : .ring : .quietRing
            parts["ring"] = Part(content: ["box": Self.box(rect, frame.origin, unit), "color": ring.color.hex, "glow": glow.json], screen: screen) { _ in frame }
        }
        if let bar, let screen = home(bar.anchor) {
            parts["bar"] = island(["title": bar.title, "hints": bar.hints.map { ["keys": bar.keys($0), "word": $0.word] as [String: Any] }, "label": bar.label, "labelTitle": bar.labelTitle], screen) {
                PickBar.place(size: $0, along: Self.local(bar.anchor, screen), outside: bar.outside, in: $1)
            }
        }
        if let (what, color) = bubble, let screen = home(what.target?.cgRect ?? what.anchor ?? .zero) {
            var said: [String: Any] = ["screen": [screen.frame.width / screen.unitsPerPoint, screen.frame.height / screen.unitsPerPoint], "color": color.hex, "title": what.title, "text": what.text,
                                       "payloadLabel": what.payloadLabel ?? "", "payload": what.payload ?? ""]
            if what.pulse {
                said["glow"] = (still ? PickGlowStyle.bubble.steady : .bubble).json
                said["mark"] = (still ? PickGlowStyle.mark.steady : .mark).json
            }
            parts["bubble"] = island(said, screen) {
                if let target = what.target { return PickBubble.place(size: $0, around: Self.local(target.cgRect, screen), in: $1) }
                return PickBubble.placeInWindow(size: $0, anchor: what.anchor.map { Self.local($0, screen) } ?? $1, in: $1)
            }
        }
        if let banner, let screen = home(banner.anchor) {
            parts["banner"] = island(["text": banner.text], screen) { PickBanner.place(size: $0, over: Self.local(banner.anchor, screen), in: $1) }
        }
        return parts
    }
    /// Stands where `place` says, in points of its screen, whose rectangle it gets.
    private func island(_ content: [String: Any], _ screen: Screen, _ place: @escaping (CGSize, CGRect) -> CGRect) -> Part {
        Part(content: content.merging(["margin": Self.margin]) { $1 }, screen: screen) { size in
            size.map { Self.global(place($0, CGRect(origin: .zero, size: Self.local(screen.frame, screen).size)).insetBy(dx: -Self.margin, dy: -Self.margin), screen) }
        }
    }
    private func strip(_ header: PickPresenceHeader, _ color: String, _ index: Int, _ still: Bool) -> Part {
        let screen = screens[index], margin = Self.stripMargin
        let content: [String: Any] = [
            "margin": margin, "width": PickStripPlace.width, "still": still, "color": PickColor(color).hex, "why": header.why ?? "", "warning": header.warning ?? "",
            "stop": header.stop.map { piece in
                switch piece { case .text(let words): ["text": words]; case .key(let key): ["key": key.rawValue] }
            },
            "steps": header.steps.enumerated().map { index, row in
                ["sign": row.mark.sign, "color": row.mark.color, "text": row.text, "times": row.times, "faded": header.faded(index)] as [String: Any]
            },
        ]
        return Part(content: content, screen: screen) { [weak self] size in
            guard let self, let size else { return nil }
            let usable = Self.local(screen.visibleFrame, screen)
            // Another corner only with a new announcement.
            if corners[index]?.serial != header.clear.serial {
                corners[index] = (header.clear.serial, PickStripPlace.corner(height: size.height, in: usable, clearOf: header.clear.boxes.map { Self.local($0, screen) }))
            }
            let frame = PickStripPlace.frame(height: max(Self.stripRoom, size.height), in: usable, corner: corners[index]?.corner ?? .left)
            return Self.global(frame.insetBy(dx: -margin, dy: -margin), screen)
        }
    }
    /// The dots, the candidates and a drag's arrow, in a window no larger than they are.
    private func marks(_ screen: Screen) -> Part? {
        let unit = screen.unitsPerPoint, here = { (point: CGPoint) in screen.frame.contains(point) }
        let points = dots.rects.map { CGPoint(x: $0.minX + min(8 * unit, $0.width / 2), y: $0.minY + min(8 * unit, $0.height / 2)) }
        let boxes = candidates.filter { $0.intersects(screen.frame) }
        // The one left out counts for the size: leaving out another moves nothing.
        var all = points.filter(here).map { CGRect(origin: $0, size: .zero) } + boxes
        let line = arrow.map { CGRect(x: min($0.from.x, $0.to.x), y: min($0.from.y, $0.to.y), width: abs($0.from.x - $0.to.x), height: abs($0.from.y - $0.to.y)) }
        let crossing = line.map { $0.insetBy(dx: -1, dy: -1).intersects(screen.frame) } ?? false
        if crossing, let line { all.append(line) }
        guard let first = all.first else { return nil }
        let frame = all.dropFirst().reduce(first) { a, b in
            let x = min(a.minX, b.minX), y = min(a.minY, b.minY)
            return CGRect(x: x, y: y, width: max(a.maxX, b.maxX) - x, height: max(a.maxY, b.maxY) - y)
        }.insetBy(dx: -20 * unit, dy: -20 * unit).integral
        let point = { (at: CGPoint) in Self.round([(at.x - frame.minX) / unit, (at.y - frame.minY) / unit]) }
        var content: [String: Any] = ["color": dots.color.hex, "dots": points.indices.filter { $0 != dots.hidden && here(points[$0]) }.map { point(points[$0]) },
                                      "candidates": boxes.map { Self.box($0, frame.origin, unit) }]
        if crossing, let arrow { content["arrow"] = ["from": point(arrow.from), "to": point(arrow.to)] }
        return Part(content: content, screen: screen) { _ in frame }
    }

    /// The screen its middle is on, or one it touches.
    private func home(_ rect: CGRect) -> Screen? {
        screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) } ?? screens.first { $0.frame.intersects(rect) } ?? screens.first
    }
    private static func round(_ values: [Double]) -> [Double] { values.map { ($0 * 100).rounded() / 100 } }
    private static func box(_ rect: CGRect, _ origin: CGPoint, _ unit: Double) -> [Double] {
        round([(rect.minX - origin.x) / unit, (rect.minY - origin.y) / unit, rect.width / unit, rect.height / unit])
    }
    /// Points from the screen's top left, and back.
    private static func local(_ rect: CGRect, _ screen: Screen) -> CGRect {
        let unit = screen.unitsPerPoint
        return CGRect(x: (rect.minX - screen.frame.minX) / unit, y: (rect.minY - screen.frame.minY) / unit, width: rect.width / unit, height: rect.height / unit)
    }
    private static func global(_ rect: CGRect, _ screen: Screen) -> CGRect {
        let unit = screen.unitsPerPoint
        return CGRect(x: (screen.frame.minX + rect.minX * unit).rounded(), y: (screen.frame.minY + rect.minY * unit).rounded(), width: (rect.width * unit).rounded(.up), height: (rect.height * unit).rounded(.up))
    }
}

extension PickGlowStyle {
    /// The ring's glow, and how it beats while a step waits for the person.
    static let quietRing = PickGlowStyle(rim: 0, rimAlpha: 0, radius: 9, opacity: 0.35)
    static let ring = PickGlowStyle(rim: 2, rimAlpha: 1, radius: 9, opacity: 0.35, pulse: .asking(
        radii: [9, 22, 14, 9, 9, 24, 15, 9, 9, 28, 17, 9, 9], opacities: [0.35, 0.90, 0.58, 0.35, 0.35, 0.92, 0.60, 0.35, 0.35, 1, 0.65, 0.35, 0.35]))
    /// The bubble's slanted mark, which beats with it.
    static let mark = PickGlowStyle(rim: 0, rimAlpha: 1, radius: 4, opacity: 0.25, pulse: .asking(
        radii: [4, 14, 7, 4, 4, 14, 7, 4, 4, 18, 9, 4, 4], opacities: [0.25, 0.95, 0.45, 0.25, 0.25, 0.95, 0.45, 0.25, 0.25, 1, 0.55, 0.25, 0.25]))

    var json: [String: Any] {
        var glow: [String: Any] = ["rim": rim, "rimAlpha": rimAlpha, "radius": radius, "opacity": opacity, "gain": gain]
        if let pulse { glow["pulse"] = ["cycle": pulse.cycle, "keyTimes": pulse.keyTimes, "radii": pulse.radii, "opacities": pulse.opacities, "lift": pulse.lift] as [String: Any] }
        return glow
    }
}
extension PickGlowStyle.Pulse {
    fileprivate static func asking(radii: [Double], opacities: [Double]) -> Self {
        var pulse = ask
        pulse.radii = radii; pulse.opacities = opacities
        return pulse
    }
}
extension PickColor {
    var hex: String { "#" + [red, green, blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined() }
}
