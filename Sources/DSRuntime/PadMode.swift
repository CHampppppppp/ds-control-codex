// PadMode.swift — TSK-PAD-NATIVE: the controller drives the app's own interface ("界面模式", PADUI-DESIGN spec §4, §7).
//
// While the main window is in front (or the memo panel's page says it can be driven), the sticks stop moving the
// mouse and the controller's presses become logical navigation keys for the page: `padMode`, `pad`, `padScroll`.
// The swap of ✕ / ○, the L1 / R1 hold test, repeats and stick thresholds are all done here, so the page only ever
// sees `confirm` / `back` and never needs to know which physical button that was.
//
// Which button does what comes from the active Profile: while the mode is on, that is DS Control's own Profile
// (`Configuration.selfApp`, maintainer 2026-11-23), whose interface keys land here; everything it leaves unset
// follows Global through the engine behind, like any app's Profile, and the global gestures stay there (long-press
// PS, R3+R2, L3+L2, long R1 app switcher, long L1 layer). See `InputCoordinator.receive`. Pure: time comes from the caller.
import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Where the interface mode is, for `padMode.surface`. AIDA's window is never `InputCoordinator.pad`: it gets its few keys
/// from `AidaKeys`, with the user's own mappings on for the rest.
package enum PadSurface: String { case window, memoPanel, aida }

// AC-CORE: `PadKey` (spec §7.1's `pad.key`) is in the configuration library (`PadInput.swift`); a binding names it.

/// A left stick read as four directions: a push past 0.6 counts once, then repeats; back within 0.35 to count anew.
/// The same numbers as the web selection layer (`WebLayer`), used by the interface mode.
package struct StickSteps {
    package init() {}
    private var held: (direction: WebLayer.Direction, since: Double, last: Double)?
    private var needsCentre = false
    /// Pushed when this starts (entering the mode): wait for the stick to come back first.
    package mutating func reset(_ x: Float, _ y: Float) { held = nil; needsCentre = hypot(x, y) > WebLayer.stickRecentre }
    package var pushed: Bool { held != nil }
    /// One step (repeat false), a repeat (true), or nothing.
    package mutating func step(_ x: Float, _ y: Float, at now: Double) -> (WebLayer.Direction, Bool)? {
        let length = hypot(x, y)
        if length < WebLayer.stickRecentre { needsCentre = false; held = nil; return nil }
        guard !needsCentre, length >= WebLayer.stickPush, let direction = WebLayer.direction(x: x, y: y) else { return nil }
        if let current = held, current.direction == direction {
            guard now - current.since >= WebLayer.repeatDelay, now - current.last >= WebLayer.stickInterval else { return nil }
            held?.last = now; return (direction, true)
        }
        held = (direction, now, now); return (direction, false)
    }
}

package struct PadTranslator {
    package init() {}
    package struct Event: Equatable {
        package var key: PadKey, repeats: Bool
        package init(key: PadKey, repeats: Bool) { self.key = key; self.repeats = repeats }
    }
    package struct Output: Equatable {
        package var events: [Event] = []
        package var scroll: (dx: Double, dy: Double)?
        package static func == (a: Output, b: Output) -> Bool { a.events == b.events && a.scroll?.dx == b.scroll?.dx && a.scroll?.dy == b.scroll?.dy }
    }
    /// What the active Profile puts on the controller: interface keys by button, the triggers, the sticks.
    /// DS Control's own Profile sets these (`Configuration.selfDefaults`); any other Profile sets none.
    package struct Map: Equatable {
        package var buttons: [DesktopInput.Button: PadKey] = [:]
        package var l2: PadKey?, r2: PadKey?
        package var stick = false, scroll = false
        package init(buttons: [DesktopInput.Button: PadKey] = [:], l2: PadKey? = nil, r2: PadKey? = nil, stick: Bool = false, scroll: Bool = false) {
            self.buttons = buttons; self.l2 = l2; self.r2 = r2; self.stick = stick; self.scroll = scroll
        }
        package init(_ configuration: Configuration) {
            for button in DesktopInput.Button.allCases {
                if let key = configuration.base[DesktopInput.Engine.slot(button)]?.padKey { buttons[button] = key }
            }
            l2 = configuration.base["l2"]?.padKey; r2 = configuration.base["r2"]?.padKey
            stick = configuration.base["leftStick"] == .pad_move; scroll = configuration.base["rightStick"] == .pad_scroll
        }
        /// DS Control's own Profile as shipped.
        package static let shipped = Map(Configuration.builtIn.selfDefaults)
    }
    /// L1 / R1 held this long belong to the global gestures (long R1 switcher, long L1 layer): no key.
    package static let shoulderHold = 0.25
    /// L2 / R2 pulled past this starts a press; let go under `WebLayer.triggerRest` within `shoulderHold` to count.
    package static let triggerPull: Float = 0.5
    /// B7 (issue #23): after both triggers were pulled together (the wheel, the Lab's zero gravity), neither starts a
    /// press of its own until it has come back to rest, and none starts within this long of the chord: two triggers
    /// are never let go at exactly the same moment, and the late one must not read as a quick pull of its own.
    package static let chordGrace = 0.25
    /// M2: with the drawer on R2 (`r2Drawer`), R2 sends its key the moment it is pulled this far, not on a quick release;
    /// let go before that and nothing opens (the drawer slides back).
    package static let drawerPull: Float = 0.9
    private static let shoulders: [DesktopInput.Button] = [.l1, .r1]

    package var swapConfirm = false
    /// CFG-INPUT: `parameters.padShoulderHold` (per app); `shoulderHold` is its default.
    package var shoulderTime = PadTranslator.shoulderHold
    package var map = Map.shipped
    /// The page reads both sticks itself (the Lab's 3D view): no steps, no scroll.
    package var sticksClaimed = false
    /// M2: the page put the drawer on R2 (`padTrigger`): a full pull is the press, however long it takes.
    package var r2Drawer = false
    private var previous: Set<DesktopInput.Button> = []
    /// Held when the mode began (or a shoulder took over): silent until let go.
    private var hidden: Set<DesktopInput.Button> = []
    private var shoulder: (button: DesktopInput.Button, since: Double, spent: Bool)?
    private var padHeld: (button: DesktopInput.Button, since: Double, last: Double)?
    private var stick = StickSteps()
    /// L2 / R2 (spec v2): a quick pull and let go is its key; held longer, or with anything else pressed or pulled
    /// meanwhile, it belongs to the global gestures (L2+R2 wheel, L3+L2, R3+R2) and sends nothing.
    private enum Trigger { case l2, r2 }
    private var trigger: (side: Trigger, since: Double, spent: Bool)?
    private var armed = (l2: false, r2: false)
    /// When both triggers were last pulled together (B7).
    private var chordAt = -Double.infinity
    private var scrollPending = (x: 0.0, y: 0.0), scrollSent = 0.0, lastTime: Double?

    /// Entering the interface mode: whatever is held now counts as already let go (spec §4.1).
    package mutating func begin(_ raw: DesktopInput.Snapshot, at now: Double) {
        previous = raw.actualButtons; hidden = raw.actualButtons
        shoulder = nil; padHeld = nil; stick.reset(raw.leftX, raw.leftY)
        trigger = nil; armed = (raw.l2 < WebLayer.triggerRest, raw.actualR2 < WebLayer.triggerRest); chordAt = -.infinity
        scrollPending = (0, 0); scrollSent = now; lastTime = now
    }

    private func key(_ button: DesktopInput.Button) -> PadKey? {
        guard let key = map.buttons[button] else { return nil }
        guard swapConfirm else { return key }
        return key == .confirm ? .back : key == .back ? .confirm : key
    }
    private static func direction(_ key: PadKey) -> Bool { [.up, .down, .left, .right].contains(key) }

    /// `handedOver`: the engine owns the controller for a global gesture right now (app switcher, L1 layer,
    /// desktop control off); nothing is sent and what is held stays silent until let go.
    package mutating func receive(_ raw: DesktopInput.Snapshot, at now: Double, handedOver: Bool = false) -> Output {
        defer { previous = raw.actualButtons; lastTime = now }
        var out = Output()
        let held = raw.actualButtons
        hidden.formIntersection(held)
        let pressed = held.subtracting(previous).subtracting(hidden)
        if handedOver {
            hidden.formUnion(held); shoulder = nil; padHeld = nil; stick.reset(raw.leftX, raw.leftY)
            trigger = nil; armed = (false, false); scrollPending = (0, 0)
            return out
        }
        triggers(raw, pressed: pressed, at: now, into: &out)

        // L1 / R1 with a key: sent on release, only for a short press with nothing else pressed meanwhile.
        if let current = shoulder {
            if !held.contains(current.button) {
                shoulder = nil
                if !current.spent, now - current.since < shoulderTime, let key = key(current.button) {
                    out.events.append(Event(key: key, repeats: false))
                }
            } else {
                if now - current.since >= shoulderTime || !pressed.isEmpty { shoulder?.spent = true }
                if shoulder?.spent == true { hidden.formUnion(held.subtracting([current.button])) }
                padHeld = nil; stick.reset(raw.leftX, raw.leftY)
                return out   // while a shoulder is down, the other keys belong to its chord
            }
        }
        if let first = Self.shoulders.first(where: { pressed.contains($0) && key($0) != nil }) {
            shoulder = (first, now, pressed.count > 1)
            padHeld = nil
            return out
        }

        // Every other button with a key: once on the press; a direction repeats while held.
        var stepped = false
        for button in DesktopInput.Button.allCases where pressed.contains(button) && !Self.shoulders.contains(button) {
            guard let key = key(button) else { continue }
            out.events.append(Event(key: key, repeats: false))
            if Self.direction(key) { padHeld = (button, now, now); stepped = true }
        }
        if !stepped, let current = padHeld {
            if !held.contains(current.button) { padHeld = nil }
            else if now - current.since >= WebLayer.repeatDelay, now - current.last >= WebLayer.padInterval, let key = key(current.button) {
                padHeld?.last = now; out.events.append(Event(key: key, repeats: true))
            }
        }
        // Left stick: the same steps; skipped while a direction button is held, so one direction never counts twice.
        if map.stick, !sticksClaimed, let (direction, repeats) = stick.step(raw.leftX, raw.leftY, at: now), padHeld == nil {
            out.events.append(Event(key: Self.key(direction), repeats: repeats))
        }
        // Right stick: pixels, speed with the square of the push, at most 60 a second.
        guard map.scroll, !sticksClaimed else { scrollPending = (0, 0); return out }
        let dt = min(max(0, now - (lastTime ?? now)), 0.1)
        scrollPending.x += WebLayer.speed(raw.rightX) * dt
        scrollPending.y += -WebLayer.speed(raw.rightY) * dt   // stick up (+) scrolls the page up (−y)
        if now - scrollSent >= WebLayer.scrollInterval, abs(scrollPending.x) >= 1 || abs(scrollPending.y) >= 1 {
            let x = scrollPending.x.rounded(.towardZero), y = scrollPending.y.rounded(.towardZero)
            out.scroll = (x, y)
            scrollPending = (scrollPending.x - x, scrollPending.y - y); scrollSent = now
        }
        if WebLayer.speed(raw.rightX) == 0, WebLayer.speed(raw.rightY) == 0 { scrollPending = (0, 0) }
        return out
    }

    private mutating func triggers(_ raw: DesktopInput.Snapshot, pressed: Set<DesktopInput.Button>, at now: Double, into out: inout Output) {
        let l2 = raw.l2IsVoice || map.l2 == nil ? 0 : raw.l2, r2 = raw.r2IsVoice || map.r2 == nil ? 0 : raw.actualR2
        let sticks = raw.actualButtons.contains(.l3) || raw.actualR3 == true
        // B7: both pulled is a chord; each must come back to rest before it can be a press again.
        if l2 >= Self.triggerPull && r2 >= Self.triggerPull { chordAt = now; armed = (false, false) }
        if let current = trigger {
            let (mine, other) = current.side == .l2 ? (l2, r2) : (r2, l2)
            let drawer = current.side == .r2 && r2Drawer
            if drawer, !current.spent, mine >= Self.drawerPull, let key = map.r2 {
                trigger?.spent = true
                out.events.append(Event(key: key, repeats: false))
            } else if mine < WebLayer.triggerRest {
                trigger = nil
                if !current.spent, !drawer, now - current.since < shoulderTime, let key = current.side == .l2 ? map.l2 : map.r2 {
                    out.events.append(Event(key: key, repeats: false))
                }
            } else if (!drawer && now - current.since >= shoulderTime) || other >= Self.triggerPull || !pressed.isEmpty || sticks {
                trigger?.spent = true
            }
        }
        if l2 < WebLayer.triggerRest { armed.l2 = true }
        if r2 < WebLayer.triggerRest { armed.r2 = true }
        guard trigger == nil else { return }
        let side: Trigger? = armed.l2 && l2 >= Self.triggerPull ? .l2 : armed.r2 && r2 >= Self.triggerPull ? .r2 : nil
        guard let side else { return }
        if side == .l2 { armed.l2 = false } else { armed.r2 = false }
        let both = raw.l2 >= Self.triggerPull && raw.actualR2 >= Self.triggerPull
        let afterChord = now - chordAt < Self.chordGrace
        trigger = (side, now, both || afterChord || sticks || raw.actualButtons.contains(.l1) || raw.actualButtons.contains(.r1))
    }

    package static func key(_ direction: WebLayer.Direction) -> PadKey {
        switch direction { case .up: return .up; case .down: return .down; case .left: return .left; case .right: return .right }
    }
}

/// A button a page may take for itself (`padClaim`) while the interface mode is on: the keys page's □ switches its layer
/// (单按 / 按住 L1 / 长按). Unclaimed, □ does what DS Control's Profile and Global say (Shift-Return), as before.
package enum PadClaim: String, CaseIterable {
    case square
    package var button: DesktopInput.Button { switch self { case .square: return .square } }
}

/// Spec §7.1: what goes to the page, as the bridge's `{ version, type, payload }`.
package enum PadMessage: Equatable {
    case mode(active: Bool, surface: PadSurface, swapConfirm: Bool)
    case key(PadTranslator.Event)
    case scroll(dx: Double, dy: Double)
    /// A claimed button was pressed (once per press, never repeated).
    case button(PadClaim)
    package var type: String {
        switch self { case .mode: return "padMode"; case .key: return "pad"; case .scroll: return "padScroll"; case .button: return "padButton" }
    }
    package var payload: [String: Any] {
        switch self {
        case .mode(let active, let surface, let swap): return ["active": active, "surface": surface.rawValue, "swapConfirm": swap]
        case .key(let event): return ["key": event.key.rawValue, "repeat": event.repeats]
        case .scroll(let dx, let dy): return ["dx": dx, "dy": dy]
        case .button(let button): return ["button": button.rawValue]
        }
    }
    package var object: [String: Any] { ["version": 1, "type": type, "payload": payload] }
}
