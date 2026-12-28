// PICK-EGO describer: what the person sees while DS Control is in control of the computer (N1, the screen-edge glow and
// its header) and which app the Agent is bound to (N4, the target's glow). Pure: the presence state machine, the header
// text and the look; the windows that draw them are in state/adapters/presence/, the control in state/PickPresence.swift.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// A controller button drawn as its icon in the presence header.
package enum PickPadKey: String, Equatable, CaseIterable {
    case create, options

    /// The keycap text drawn when the icon cannot be loaded.
    package var fallback: String {
        switch self {
        case .create: return L10n.t("pick.presence.key.create.label")
        case .options: return L10n.t("pick.presence.key.options.label")
        }
    }
}

/// The step strip at the bottom left of every screen while DS Control is in control (GO-8): why the Agent is doing this
/// (its own `why`), its latest steps, how to stop it (the takeover chord as button icons), and in the dangerous case why
/// the glow is red. The glow itself says that DS Control is in control, so the strip carries no title.
package struct PickPresenceHeader: Equatable {
    package enum Piece: Equatable {
        case text(String)
        case key(PickPadKey)
    }

    package var stop: [Piece]
    /// The Agent's `why` for the step in hand; nil when it wrote none.
    package var why: String? = nil
    /// The latest steps, oldest first, at most `PickPresence.maxRows`.
    package var steps: [PickStepRow] = []
    /// The dangerous case only (`PickGlowTone.danger`): why the glow is red.
    package var warning: String? = nil
    /// What the strip keeps clear of (PickStripPlace).
    package var clear = PickStripClear()

    /// The strip in the App's language. The takeover chord is `Create + Options`. `tone`: `.danger` adds the warning.
    package static func current(why: String? = nil, steps: [PickStepRow] = [], tone: PickGlowTone = .healthy,
                                clear: PickStripClear = PickStripClear()) -> PickPresenceHeader {
        PickPresenceHeader(stop: pieces(L10n.t("pick.presence.stop.hint"), keys: ["create": .create, "options": .options]),
                           why: why, steps: steps,
                           warning: tone == .danger ? L10n.t("pick.presence.danger.status") : nil, clear: clear)
    }

    /// The oldest row fades when the strip is full: more came before it.
    package func faded(_ row: Int) -> Bool { row == 0 && steps.count == PickPresence.maxRows }

    /// Splits `template` at its `{name}` placeholders: a name in `keys` becomes that button; anything else stays text.
    package static func pieces(_ template: String, keys: [String: PickPadKey]) -> [Piece] {
        var out: [Piece] = []
        var text = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            text += rest[..<open]
            let after = rest[rest.index(after: open)...]
            guard let close = after.firstIndex(of: "}") else { break }
            let name = String(after[..<close])
            rest = after[after.index(after: close)...]
            guard let key = keys[name] else { text += "{\(name)}"; continue }
            if !text.isEmpty { out.append(.text(text)); text = "" }
            out.append(.key(key))
        }
        text += rest
        if !text.isEmpty { out.append(.text(text)) }
        return out
    }
}

/// How far one step of the strip has got.
package enum PickStepMark: String, Equatable, CaseIterable {
    case doing, asking, holding, done, skipped, failed

    package var sign: String {
        switch self {
        case .doing: return "►"
        case .asking: return "?"
        case .holding: return "‖"
        case .done: return "✓"
        case .skipped: return "–"
        case .failed: return "✗"
        }
    }

    /// The sign's colour on the strip's black, the same on every platform and in every theme.
    package var color: String {
        switch self {
        case .doing: return "#ffffff"
        case .asking, .holding: return "#ffd166"
        case .done: return "#8fd0ff"
        case .skipped: return "#b8b8b8"
        case .failed: return "#ff8080"
        }
    }
}

/// One row of the strip.
package struct PickStepRow: Equatable {
    package var mark: PickStepMark
    package var text: String
    /// How many times in a row this same step was done.
    package var count: Int

    package init(_ mark: PickStepMark, _ text: String, count: Int = 1) { self.mark = mark; self.text = text; self.count = count }

    /// `×3`; empty for once.
    package var times: String { count > 1 ? "×\(count)" : "" }
}

/// One Agent step as announced (N1 header): what is done to which element, which way what scrolls, or which app is
/// brought forward. The same facts the reply uses; the text being typed is kept only to keep it off the screen.
package enum PickStepFact: Equatable {
    case act(action: String, kind: String, label: String, text: String? = nil)
    case scroll(direction: String, area: String?)
    case activate(app: String)
    /// Key combinations by name; typed text and clipboard text are never shown in the header.
    case keys([String])
    case type
    case clipboard
    /// GO-6: a drag, from the source's name to the target's (or the offset, `+DX,DY`).
    case drag(from: String, to: String)
    /// `w` / `wait`: until an element by this name is on screen; nil: an element whose name is not known.
    case wait(name: String?)
}

/// A key combination as a person reads it: on a Mac `cmd+shift+z` → `⌘⇧Z`, `return` → `↩`; on Windows `Ctrl+Shift+Z`, `Enter`.
package enum PickKeyWords {
    package static let symbols: [String: String] = [
        "cmd": "⌘", "rightcmd": "⌘", "shift": "⇧", "rightshift": "⇧", "option": "⌥", "rightoption": "⌥", "ctrl": "⌃", "rightctrl": "⌃",
        "return": "↩", "tab": "⇥", "space": "␣", "delete": "⌫", "forwarddelete": "⌦", "escape": "⎋",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "pageup": "⇞", "pagedown": "⇟", "home": "↖", "end": "↘",
    ]

    package static let winNames: [String: String] = [
        "cmd": "Ctrl", "rightcmd": "Ctrl", "shift": "Shift", "rightshift": "Shift", "option": "Alt", "rightoption": "Alt", "ctrl": "Ctrl", "rightctrl": "Ctrl",
        "return": "Enter", "tab": "Tab", "space": "Space", "delete": "Backspace", "forwarddelete": "Delete", "escape": "Esc",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "pageup": "Page Up", "pagedown": "Page Down", "home": "Home", "end": "End",
    ]

    package static func shown(_ combo: String, on system: KeyCatalog.System = .current) -> String {
        var parts = combo.components(separatedBy: "+")
        if parts.count >= 2, parts.suffix(2).allSatisfy(\.isEmpty) { parts = parts.dropLast(2) + ["+"] }
        let names = system == .mac ? symbols : winNames
        return parts.map { names[$0] ?? $0.uppercased() }.joined(separator: system == .mac ? "" : "+")
    }
}

/// One step in words (N1): verb, kind and name, in the App's language; shortened in the middle to fit.
/// Never shows what was typed: a name that holds the typed text shows the mask in its place.
package enum PickStepLine {
    /// The widest line, and the widest element name or reason inside it (terminal columns: a CJK character is 2). The
    /// header wraps the line, so these only stop a runaway name from filling the screen.
    package static let maxColumns = 96
    package static let maxNameColumns = 48

    package static func of(_ fact: PickStepFact) -> String {
        let line: String
        switch fact {
        case let .act(action, kind, label, text):
            line = L10n.t(actKey(action), ["kind": kindWord(kind), "label": name(label, hiding: text), "action": action])
        case let .scroll(direction, area):
            let way = arrow(direction)
            line = area.map { L10n.t("pick.presence.step.scrollArea.status", ["area": name($0, hiding: nil), "arrow": way]) }
                ?? L10n.t("pick.presence.step.scroll.status", ["arrow": way])
        case let .activate(app):
            line = L10n.t("pick.presence.step.activate.status", ["app": name(app, hiding: nil)])
        case let .keys(combos):
            line = L10n.t("pick.presence.step.keys.status", ["keys": combos.map { PickKeyWords.shown($0) }.joined(separator: "  ")])
        case .type:
            line = L10n.t("pick.presence.step.type.status")
        case .clipboard:
            line = L10n.t("pick.presence.step.clipboard.status")
        case let .drag(from, to):
            line = L10n.t("pick.presence.step.drag.status", ["from": name(from, hiding: nil), "to": name(to, hiding: nil)])
        case let .wait(label):
            line = label.map { L10n.t("pick.presence.step.wait.status", ["label": name($0, hiding: nil)]) }
                ?? L10n.t("pick.presence.step.waitItem.status")
        }
        return CLIText.middleEllipsis(line, maxColumns: maxColumns)
    }

    /// While an action waits for the person to be still.
    package static var holding: String { L10n.t("pick.presence.hold.title") }

    /// A step that was not done: the step as it was announced (nil: it never got that far) and why, in a few words.
    package static func missed(_ step: String?, _ why: PickMiss) -> String {
        let reason = why.words
        guard let step else { return CLIText.middleEllipsis(reason, maxColumns: maxColumns) }
        let room = maxColumns - CLIText.width(reason) - 2
        return L10n.t("pick.presence.step.missed.status", ["step": CLIText.middleEllipsis(step, maxColumns: max(24, room)), "reason": reason])
    }

    private static func actKey(_ action: String) -> String {
        switch action {
        case "press": return "pick.presence.step.press.status"
        case "focus": return "pick.presence.step.focus.status"
        case "menu": return "pick.presence.step.menu.status"
        case "fill": return "pick.presence.step.fill.status"
        case "insert": return "pick.presence.step.insert.status"
        case "increment": return "pick.presence.step.increment.status"
        case "decrement": return "pick.presence.step.decrement.status"
        case "new-tab": return "pick.presence.step.newTab.status"
        default: return "pick.presence.step.other.status"
        }
    }

    private static func kindWord(_ kind: String) -> String {
        switch kind {
        case "link": return L10n.t("pick.presence.kind.link.label")
        case "button": return L10n.t("pick.presence.kind.button.label")
        case "input": return L10n.t("pick.presence.kind.input.label")
        case "select": return L10n.t("pick.presence.kind.select.label")
        case "toggle": return L10n.t("pick.presence.kind.toggle.label")
        case "other": return L10n.t("pick.presence.kind.other.label")
        default: return kind
        }
    }

    private static func arrow(_ direction: String) -> String {
        switch direction {
        case "up": return L10n.t("pick.presence.arrow.up.label")
        case "left": return L10n.t("pick.presence.arrow.left.label")
        case "right": return L10n.t("pick.presence.arrow.right.label")
        default: return L10n.t("pick.presence.arrow.down.label")
        }
    }

    /// The element's name, whitespace folded, the typed text masked (`PickMasking.mask`), shortened in the middle.
    fileprivate static func name(_ label: String, hiding typed: String?) -> String {
        var shown = fold(label)
        if let typed = typed.map(fold), !typed.isEmpty { shown = shown.replacingOccurrences(of: typed, with: PickMasking.mask) }
        return CLIText.middleEllipsis(PickFacts.name(shown), maxColumns: maxNameColumns)
    }

    package static func fold(_ raw: String) -> String {
        PickMasking.stripZeroWidth(raw).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Why a step was not done: the refusal's code, and the name it was about when the step never got as far as an
/// announcement. Said in the App's own short words, never the reply's: those are written for the Agent, in the
/// command line's language, and may quote what was to be typed.
package struct PickMiss: Equatable {
    package var code: String
    package var name: String?

    package init(_ code: String, name: String? = nil) { self.code = code; self.name = name }

    /// A `go` line that could not be read: `name` is its number.
    package static let badLine = "BAD_LINE"
    /// `fail TEXT`: `name` is the text the Agent wrote for it.
    package static let programFailed = "PROGRAM_FAILED"

    package var words: String {
        let named = name.map { ["name": PickStepLine.name($0, hiding: nil)] }
        switch code {
        case "TAKEOVER", "STOPPED_BY_PERSON": return L10n.t("pick.presence.miss.stopped.status")
        case "SCREEN_LOCKED": return L10n.t("pick.presence.miss.locked.status")
        case "DECLINED": return L10n.t("pick.presence.miss.declined.status")
        case "CHOSE_OTHER": return L10n.t("pick.presence.miss.choseOther.status")
        case "PERSON_BUSY": return L10n.t("pick.presence.miss.personBusy.status")
        case "CHANGED_BY_PERSON", "STALE_ELEMENT": return L10n.t("pick.presence.miss.changed.status")
        case "NOT_FOUND":
            return named.map { L10n.t("pick.presence.miss.notFound.status", $0) } ?? L10n.t("pick.presence.miss.notFoundItem.status")
        case "AMBIGUOUS_TARGET":
            return named.map { L10n.t("pick.presence.miss.ambiguous.status", $0) } ?? L10n.t("pick.presence.miss.ambiguousItem.status")
        case "TIMEOUT": return L10n.t("pick.presence.miss.timeout.status")
        case "CONTROLLER_STILL": return L10n.t("pick.presence.miss.still.status")
        case "CONTROLLER_AWAY": return L10n.t("pick.presence.miss.away.status")
        case "DISABLED", "UNSUPPORTED_ACTION", "NOT_SCROLLABLE": return L10n.t("pick.presence.miss.unsupported.status")
        case "NO_FOCUSED_INPUT": return L10n.t("pick.presence.miss.noField.status")
        case "NEEDS_WHY": return L10n.t("pick.presence.miss.noWhy.status")
        case "NOT_PICKABLE": return L10n.t("pick.presence.miss.unreadable.status")
        case "ACTIVATE_FAILED": return L10n.t("pick.presence.miss.activate.status")
        case "NO_PROGRESS": return L10n.t("pick.presence.miss.noProgress.status")
        case "NOT_MET": return L10n.t("pick.presence.miss.notMet.status")
        case "TIME_LIMIT", "TOO_MANY_ACTIONS", "RULE_LIMIT": return L10n.t("pick.presence.miss.limit.status")
        case Self.badLine: return L10n.t("pick.presence.miss.badLine.status", ["line": name ?? ""])
        case Self.programFailed where name != nil: return CLIText.middleEllipsis(PickStepLine.fold(name ?? ""), maxColumns: 64)
        default: return L10n.t("pick.presence.miss.other.status")
        }
    }
}

/// How one step ended. A single act's reply and a script's step both end this way, so the same outcome leaves the same
/// row (`PickPresence.stepEnded`).
package enum PickStepEnd: Equatable {
    /// Done; the act the reply names, when it names one (in `guide` the person may choose another of the candidates).
    case done(PickStepFact?)
    case skipped(PickMiss)
    case failed(PickMiss)

    package var missed: PickMiss? {
        switch self {
        case .done: return nil
        case .skipped(let miss), .failed(let miss): return miss
        }
    }

    /// A reply; nil: it leaves the strip as it is (`BUSY` never reached the screen; a run reported each step itself).
    package static func of(_ outcome: CLIPickOutcome) -> PickStepEnd? {
        switch outcome {
        case let .acted(_, el, action, text, _, _, _, _):
            return .done(.act(action: action, kind: el.kind, label: el.label, text: text))
        case .scrolled:
            return .done(nil)
        case let .sent(_, input, sent, _):
            // Keys stopped part way: the rest was not sent.
            if case .keys(let combos) = input, sent < combos.count { return .failed(PickMiss("CHANGED_BY_PERSON")) }
            return .done(nil)
        case .scrolledInterrupted(let report):
            return report.stopCode.map { .failed(PickMiss($0)) } ?? .done(nil)
        case let .refused(code, _, _, _):
            return code == "BUSY" ? nil : .failed(PickMiss(code))
        case .ran:
            return nil
        }
    }
}

/// How the edge glow shows. `idle`: the rest of the control session (between steps), a slow breath that never goes
/// out. `working`: a step the Agent does on its own (full-auto) is in progress: the same breath, a little brighter,
/// eased in and out (no beat: such a step lasts an instant). `acting`: a step waits for the person (confirm, guide):
/// the bubble's ask pulse, a call to act.
package enum PickControlLevel: Equatable { case idle, working, acting }

/// The glow's colour (N1). Red only where it is truly dangerous: the stillness guard is off and the Agent acts on its
/// own (`direct`) for the target. Everything else wears the callout bubble's colour (the person's highlight colour).
package enum PickGlowTone: Equatable {
    case healthy, danger

    /// The App's danger colour (`--failure`, `oklch(0.66 0.21 25)` in ui/src/styles.css).
    package static let dangerColor = "#f84b4b"

    /// `stillnessGuard`: the effective guard; `tier`: the effective tier for the target app or page.
    package static func of(stillnessGuard: Bool, tier: AgentTier) -> PickGlowTone {
        !stillnessGuard && tier == .direct ? .danger : .healthy
    }

    /// The colour to draw with; `healthy` is the bubble's (`highlightColor`, `appearance.web`).
    package func color(healthy: String) -> String { self == .danger ? Self.dangerColor : healthy }
}

/// The colour the edge glow is drawn in (N1). A glow is light added to the screen, so a dark accent glows weakly: the
/// bubble's default blue (#4b6bfb, relative luminance 0.19) read as barely there beside the danger red (#f84b4b, 0.25)
/// at the same opacity. An accent darker than the danger red is lifted toward white, which keeps its hue, until its
/// luminance matches the red's; a brighter accent (and the red itself) is drawn as it is.
package enum PickGlowColor {
    /// The luminance every glow reaches: the danger red's, whose glow reads well on the device.
    package static let reference = luminance(PickGlowTone.dangerColor) ?? 0.25

    /// The accent to draw the edge glow in, `#rrggbb`; an unreadable colour is returned unchanged.
    package static func edge(_ hex: String) -> String {
        guard let rgb = rgb(hex), relative(rgb) < reference else { return hex }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if relative(lifted(rgb, mid)) < reference { low = mid } else { high = mid }
        }
        return Self.hex(lifted(rgb, high))
    }

    /// The WCAG relative luminance (0 black – 1 white) of `#rrggbb`; nil when unreadable.
    package static func luminance(_ hex: String) -> Double? { rgb(hex).map(relative) }

    /// How strongly a glow of `hex` at shadow `opacity` reads on a dark screen: the light it adds.
    package static func strength(_ hex: String, opacity: Double) -> Double { (luminance(hex) ?? 0) * opacity }

    private static func rgb(_ hex: String) -> [Double]? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        var value: UInt64 = 0
        guard text.count == 6, text.allSatisfy(\.isHexDigit), Scanner(string: text).scanHexInt64(&value) else { return nil }
        return [value >> 16 & 0xff, value >> 8 & 0xff, value & 0xff].map { Double($0) / 255 }
    }

    private static func relative(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private static func lifted(_ rgb: [Double], _ t: Double) -> [Double] { rgb.map { $0 + (1 - $0) * t } }

    private static func hex(_ rgb: [Double]) -> String {
        "#" + rgb.map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }
}

/// One glow recipe for the callout bubble and the screen-edge glow (N1): a rim of the accent colour and the accent's
/// shadow (no offset) around the shape, which pulses by its blur radius and opacity while the rim lifts toward white.
/// The bubble draws `bubble`; the edge draws the same recipe scaled (`edge`). Drawn by ui/src/pick.
package struct PickGlowStyle: Equatable {
    /// The rim: `rim` points wide, the accent at `rimAlpha` at rest.
    package var rim: Double
    package var rimAlpha: Double
    /// The glow at rest: the accent shadow's blur radius (points) and opacity.
    package var radius: Double
    package var opacity: Double
    /// Nil: steady (Reduce Motion).
    package var pulse: Pulse?
    /// The whole glow's brightness (layer opacity, 0–1); changed by fading, never by restarting the pulse.
    package var gain = 1.0

    package init(rim: Double, rimAlpha: Double, radius: Double, opacity: Double, pulse: Pulse? = nil, gain: Double = 1) {
        self.rim = rim; self.rimAlpha = rimAlpha; self.radius = radius; self.opacity = opacity
        self.pulse = pulse; self.gain = gain
    }

    package struct Pulse: Equatable {
        /// Seconds per cycle; the keyframes repeat for ever.
        package var cycle: Double
        package var keyTimes: [Double]
        package var radii: [Double]
        package var opacities: [Double]
        /// How far toward white the rim brightens at each key: 0 is the rest colour, above 0 the accent at full
        /// strength blended toward white by that much.
        package var lift: [Double]

        /// The bubble's ask pulse: three beats in the first second, then a rest (1.5 s, phase-locked to the ask cue).
        package static let ask = Pulse(
            cycle: AgentPickCue.askPulseCycle,
            keyTimes: [0.0, 0.014, 0.065, 0.19, 0.222, 0.236, 0.287, 0.415, 0.444, 0.458, 0.520, 0.667, 1.0],
            radii: [12, 28, 18, 12, 12, 32, 20, 12, 12, 38, 22, 12, 12],
            opacities: [0.35, 0.88, 0.52, 0.35, 0.35, 0.92, 0.56, 0.35, 0.35, 1.00, 0.62, 0.35, 0.35],
            lift: [0, 0.55, 0, 0, 0, 0.55, 0, 0, 0, 1, 0.55, 0, 0])

        /// One slow breath: rest, a full breath in, rest. Deeper than the ask pulse's first beat (which read as a
        /// colour, not a breath, on the device): the shadow from `breathOpacity` to full strength, the blur from the
        /// ask's rest to past its highest beat, and the rim lifting part-way toward white (never white: no flash).
        package static func breath(_ seconds: Double) -> Pulse {
            Pulse(cycle: seconds, keyTimes: [0, 0.5, 1], radii: [ask.radii[0], breathRadius, ask.radii[0]],
                  opacities: [breathOpacity, 1, breathOpacity], lift: [0, breathLift, 0])
        }

        /// The breath's depth: its resting shadow opacity, its widest blur and how far the rim lifts at the top.
        package static let breathOpacity = 0.3
        package static let breathRadius = 34.0
        package static let breathLift = 0.4
    }

    /// The callout bubble while it asks.
    package static let bubble = PickGlowStyle(rim: 1.5, rimAlpha: 0.45, radius: 14, opacity: 0.42, pulse: .ask)

    /// The same recipe, `radius` times as wide, `opacity` times as strong (at most 1) and `rim` times as thick.
    package func scaled(radius k: Double, opacity o: Double = 1, rim r: Double = 1) -> PickGlowStyle {
        var out = self
        out.rim = rim * r
        out.radius = radius * k
        out.opacity = min(1, opacity * o)
        out.pulse = pulse.map { p in
            var q = p
            q.radii = p.radii.map { $0 * k }
            q.opacities = p.opacities.map { min(1, $0 * o) }
            return q
        }
        return out
    }

    /// Held at its pulse's brightest opacity, its width unchanged (Reduce Motion).
    package var steady: PickGlowStyle {
        var out = self
        if let pulse { out.opacity = pulse.opacities.max() ?? opacity }
        out.pulse = nil
        return out
    }

    /// The breath's brightness (the edge layer's opacity) between steps; 1 while a full-auto step runs.
    package static let idleGain = 0.85
    /// How long the brightness takes to change: half a breath, eased in and out.
    package static let gainFade = breathCycle / 2
    package static let breathCycle = 2.8

    /// The screen-edge glow at `level`: the bubble's glow turned inward from the screen's edge. Acting: the bubble's
    /// ask pulse, 4× as wide, the rim 3× as thick. Idle and working: one slow, deep breath (2.8 s, `Pulse.breath`),
    /// 2.5× as wide, the rim 2× as thick; the same animation for both, so it never restarts between them, only its
    /// `gain` differs (idle 0.85 of working). Reduce Motion: steady at the brightest opacity. The colour it is drawn
    /// in is `PickGlowColor.edge` of the accent.
    package static func edge(_ level: PickControlLevel, reduceMotion: Bool) -> PickGlowStyle {
        var style: PickGlowStyle
        switch level {
        case .acting: style = bubble.scaled(radius: 4, rim: 3)
        case .idle, .working:
            var calm = bubble
            calm.pulse = .breath(breathCycle)
            style = calm.scaled(radius: 2.5, rim: 2)
            style.gain = level == .idle ? idleGain : 1
        }
        return reduceMotion ? style.steady : style
    }

    /// The same look at full gain: two styles with equal `shape` share one animation (only the gain fades).
    package var shape: PickGlowStyle {
        var out = self
        out.gain = 1
        return out
    }
}

/// Why the Agent control session ended, as said in the log.
package enum PickSessionEnd: Equatable {
    case idle, takeover, cancelled, cleared

    /// The log line for the end (the idle timeout in whole seconds).
    package var log: String {
        switch self {
        case .idle: return L10n.t("pick.presence.log.sessionOff.idle.status", ["seconds": Int(PickPresence.idleTimeout)])
        case .takeover: return L10n.t("pick.presence.log.sessionOff.takeover.status")
        case .cancelled: return L10n.t("pick.presence.log.sessionOff.cancelled.status")
        case .cleared: return L10n.t("pick.presence.log.sessionOff.cleared.status")
        }
    }

    /// The reply codes that mean the person stopped the Agent: the session ends with the reply.
    package static func of(code: String) -> PickSessionEnd? { code == "TAKEOVER" ? .takeover : nil }
}

/// When the glows are on, and what the step strip says (pure). The control (`PickPresenceControl`) feeds it
/// what happens and draws what it returns.
///
/// - Edge glow (N1): the Agent control session. On with the Agent's first `dsctl pick` / `dsctl agent` call (or its
///   first announcement), on while calls keep coming; `working` while a full-auto step runs, `acting` (the ask pulse)
///   while a step waits for the person; off after `idleTimeout` with no call, or at once on takeover, `pick cancel`,
///   or `pick target clear` with nothing running.
/// - Step strip (GO-8): the Agent's latest steps and the `why` of the one in hand. A row opens at the announcement
///   (`▸`, or `?` while it asks), says so while it is held for the person (`‖`), and ends with the step (`✓ – ✗`): when
///   a single act is answered, when a script's step ends. The same step again right after it was done counts on that
///   row. All of it goes when the session ends.
/// - Target glow (N4): on while an app is bound with `pick target`; off when the binding is cleared or the app quits.
///   Bringing an app forward pulses its glow.
package struct PickPresence: Equatable {
    /// How long the session stays on with no Agent call before it ends.
    package static let idleTimeout = 30.0

    package enum Cue: Equatable { case controlOn, controlOff, targetOn, targetOff }
    package enum Change: Equatable {
        /// The edge glow at this level, with its header; nil: off.
        case edge(PickControlLevel?)
        case target(ProcessID?)
        case pulse(ProcessID)
    }
    package struct Step: Equatable {
        package var changes: [Change] = []
        package var cue: Cue?
        package init(changes: [Change] = [], cue: Cue? = nil) { self.changes = changes; self.cue = cue }
    }

    /// The session's level; nil: no session.
    package private(set) var session: PickControlLevel?
    package private(set) var target: ProcessID?
    /// The Agent's next action waits for the person to be still: the glow calms to `idle` and the strip says so.
    package private(set) var held = false
    /// The step in progress waits for the person's answer (confirm, guide): the glow pulses.
    package private(set) var asking = false
    /// How many rows the strip shows.
    package static let maxRows = 4
    /// The `why` of the latest announcement; nil when it had none.
    package private(set) var why: String?
    /// What the strip keeps clear of, from the latest announcement.
    package private(set) var clear = PickStripClear()
    /// The steps that ended, oldest first.
    private var past: [PickStepRow] = []
    /// The step announced and not ended yet. The token tells a redraw of the same announcement from the next step.
    private var open: Open?
    private struct Open: Equatable { var token: Int?, text: String }
    /// Its answer was given (or it asks nothing).
    private var answered = true

    package init() {}

    package var controlling: Bool { session != nil }

    /// The strip's rows, oldest first.
    package var rows: [PickStepRow] {
        if held { return (past + [PickStepRow(.holding, PickStepLine.holding)]).suffix(Self.maxRows) }
        guard let open else { return past }
        return placed(open.text, answered ? .doing : .asking)
    }

    /// The rows with `text` as the newest: counted on the last one when that is the same step, done. Only the words
    /// are compared.
    private func placed(_ text: String, _ mark: PickStepMark) -> [PickStepRow] {
        if let last = past.last, last.mark == .done, last.text == text {
            return past.dropLast() + [PickStepRow(mark, text, count: last.count + 1)]
        }
        return (past + [PickStepRow(mark, text)]).suffix(Self.maxRows)
    }

    /// An Agent call arrived; `busy`: a step is already in progress.
    package mutating func called(busy: Bool) -> Step {
        guard session == nil else { return Step() }
        session = busy ? .working : .idle
        return Step(changes: [.edge(session)], cue: .controlOn)
    }

    /// An announcement about `pid`; `bringsForward`: it is the bring-forward of `ensureFrontmost`. A step is being
    /// performed (the session starts here when no call started it): `asks`, it waits for the person's answer and the
    /// glow pulses; otherwise it is done at once and the glow only brightens. `step` goes on the strip, with `why`; the
    /// same `token` again is a redraw of it. `boxes`: where on the screen it happens.
    package mutating func announced(pid: ProcessID, bringsForward: Bool, asks: Bool = false, step fact: PickStepFact? = nil,
                                    why: String? = nil, token: Int? = nil, boxes: [CGRect] = []) -> Step {
        var step = Step()
        if session == nil { step.cue = .controlOn }
        let before = (session, rows, self.why, clear)
        asking = asks
        session = asks ? .acting : .working
        if let fact {
            let redraw = token != nil && open?.token == token
            // A step starts only after the one before it went well: that one is done, should nobody have said so.
            if !redraw, let open { past = placed(open.text, .done) }
            open = Open(token: token, text: PickStepLine.of(fact))
            answered = !asks
            self.why = Self.cleaned(why)
            if !redraw || clear.boxes != boxes { clear = PickStripClear(serial: clear.serial + 1, boxes: boxes) }
        }
        if before != (session, rows, self.why, clear) { step.changes.append(.edge(session)) }
        if bringsForward { step.changes.append(.pulse(pid)) }
        return step
    }

    private static func cleaned(_ why: String?) -> String? {
        why.map(PickStepLine.fold).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The step in hand ended. One that never got as far as an announcement leaves a row only when it was not done, and
    /// brings its own `why` with it.
    package mutating func stepEnded(_ end: PickStepEnd, why: String? = nil) -> Step {
        guard let session else { return Step() }
        let before = (rows, self.why)
        if open == nil, end.missed != nil { self.why = Self.cleaned(why) }
        switch end {
        case .done(let fact):
            if let open { past = placed(fact.map(PickStepLine.of) ?? open.text, .done) }
        case .skipped(let miss):
            past = (past + [PickStepRow(.skipped, PickStepLine.missed(open?.text, miss))]).suffix(Self.maxRows)
        case .failed(let miss):
            past = (past + [PickStepRow(.failed, PickStepLine.missed(open?.text, miss))]).suffix(Self.maxRows)
        }
        open = nil
        return before == (rows, self.why) ? Step() : Step(changes: [.edge(session)])
    }

    /// The person let the step go on: its row no longer asks.
    package mutating func approved() -> Step {
        guard let session, open != nil, !answered else { return Step() }
        answered = true
        return Step(changes: [.edge(session)])
    }

    /// Whether a step is in progress changed; only moves the level of a running session (not while it is held).
    package mutating func busy(_ busy: Bool) -> Step {
        if !busy { asking = false }
        let level: PickControlLevel = busy ? (asking ? .acting : .working) : .idle
        guard let session, session != level, !held else { return Step() }
        self.session = level
        return Step(changes: [.edge(level)])
    }

    /// A held action starts (`true`) or ends waiting for the person. A hold comes after any answer the person gave,
    /// so the step no longer asks. The edge is redrawn with its header either way.
    package mutating func holding(_ on: Bool) -> Step {
        guard session != nil, held != on else { return Step() }
        held = on
        asking = false
        answered = true
        session = on ? .idle : .working
        return Step(changes: [.edge(session)])
    }

    /// The session ends (idle timeout, takeover, cancel, target cleared): the strip goes with the glow.
    package mutating func ended() -> Step {
        guard session != nil else { return Step() }
        session = nil
        held = false
        asking = false
        past = []
        open = nil
        why = nil
        clear.boxes = []
        return Step(changes: [.edge(nil)], cue: .controlOff)
    }

    /// `pick target <app>` (a pid) or `pick target clear` (nil).
    package mutating func bind(_ pid: ProcessID?) -> Step {
        guard pid != target else { return Step() }
        target = pid
        return Step(changes: [.target(pid)], cue: pid == nil ? .targetOff : .targetOn)
    }

    /// An app quit; the target's glow goes out with it.
    package mutating func appQuit(_ pid: ProcessID) -> Step {
        guard pid == target else { return Step() }
        target = nil
        return Step(changes: [.target(nil)], cue: .targetOff)
    }
}
