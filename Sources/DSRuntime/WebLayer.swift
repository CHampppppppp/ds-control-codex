import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// TSK-VIMIUM R3/R4: the web selection layer. Double-tap L1 (nothing else held) with Chrome in front and the
/// extension connected: the page's links, buttons and fields get markers, and the controller picks among them.
/// Thumbs stay free and L2 keeps its slow-cursor job (maintainer, 2026-11-20); L1+R1 is REMIND's. Only while a
/// Chrome-family browser is in front is a lone L1 tap held back (up to `tapTime` + `doubleWindow`) to see whether a
/// second one follows; a held L1, or L1 with anything else, goes through at once. Elsewhere nothing is delayed.
/// Pure: time comes from the caller. Sits in front of the skill wheel; while open, nothing behind it sees the
/// controller, and whatever is still held when it closes stays hidden until it is let go.
package struct WebLayer {
    package init() {}
    package enum Direction: String, CaseIterable { case up, down, left, right }
    package enum Command: Equatable {
        case open, close
        case move(Direction)
        case activate(newTab: Bool)
        case scroll(dx: Double, dy: Double)
        case tab(Int)       // -1 the tab on the left, +1 on the right
        case back
        /// PICK-PAD: in another app, □ opens the selected element's context menu, and △ sends Esc.
        case menu, escape
    }
    /// Why the layer did not open. `notPickable` (neither a browser nor an app with a window to read) also means: do
    /// not hold the shoulders back at all.
    package enum Refusal: Equatable { case notPickable, notConnected }
    /// PICK-PAD: what the open layer is picking in. `web`: the page, through the extension (unchanged). `app`: another
    /// app's window, through AX — □ the context menu, △ Esc, no tabs. `menu`: that context menu — ○ / △ close only
    /// the menu.
    package enum Surface: Equatable { case web, app, menu }
    package var surface = Surface.web
    package struct Result {
        package var input: DesktopInput.Snapshot
        package var commands: [Command] = []
        package var refused: Refusal?
    }

    /// Reserved in `Bindings`: no combo may claim a double L1.
    package static let summon = Bindings.Trigger(.double, ["l1"])
    /// A press longer than this is a hold (the L1 layer's own threshold); the second tap must start within
    /// `doubleWindow` of the first release (the same window as configurable double-taps).
    package static let tapTime = 0.25, doubleWindow = TriggerStage.doubleWindow
    /// CFG-INPUT (design 4.2): the decision times, from `parameters` (per app); the statics are their defaults.
    package struct Timing: Equatable {
        package var tapTime = WebLayer.tapTime, doubleWindow = WebLayer.doubleWindow, chordWindow = WebLayer.chordWindow
        package var repeatDelay = WebLayer.repeatDelay, padInterval = WebLayer.padInterval, stickInterval = WebLayer.stickInterval
    }
    package var timing = Timing()
    /// CFG-INPUT: L1 twice summons the layer only while that built-in gesture is bound (`input.gestures`).
    package var doubleL1 = true
    /// While open: L1 then R1 (or the reverse) this close together closes the layer instead of switching tabs.
    package static let chordWindow = 0.08
    package static let repeatDelay = 0.35, padInterval = 0.11, stickInterval = 0.15
    package static let stickPush: Float = 0.6, stickRecentre: Float = 0.35, triggerRest: Float = 0.2
    package static let scrollDead: Float = 0.15, scrollSpeed = 2400.0, scrollInterval = 1.0 / 60

    package private(set) var isOpen = false
    /// TSK-PAD-NATIVE (spec §4.5): ✕ closes and ○ clicks.
    package var swapConfirm = false
    /// Closed: where a held-back L1 tap stands.
    private enum Tap: Equatable {
        case idle
        case pressed(Double)        // L1 down alone, hidden
        case gap(Double)            // let go quickly: waiting for the second press, still hidden
        case replayUp               // no second press: the tap was shown late, down for one sample; now up
    }
    private var tap = Tap.idle
    /// While open: a shoulder went down; on release it switches tabs, unless the other one joined (that closes).
    private enum Shoulder: Equatable { case idle, opening, down(DesktopInput.Button, Double) }
    private var shoulder = Shoulder.idle
    private var previous: Set<DesktopInput.Button> = []
    private var padHeld: (direction: Direction, since: Double, last: Double)?
    private var stickHeld: (direction: Direction, since: Double, last: Double)?
    private var stickNeedsCentre = false
    private var scrollPending = (x: 0.0, y: 0.0), scrollSent = 0.0, lastTime: Double?
    /// After closing: what stays hidden from behind until let go.
    private var hiddenButtons: Set<DesktopInput.Button> = []
    private var hidden = (l2: false, r2: false, left: false, right: false)

    package var atRest: Bool { !isOpen && tap == .idle }

    package mutating func receive(_ raw: DesktopInput.Snapshot, at now: Double, availability: () -> Refusal?) -> Result {
        defer { previous = raw.actualButtons; lastTime = now }
        var result = Result(input: raw)
        let pressed = raw.actualButtons.subtracting(previous)

        if !isOpen {
            switch tap {
            case .replayUp:
                tap = .idle
                result.input.buttons = []   // what was pressed meanwhile shows on the next sample, as a fresh press
                if result.input.physicalButtons != nil { result.input.physicalButtons = [] }
                return finish(result, raw)
            case .pressed(let since):
                if raw.actualButtons == [.l1], quiet(raw), now - since < timing.tapTime { return hideL1(result, raw) }
                tap = .idle
                if !raw.actualButtons.contains(.l1) {   // a quick tap: wait for a second one
                    tap = .gap(now)
                    return finish(result, raw)
                }
                return finish(result, raw)   // a hold, or L1 with something else: behind sees it from now
            case .gap(let since):
                if raw.actualButtons == [.l1], pressed.contains(.l1), quiet(raw), now - since <= timing.doubleWindow {
                    tap = .idle
                    if let refusal = availability() { result.refused = refusal; hiddenButtons = [.l1] }
                    else { open(raw, at: now); result.commands.append(.open) }
                    return finish(result, raw)
                }
                if raw.actualButtons.isEmpty, quiet(raw), now - since <= timing.doubleWindow { return finish(result, raw) }
                // Too late, or something else came: the first tap was a plain tap after all.
                tap = .replayUp
                result.input.buttons = [.l1]
                if result.input.physicalButtons != nil { result.input.physicalButtons = [.l1] }
                return finish(result, raw)
            case .idle:
                if doubleL1, pressed == [.l1], raw.actualButtons == [.l1], quiet(raw), availability() != .notPickable {
                    tap = .pressed(now)
                    return hideL1(result, raw)
                }
                return finish(result, raw)
            }
        }

        if raw.actualR3 == true || pressed.contains(.home) {
            // R3 (the R3+R2 lock) and PS (long-press summons the app) leave the layer and keep this press.
            result.commands += close(raw, hide: false)
        } else if pressed.contains(swapConfirm ? .cross : .circle) {
            result.commands += surface == .menu ? [.escape] : close(raw)
        } else if pressed.contains(swapConfirm ? .circle : .cross) {
            result.commands += [.activate(newTab: false)] + close(raw)
        } else if pressed.contains(.triangle) {
            switch surface {
            case .web: result.commands += [.back] + close(raw)
            case .app: result.commands += [.escape] + close(raw)
            case .menu: result.commands += [.escape]
            }
        } else if let chord = shoulders(raw, pressed: pressed, at: now) {
            // Outside the browser there are no tabs: L1 / R1 alone do nothing; both together still close.
            result.commands += surface == .web ? chord : chord.filter { if case .tab = $0 { return false }; return true }
        } else {
            if pressed.contains(.square) { result.commands.append(surface == .web ? .activate(newTab: true) : .menu) }
            result.commands += steer(raw, at: now)
        }
        return finish(result, raw)
    }

    /// CFG-INPUT: another gesture bound to `system_webHints` (a hold of a group) opens the layer from here. What is
    /// held right now stays hidden from behind until let go, as when the layer closes.
    package mutating func summon(_ raw: DesktopInput.Snapshot, at now: Double, availability: () -> Refusal?) -> Result {
        var result = Result(input: raw)
        guard !isOpen else { return result }
        tap = .idle
        if let refusal = availability() { result.refused = refusal; return result }
        open(raw, at: now); result.commands.append(.open)
        hiddenButtons = raw.actualButtons
        hidden = (raw.l2 >= Self.triggerRest, raw.actualR2 >= Self.triggerRest,
                  hypot(raw.leftX, raw.leftY) > Self.stickRecentre, hypot(raw.rightX, raw.rightY) > Self.scrollDead)
        stickNeedsCentre = true
        previous = raw.actualButtons; lastTime = now
        return finish(result, raw)
    }

    /// Lock, a menu, recording, a disconnect, the browser leaving the front: the layer closes; nothing else happens.
    /// A held-back L1 is given back as it is (held: from now on); a tap still waiting for its second is dropped.
    package mutating func cancel(_ raw: DesktopInput.Snapshot) -> [Command] {
        tap = .idle
        return isOpen ? close(raw) : []
    }

    // MARK: -

    private mutating func hideL1(_ result: Result, _ raw: DesktopInput.Snapshot) -> Result {
        var result = result
        result.input.buttons.remove(.l1)
        result.input.physicalButtons?.remove(.l1)
        return finish(result, raw)
    }

    /// Neither trigger pulled and R3 up: the tap is L1 alone.
    private func quiet(_ raw: DesktopInput.Snapshot) -> Bool {
        raw.l2 < Self.triggerRest && raw.actualR2 < Self.triggerRest && raw.actualR3 != true
    }

    /// While open, L1 / R1 switch tabs on release; both together close the layer.
    private mutating func shoulders(_ raw: DesktopInput.Snapshot, pressed: Set<DesktopInput.Button>, at now: Double) -> [Command]? {
        let held = raw.actualButtons
        switch shoulder {
        case .opening:
            if !held.contains(.l1), !held.contains(.r1) { shoulder = .idle }
            return nil
        case .down(let button, let since):
            let other: DesktopInput.Button = button == .l1 ? .r1 : .l1
            if pressed.contains(other), now - since <= timing.chordWindow { shoulder = .idle; return close(raw) }
            if !held.contains(button) { shoulder = .idle; return [.tab(button == .l1 ? -1 : 1)] }
            return nil
        case .idle:
            if pressed.contains(.l1), pressed.contains(.r1) { shoulder = .idle; return close(raw) }
            if let first = [DesktopInput.Button.l1, .r1].first(where: { pressed.contains($0) }) { shoulder = .down(first, now); return [] }
            return nil
        }
    }

    private mutating func open(_ raw: DesktopInput.Snapshot, at now: Double) {
        isOpen = true
        padHeld = nil; stickHeld = nil; scrollPending = (0, 0); scrollSent = now
        stickNeedsCentre = hypot(raw.leftX, raw.leftY) > Self.stickRecentre
        shoulder = .opening   // the second L1 press that opened it: letting go of it switches no tab
    }

    private mutating func close(_ raw: DesktopInput.Snapshot, hide: Bool = true) -> [Command] {
        isOpen = false; padHeld = nil; stickHeld = nil; shoulder = .idle
        if hide {
            hiddenButtons = raw.actualButtons
            hidden = (raw.l2 >= Self.triggerRest, raw.actualR2 >= Self.triggerRest,
                      hypot(raw.leftX, raw.leftY) > Self.stickRecentre, hypot(raw.rightX, raw.rightY) > Self.scrollDead)
        }
        return [.close]
    }

    private mutating func steer(_ raw: DesktopInput.Snapshot, at now: Double) -> [Command] {
        var commands: [Command] = []
        // D-pad: one step on the press, then repeats while held.
        let pads: [(DesktopInput.Button, Direction)] = [(.up, .up), (.down, .down), (.left, .left), (.right, .right)]
        if let (_, direction) = pads.first(where: { raw.actualButtons.contains($0.0) && !previous.contains($0.0) }) {
            padHeld = (direction, now, now); commands.append(.move(direction))
        } else if let held = padHeld {
            let button = pads.first { $0.1 == held.direction }!.0
            if !raw.actualButtons.contains(button) { padHeld = nil }
            else if now - held.since >= timing.repeatDelay, now - held.last >= timing.padInterval {
                padHeld?.last = now; commands.append(.move(held.direction))
            }
        }
        // Left stick: a push past 0.6 with one direction ahead of the other; back under 0.35 to count again.
        let length = hypot(raw.leftX, raw.leftY)
        if length < Self.stickRecentre { stickNeedsCentre = false; stickHeld = nil }
        if !stickNeedsCentre, length >= Self.stickPush, let direction = Self.direction(x: raw.leftX, y: raw.leftY) {
            if let held = stickHeld, held.direction == direction {
                if now - held.since >= timing.repeatDelay, now - held.last >= timing.stickInterval {
                    stickHeld?.last = now; commands.append(.move(direction))
                }
            } else { stickHeld = (direction, now, now); commands.append(.move(direction)) }
        }
        // Right stick: speed grows with the square of the push; sent at most 60 times a second.
        let dt = min(max(0, now - (lastTime ?? now)), 0.1)
        scrollPending.x += Self.speed(raw.rightX) * dt
        scrollPending.y += -Self.speed(raw.rightY) * dt   // stick up (+) scrolls the page up (−y)
        if now - scrollSent >= Self.scrollInterval, abs(scrollPending.x) >= 1 || abs(scrollPending.y) >= 1 {
            let x = scrollPending.x.rounded(.towardZero), y = scrollPending.y.rounded(.towardZero)
            commands.append(.scroll(dx: x, dy: y))
            scrollPending = (scrollPending.x - x, scrollPending.y - y); scrollSent = now
        }
        if Self.speed(raw.rightX) == 0, Self.speed(raw.rightY) == 0 { scrollPending = (0, 0) }
        return commands
    }

    private mutating func finish(_ result: Result, _ raw: DesktopInput.Snapshot) -> Result {
        var result = result
        if isOpen {
            // Nothing behind sees the controller; the open layer owns every input it shows.
            result.input = DesktopInput.Snapshot(l2IsVoice: raw.l2IsVoice, r2IsVoice: raw.r2IsVoice,
                                                 physicalButtons: raw.physicalButtons.map { _ in [] },
                                                 physicalR2: raw.physicalR2.map { _ in 0 }, recoveryReady: raw.recoveryReady,
                                                 actualR3: raw.actualR3)
            return result
        }
        hiddenButtons.formIntersection(raw.actualButtons)
        if raw.l2 < Self.triggerRest { hidden.l2 = false }
        if raw.actualR2 < Self.triggerRest { hidden.r2 = false }
        if hypot(raw.leftX, raw.leftY) <= Self.stickRecentre { hidden.left = false }
        if hypot(raw.rightX, raw.rightY) <= Self.scrollDead { hidden.right = false }
        result.input.buttons.subtract(hiddenButtons)
        if let physical = result.input.physicalButtons { result.input.physicalButtons = physical.subtracting(hiddenButtons) }
        if hidden.l2 { result.input.l2 = 0 }
        if hidden.r2 { result.input.r2 = 0; if result.input.physicalR2 != nil { result.input.physicalR2 = 0 } }
        if hidden.left { result.input.leftX = 0; result.input.leftY = 0 }
        if hidden.right { result.input.rightX = 0; result.input.rightY = 0 }
        return result
    }

    package static func direction(x: Float, y: Float) -> Direction? {
        let ax = abs(x), ay = abs(y)
        guard max(ax, ay) > 0, max(ax, ay) >= 1.3 * min(ax, ay) else { return nil }   // near a diagonal: neither wins
        return ax > ay ? (x > 0 ? .right : .left) : (y > 0 ? .up : .down)
    }
    package static func speed(_ value: Float) -> Double {
        let magnitude = abs(Double(value))
        guard magnitude > Double(scrollDead) else { return 0 }
        let t = min(1, (magnitude - Double(scrollDead)) / (1 - Double(scrollDead)))
        return (value < 0 ? -1 : 1) * t * t * scrollSpeed
    }
}
