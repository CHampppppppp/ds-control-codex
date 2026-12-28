import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// X2 (GH#4, WAVE-6 brief §X2): how the controller drives the floating keyboard. Pure: time comes from the caller,
/// nothing is posted here. The keyboard itself is the App's Mac keyboard (`MacKeyboardPicker`'s caps, on the page
/// `keyboard.html`): the page owns the caps and walks the focus over them; `PadKeyboardService` turns the commands into
/// steps on the page, key events through the macros' key path (`KeyboardOutput.send(keys:)`) and voice-coil cues.
///
/// The left stick or the d-pad moves the focus; ✕ presses the focused cap, △ backspace (KBD-MORE: held, it goes on, a
/// character at a time and then a word at a time), □ space, R2 return, L2 held is shift, L1 / R1 move the caret, ○
/// closes. KBD-MORE: Options switches 中/英; L2 held with the right stick up / down makes the keyboard bigger / smaller;
/// a finger sliding on the touchpad moves the focus as a trackpad moves a pointer (`PadKeyboardGlide`) and pressing the pad
/// presses the cap. Keys go out as key codes, not text, so the input method the system has on
/// (Pinyin, say) composes them as it would a hardware keyboard's; its candidates are then picked with its own keys
/// (← → by L1 / R1, space by □, a digit by ✕ on the digit row).
///
/// KBD-SHIFT: Create (`pageButton`; or the 😊 cap) turns to the emoji page and back; the right stick moves the panel. There L1 / R1 turn the category instead of
/// moving the caret, ✕ types the focused emoji (as text) and stays, and ○ goes back to the letters, not closing.
///
/// While open the keyboard owns the controller (`InputCoordinator.InputOwner.keyboard`): nothing behind it sees a
/// press, and what is still held when it closes stays hidden until let go (as the web layer does).
package struct PadKeyboard {
    package init() {}
    /// A key to post: its code and whether shift is down with it.
    package struct Stroke: Equatable {
        package let key: Key
        package var shift = false
        /// KBD-MORE: ⌥ with it (⌥⌫ takes the word before the caret).
        package var option = false
        package static let backspace = Stroke(key: .backspace), space = Stroke(key: .space), enter = Stroke(key: .enter)
        package static let left = Stroke(key: .arrowLeft), right = Stroke(key: .arrowRight)
        package static let wordBack = Stroke(key: .backspace, option: true)
        package init(key: Key, shift: Bool = false, option: Bool = false) { self.key = key; self.shift = shift; self.option = option }
        /// The keys plan for `KeyOutput.send(chord:)`: the modifiers first when they are down.
        package var chord: [Key] { (option ? [.altLeft] : []) + (shift ? [.shiftLeft] : []) + [key] }
    }
    package enum Direction: String, CaseIterable { case up, down, left, right }
    package enum Command: Equatable {
        /// It opened: the page shows, with the focus on its home cap.
        case open
        /// The focus takes a step on the page.
        case move(Direction)
        /// ✕: the focused cap is pressed.
        case press
        /// Post this key (△, □, R2, L1 / R1).
        case stroke(Stroke)
        /// Shift (L2) went down or up: the caps show it.
        case shift(Bool)
        /// KBD-SHIFT: the emoji page (true) or the letters (false) came up.
        case page(emoji: Bool)
        /// KBD-SHIFT: on the emoji page, L1 / R1 turned the category back (-1) or on (1).
        case section(Int)
        /// KBD-SHIFT 补: the right stick is pushed this way (-1…1, y up) for `dt` seconds since the last frame; 0 the first
        /// frame of a push. The panel moves as fast as the stick is pushed.
        case drag(x: Float, y: Float, dt: Double)
        /// The right stick came back: the panel stays where it is.
        case dragEnd
        /// KBD-MORE: Options — 中/英.
        case lang
        /// KBD-MORE: L2 held and the right stick up (1) or down (-1): the keyboard a size bigger or smaller.
        case scale(Int)
        /// KBD-GLIDE: a finger slid on the touchpad: the focus goes that far.
        case slide(PadKeyboardGlide.Slide)
        case close
    }
    package struct Result {
        package var input: DesktopInput.Snapshot
        package var commands: [Command] = []
    }

    /// Thresholds: the web layer's stick push and recentre, a trigger counts from 0.5 (R2 return, L2 shift).
    package static let stickPush: Float = 0.6, stickRecentre: Float = 0.35, triggerDown: Float = 0.5, triggerRest: Float = 0.2
    package static let repeatDelay = 0.35, repeatInterval = 0.08
    /// KBD-SHIFT 补: the right stick moves the panel past this push; a frame longer than `dragStep` counts as that long.
    package static let dragDeadzone: Float = 0.2, dragStep = 0.05
    /// KBD-MORE: △ held this long deletes a word at a time, every `wordInterval` (a character at a time before that).
    package static let wordAfter = 1.2, wordInterval = 0.22
    /// KBD-MORE: L2 + the right stick: a size step a push, repeating every `scaleInterval` while held.
    package static let scaleInterval = 0.18
    /// KBD-MORE: the button that switches 中/英 (as ✕ on the 中/英 cap does). The page draws it (`langKey`).
    package static let langButton: DesktopInput.Button = .options

    /// KBD-SHIFT: the button that turns to the emoji page and back — Create, on the left like the 😊 cap. The page draws
    /// the same button (`pageKey` in ui/src/keyboard/overlay.tsx); a test holds the two together.
    package static let pageButton: DesktopInput.Button = .create

    /// The fn cap: on a Mac keyboard the 🌐 key, which switches the input source; here it is the 中/英 key.
    package static let langKey: Key = .fn

    /// A character's key on the US layout (the keyboard's caps), and whether it needs shift; nil when no key makes it.
    package static func stroke(for character: Character) -> Stroke? {
        if character == " " { return .space }
        if character == "\n" || character == "\r" { return .enter }
        let text = String(character)
        if let key = plain[text] { return Stroke(key: key) }
        if let base = shifted[text], let key = plain[base] { return Stroke(key: key, shift: true) }
        let lower = text.lowercased()
        if lower != text, let key = plain[lower] { return Stroke(key: key, shift: true) }
        return nil
    }
    /// The one-character key names (`KeyNames`, the configuration's): `a` → 0, `;` → 41.
    private static let plain: [String: Key] = Dictionary(
        KeyNames.byCode.filter { $0.value.count == 1 }.compactMap { code, name in Key(macCode: code).map { (name, $0) } }, uniquingKeysWith: { a, _ in a })
    /// What shift makes of a key on the US layout.
    private static let shifted: [String: String] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=",
        "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]

    package private(set) var isOpen = false
    package private(set) var shift = false
    /// KBD-SHIFT: the emoji page is up (else the letters).
    package private(set) var emoji = false
    /// TSK-PAD-NATIVE (spec §4.5): the user's swap of ✕ and ○, as everywhere in the App.
    package var swapConfirm = false

    private var previous: Set<DesktopInput.Button> = []
    private var previousR3 = false
    private var r2Down = false
    /// A held d-pad direction or the stick's, a held △ / L1 / R1: they repeat after `repeatDelay`.
    private var held: (what: Repeat, since: Double, last: Double)?
    private enum Repeat: Equatable { case move(Direction), stroke(Stroke) }
    private var stickHeld: (direction: Direction, since: Double, last: Double)?
    private var stickNeedsCentre = false
    /// The right stick: when it last moved the panel (nil: at rest); held when the keyboard opened, it waits for the centre.
    private var lastDrag: Double?
    private var rightNeedsCentre = false
    /// KBD-MORE: L2 + the right stick held up or down: the size step and when it was taken first and last.
    private var scaleHeld: (step: Int, since: Double, last: Double)?
    private var sizing = false
    private var glide = PadKeyboardGlide()
    /// After closing: what stays hidden from behind until let go.
    private var hiddenButtons: Set<DesktopInput.Button> = []
    private var hidden = (l2: false, r2: false, left: false, right: false)

    package var atRest: Bool { !isOpen && hiddenButtons.isEmpty && !hidden.l2 && !hidden.r2 && !hidden.left && !hidden.right }

    // MARK: Opening and closing

    /// Opens (the page puts the focus on its home cap). What is held right now (the press that opened it) is not a press here.
    package mutating func open(_ raw: DesktopInput.Snapshot) -> [Command] {
        guard !isOpen else { return [] }
        isOpen = true; emoji = false
        previous = raw.actualButtons; previousR3 = raw.actualR3 == true; r2Down = raw.actualR2 >= Self.triggerDown
        shift = raw.l2 >= Self.triggerDown
        held = nil; stickHeld = nil; scaleHeld = nil; sizing = false; glide.restart()
        stickNeedsCentre = hypot(raw.leftX, raw.leftY) > Self.stickRecentre
        rightNeedsCentre = hypot(raw.rightX, raw.rightY) > Self.dragDeadzone; lastDrag = nil
        return [.open]
    }

    /// Closes; what is held stays hidden from behind until let go (unless `hide` is false: PS and R3 keep their press).
    package mutating func close(_ raw: DesktopInput.Snapshot, hide: Bool = true) -> [Command] {
        guard isOpen else { return [] }
        isOpen = false; held = nil; stickHeld = nil; scaleHeld = nil; shift = false; emoji = false; lastDrag = nil
        if hide {
            hiddenButtons = raw.actualButtons
            hidden = (raw.l2 >= Self.triggerRest, raw.actualR2 >= Self.triggerRest,
                      hypot(raw.leftX, raw.leftY) > Self.stickRecentre, hypot(raw.rightX, raw.rightY) > Self.stickRecentre)
        }
        return [.close]
    }

    /// KBD-SHIFT: to the emoji page or back to the letters (the 😊 cap, `dsctl keyboard page`). Nothing when it is
    /// closed or already there.
    package mutating func turn(emoji on: Bool) -> [Command] {
        guard isOpen, on != emoji else { return [] }
        emoji = on; held = nil
        return [.page(emoji: on)]
    }

    /// KBD-GLIDE: the fingers on the touchpad; nothing while closed.
    package mutating func touch(_ points: [TouchpadInput.Contact], at now: Double) -> [Command] {
        guard isOpen, let slide = glide.receive(points, at: now) else { return [] }
        return [.slide(slide)]
    }
    /// KBD-MORE: the pad pressed in: the cap with the focus, as ✕. The finger rolls as it presses: it starts anew.
    package mutating func touchPress() -> [Command] {
        guard isOpen else { return [] }
        glide.restart()
        return [.press]
    }

    // MARK: A frame

    package mutating func receive(_ raw: DesktopInput.Snapshot, at now: Double) -> Result {
        defer { previous = raw.actualButtons; previousR3 = raw.actualR3 == true }
        var result = Result(input: raw)
        guard isOpen else { return finish(result, raw) }
        let buttons = raw.actualButtons
        let pressed = buttons.subtracting(previous)

        // R3 pressed (not held: the press that opened it may still be down) closes it, unless L3 is held too: both
        // sticks are the keyboard's own shortcut, which closes it when its hold is reached (`runGestures`).
        let r3Pressed = raw.actualR3 == true && !previousR3 && !buttons.contains(.l3)
        if r3Pressed || pressed.contains(.home) {
            result.commands += close(raw, hide: false)
            return finish(result, raw)
        }
        if pressed.contains(swapConfirm ? .cross : .circle) {
            // KBD-SHIFT: on the emoji page ○ goes back to the letters; on the letters it closes.
            result.commands += emoji ? turn(emoji: false) : close(raw)
            return finish(result, raw)
        }
        if pressed.contains(Self.pageButton) { result.commands += turn(emoji: !emoji) }
        if pressed.contains(Self.langButton) { result.commands.append(.lang) }
        let nowShift = raw.l2 >= Self.triggerDown
        if nowShift != shift { shift = nowShift; result.commands.append(.shift(shift)) }

        if pressed.contains(swapConfirm ? .circle : .cross) { result.commands.append(.press); glide.restart() }
        // KBD-MORE: □ is the space bar; △ backspace, L1 / R1 the caret (they repeat while held).
        if pressed.contains(.square) { result.commands.append(.stroke(.space)) }
        for (button, stroke) in [(DesktopInput.Button.triangle, Stroke.backspace), (.l1, .left), (.r1, .right)] where pressed.contains(button) {
            // KBD-SHIFT: on the emoji page the shoulders turn the category, once a press.
            if emoji, button != .triangle { result.commands.append(.section(button == .l1 ? -1 : 1)); continue }
            result.commands.append(.stroke(stroke)); held = (.stroke(stroke), now, now)
        }
        let r2 = raw.actualR2 >= Self.triggerDown
        if r2, !r2Down { result.commands.append(.stroke(.enter)) }
        r2Down = r2 ? true : raw.actualR2 < Self.triggerRest ? false : r2Down

        // The d-pad: one step on the press, then repeats while held.
        let pads: [(DesktopInput.Button, Direction)] = [(.up, .up), (.down, .down), (.left, .left), (.right, .right)]
        if let (_, direction) = pads.first(where: { pressed.contains($0.0) }) {
            result.commands.append(.move(direction)); held = (.move(direction), now, now)
        }
        if let current = held {
            let button: DesktopInput.Button
            switch current.what {
            case .move(let d): button = pads.first { $0.1 == d }!.0
            case .stroke(let s): button = s == .backspace ? .triangle : s == .left ? .l1 : .r1
            }
            // KBD-MORE: △ held past `wordAfter` deletes a word at a time.
            let words = current.what == .stroke(.backspace) && now - current.since >= Self.wordAfter
            if !buttons.contains(button) { held = nil }
            else if now - current.since >= Self.repeatDelay, now - current.last >= (words ? Self.wordInterval : Self.repeatInterval) {
                held?.last = now
                switch current.what {
                case .move(let d): result.commands.append(.move(d))
                case .stroke(let s): result.commands.append(.stroke(words ? .wordBack : s))
                }
            }
        }
        // The left stick: a push past 0.6 with one direction ahead; back under 0.35 to count again (the web layer's).
        let length = hypot(raw.leftX, raw.leftY)
        if length < Self.stickRecentre { stickNeedsCentre = false; stickHeld = nil }
        if !stickNeedsCentre, length >= Self.stickPush, let direction = Self.direction(x: raw.leftX, y: raw.leftY) {
            if let current = stickHeld, current.direction == direction {
                if now - current.since >= Self.repeatDelay, now - current.last >= WebLayer.stickInterval {
                    stickHeld?.last = now; result.commands.append(.move(direction))
                }
            } else { stickHeld = (direction, now, now); result.commands.append(.move(direction)) }
        }
        // KBD-SHIFT 补: the right stick drags the panel, smoothly, as far as it is pushed (R3 pressed still closes, above).
        // KBD-MORE: with L2 held it sizes it instead, a step a push up or down (repeating while held).
        let right = hypot(raw.rightX, raw.rightY)
        if right <= Self.dragDeadzone { rightNeedsCentre = false }
        if shift, !rightNeedsCentre {
            if lastDrag != nil { lastDrag = nil; result.commands.append(.dragEnd) }
            let step = raw.rightY >= Self.stickPush ? 1 : raw.rightY <= -Self.stickPush ? -1 : 0
            if step == 0 { if right < Self.stickRecentre { scaleHeld = nil } }
            else if let current = scaleHeld, current.step == step {
                if now - current.since >= Self.repeatDelay, now - current.last >= Self.scaleInterval {
                    scaleHeld?.last = now; result.commands.append(.scale(step))
                }
            } else { scaleHeld = (step, now, now); result.commands.append(.scale(step)) }
            sizing = right > Self.dragDeadzone
            return finish(result, raw)
        }
        scaleHeld = nil
        // L2 let go with the stick still pushed: it is not a drag until the stick comes back.
        if sizing { if right <= Self.dragDeadzone { sizing = false } else { return finish(result, raw) } }
        if right > Self.dragDeadzone, !rightNeedsCentre {
            let dt = lastDrag.map { min(max(now - $0, 0), Self.dragStep) } ?? 0
            lastDrag = now
            result.commands.append(.drag(x: raw.rightX, y: raw.rightY, dt: dt))
        } else if lastDrag != nil { lastDrag = nil; result.commands.append(.dragEnd) }
        return finish(result, raw)
    }

    package static func direction(x: Float, y: Float) -> Direction? {
        WebLayer.direction(x: x, y: y).map { switch $0 { case .up: .up; case .down: .down; case .left: .left; case .right: .right } }
    }

    private mutating func finish(_ result: Result, _ raw: DesktopInput.Snapshot) -> Result {
        var result = result
        if isOpen {
            // Nothing behind sees the controller while the keyboard is open.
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
        if hypot(raw.rightX, raw.rightY) <= Self.stickRecentre { hidden.right = false }
        result.input.buttons.subtract(hiddenButtons)
        if let physical = result.input.physicalButtons { result.input.physicalButtons = physical.subtracting(hiddenButtons) }
        if hidden.l2 { result.input.l2 = 0 }
        if hidden.r2 { result.input.r2 = 0; if result.input.physicalR2 != nil { result.input.physicalR2 = 0 } }
        if hidden.left { result.input.leftX = 0; result.input.leftY = 0 }
        if hidden.right { result.input.rightX = 0; result.input.rightY = 0 }
        return result
    }
}
