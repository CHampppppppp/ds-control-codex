import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL

/// X2 (GH#4): what the floating keyboard's commands do. The coordinator owns the controller side (`PadKeyboard`, an
/// input owner); this follows it: the page (the App's Mac keyboard, which walks its own focus), the keys, the voice
/// coils. A key goes out through the macros' key path, `KeyboardOutput.send(keys:)` — the modifier caps latch for the
/// next key and go down with it as a chord, as a macro's `cmd+shift+[` does. `dsctl keyboard` comes here too, so the
/// Agent opens the same keyboard and types on the same caps the person watches and feels.
/// KBD-SHIFT: the emoji page (Create, the 😊 cap, `dsctl keyboard page emoji`): ✕ puts the focused emoji in as text,
/// past the input method, and remembers it for the recent row (`PadEmojiRecents`, on this Mac).
package final class PadKeyboardService {
    package static let shared = PadKeyboardService()

    package init() {}

    /// Seams, for the system and for tests: the coordinator (the app gives it before the keyboard can open), the key
    /// path, text with no key, playing an event, the input sources, the page.
    package var coordinator: () -> InputCoordinator = { preconditionFailure("the floating keyboard has no coordinator yet") }
    package lazy var send: ([UInt16]) -> Bool = { [unowned self] codes in
        let chord = codes.compactMap { Key(macCode: Int($0)) }
        guard chord.count == codes.count else { return false }
        let result = coordinator().keyboard.send(chord: chord)
        return result == .success || result == .dryRun
    }
    package lazy var postText: (String) -> Bool = { [unowned self] text in
        let result = coordinator().keyboard.send(text: text, checkTarget: { true })
        return result == .success || result == .dryRun
    }
    package var emit: (String, Double) -> Void = { HapticEvents.shared.emit($0, pan: $1) }
    /// 中/英: switches the system's input source; false when there is none to go to.
    package var switchInput: () -> Bool = { false }
    /// The name of the app in front, for the Agent's reply.
    package var frontApp: () -> String? = { nil }
    /// The input source changes a moment after the shortcut: the 中/英 cap and the Agent's reply wait this long.
    package static let settle = 0.3
    package var inputSource: () -> (name: String, method: Bool) = { ("", false) }
    /// The page in its panel (made at launch, so it is loaded before the first open); nil in tests that need none.
    package var page: PadKeyboardPage?
    /// Where the panel goes (the caret of the app in front); a seam so tests do not ask the accessibility API.
    package var place: (CGSize) -> (origin: CGPoint, byField: Bool) = { _ in (.zero, false) }
    /// KBD-SHIFT 补: the screen a panel rectangle is on (its key and visible frame); a seam so tests need no displays.
    package var screenOf: (CGRect) -> (key: String, visible: CGRect)? = { _ in nil }
    /// Where the person last put it, a screen each (this Mac's defaults).
    package var places = PadKeyboardPlaces()
    /// The keyboard is on screen (it opened and has not closed since).
    private var shown = false
    package private(set) var byField = false
    /// KBD-SHIFT 补: it opened where it was put last (not by the field); the right stick is moving it and is held at an edge.
    package private(set) var remembered = false
    private var dragging = false, atEdge = false
    /// The fastest the right stick moves the panel (pushed all the way), points a second; the push is eased (`dragCurve`)
    /// so a small push is a slow, fine move.
    package static let dragSpeed = 1500.0, dragCurve = 1.7
    /// The cap with the focus (as the page last said) and where it sits.
    package private(set) var focused: UInt16 = PadKeyboardService.homeCode
    private var focusPan = 0.0
    /// Modifier caps pressed (⌘, ⌥, ⌃, ⇧, caps): they go down with the next key, then come off.
    package private(set) var latched: [UInt16] = []
    private var shift = false, swapConfirm = false
    /// The Agent is typing a shifted character: the caps show shift as they would with L2 held.
    private var agentShift = false
    /// KBD-SHIFT: the emoji page is up; the emoji on the focused cap there; the recent row as it was when the page came
    /// up (it stays put while the person types from it, and is ranked again next time).
    package private(set) var emojiPage = false
    package private(set) var focusedText: String?
    private var shownRecent: [String] = []
    package var recents = PadEmojiRecents()
    /// One Agent typing run at a time; a new one waits for it.
    private var typing: [() -> Void] = []
    private var typingBusy = false
    /// The pace of the Agent's typing: the focus moves to the cap, then it is pressed.
    package static let showFor = 0.05, keyEvery = 0.11
    /// G, near the middle (the page's `homeCode`).
    package static let homeCode: UInt16 = 5
    /// The two ⇧ caps (the page's `shiftCodes`).
    package static let shiftCodes: [UInt16] = [56, 60]
    /// The 😊 cap beside 中/英 (the page's `emojiCapCode`: a code no Mac key has).
    package static let emojiCapCode: UInt16 = 0x100

    /// The coordinator's hook (`onKeyboard`).
    package func handle(_ commands: [PadKeyboard.Command], _ keyboard: PadKeyboard) {
        swapConfirm = keyboard.swapConfirm
        for command in commands {
            switch command {
            case .open:
                show()
            case .move(let direction):
                guard let page else { break }
                page.move(direction) { [weak self] step in
                    guard let self, let step, shown else { return }
                    focused = step.code; focusedText = step.text; if !step.wall { focusPan = step.pan }
                    emit(step.wall ? "keyboard-wall" : PadKeyboardCue.move.event, step.pan)
                }
            case .press:
                if emojiPage { pressEmoji(pan: focusPan) } else { press(focused, pan: focusPan) }
            case .page(let emoji):
                turnPage(emoji)
            case .section(let step):
                guard let page else { break }
                page.section(step) { [weak self] step in
                    guard let self, let step, shown else { return }
                    focused = step.code; focusedText = step.text; focusPan = step.pan
                    emit("keyboard-section", step.pan)
                }
            case .stroke(let stroke):
                // KBD-MORE: a word deleted (△ held long) snaps, so a run of words is felt apart from the characters.
                if send(stroke.keys) { emit(stroke.option ? "keyboard-word" : PadKeyboardCue.click.event, stroke == .left ? -0.8 : stroke == .right ? 0.8 : 0) }
                page?.press(stroke.code)
            case .lang:
                if shown { switchLanguage(pan: 0) }
            case .scale(let step):
                if shown, let page { _ = setScale(((page.scale + Double(step) * PadKeyboardFrame.scaleStep) * 10).rounded() / 10, pan: step > 0 ? 0.5 : -0.5) }
            case .slide(let slide):
                guard let page else { break }
                page.slide(slide) { [weak self] step in
                    guard let self, let step, shown, step.code != focused else { return }
                    focused = step.code; focusedText = step.text; focusPan = step.pan
                    emit(PadKeyboardCue.move.event, step.pan)
                }
            case .shift(let down):
                shift = down; refresh()
                emit(PadKeyboardCue.shift.event, 0)
            case .drag(let x, let y, let dt):
                drag(x: Double(x), y: Double(y), dt: dt)
            case .dragEnd:
                endDrag()
            case .close:
                endDrag()
                shown = false; latched = []; shift = false; agentShift = false; emojiPage = false; focusedText = nil
                refresh(); page?.hide()
                emit("keyboard-close", 0)
            }
        }
    }

    private func show() {
        shown = true; latched = []; shift = false; focused = Self.homeCode; focusPan = 0; emojiPage = false; focusedText = nil
        emit("keyboard-open", 0)
        guard let page else { return }
        var placed = place(page.size)
        // KBD-MORE: the size it was made on this screen, else the screen's own (bigger on a big screen); then placed again.
        if let screen = screenOf(CGRect(origin: placed.origin, size: page.size)) {
            let scale = min(places.scale(for: screen.key) ?? PadKeyboardFrame.defaultScale(for: screen.visible),
                            PadKeyboardFrame.largest(in: screen.visible))
            if abs(scale - page.scale) > 0.001 { page.resize(to: scale, origin: placed.origin); placed = place(page.size) }
        }
        byField = placed.byField; remembered = false
        var origin = placed.origin
        // KBD-SHIFT 补: where the person put it on this screen last, while it still fits there.
        if let screen = screenOf(CGRect(origin: placed.origin, size: page.size)), let kept = places.origin(for: screen.key),
           PadKeyboardFrame.fits(kept, size: page.size, in: screen.visible) {
            origin = kept; byField = false; remembered = true
        }
        refresh()
        page.show(at: origin)
        home(page, tries: 20)
    }
    /// The page puts its focus on the home cap; until it has loaded (the first open right after launch) it is asked again.
    private func home(_ page: PadKeyboardPage, tries: Int) {
        page.home { [weak self] step in
            guard let self, shown else { return }
            // The look again: sent before the page had loaded, it was lost (and the page would stay hidden).
            if let step { focused = step.code; focusPan = step.pan; refresh(); return }
            guard tries > 0 else { return }
            AppEngine.loop.schedule(after: 0.1) { [weak self] in
                guard let self, shown else { return }
                refresh(); home(page, tries: tries - 1)
            }
        }
    }

    private func refresh() {
        page?.update(PadKeyboardLook(open: shown, shift: shift || agentShift, latched: latched, chinese: inputSource().method,
                                     swapConfirm: swapConfirm, emoji: emojiPage, recent: emojiPage ? shownRecent : []))
    }

    // MARK: KBD-SHIFT 补 · moving the panel

    /// How far a push of `length` (0…1) goes in `dt` seconds; AIDA's window goes as fast.
    package static func dragStep(_ length: Double, dt: Double) -> Double {
        let push = max(0, (length - Double(PadKeyboard.dragDeadzone)) / (1 - Double(PadKeyboard.dragDeadzone)))
        return dragSpeed * pow(min(push, 1), dragCurve) * dt
    }
    /// The right stick pushed (x, y: -1…1, y up) for `dt` seconds: the panel goes that way as fast as it is pushed, kept on
    /// its screen. The push's first frame is a light `keyboard-move`; reaching a side of the screen is the web layer's edge.
    private func drag(x: Double, y: Double, dt: Double) {
        guard shown, let page else { return }
        let length = hypot(x, y)
        if !dragging { dragging = true; atEdge = false; emit(PadKeyboardCue.move.event, max(-1, min(1, x))) }
        guard dt > 0, length > 0 else { return }
        let step = Self.dragStep(length, dt: dt)
        let from = page.origin
        guard let screen = screenOf(CGRect(origin: from, size: page.size)) else { return }
        let wanted = CGPoint(x: from.x + CGFloat(x / length * step), y: from.y + CGFloat(y / length * step))
        let (to, edge) = PadKeyboardFrame.clamp(wanted, size: page.size, in: screen.visible)
        if to != from { page.move(to: to, animated: false); byField = false }
        if edge, !atEdge { emit("keyboard-edge", max(-1, min(1, x))) }
        atEdge = edge
    }
    /// The stick came back (or the keyboard closed): the place is kept for this screen.
    private func endDrag() {
        guard dragging else { return }
        dragging = false; atEdge = false
        remember()
    }
    private func remember() {
        guard let page, let screen = screenOf(CGRect(origin: page.origin, size: page.size)) else { return }
        places.set(page.origin, for: screen.key); remembered = true
    }

    // MARK: KBD-MORE · its size

    /// The keyboard drawn `wanted` big (kept from 80 % to what fits the screen), growing or shrinking about its middle and
    /// kept on the screen; a step is a ratchet's click, and a push past either end the wall. Kept for this screen.
    private func setScale(_ wanted: Double, pan: Double) -> (changed: Bool, limit: Bool) {
        guard let page, let screen = screenOf(CGRect(origin: page.origin, size: page.size)) else { return (false, false) }
        let scale = min(max(wanted, PadKeyboardFrame.minScale), PadKeyboardFrame.largest(in: screen.visible))
        let limit = abs(scale - wanted) > 0.001
        guard abs(scale - page.scale) > 0.001 else { emit("keyboard-wall", pan); return (false, limit) }
        let old = page.size, new = PadKeyboardFrame.sized(scale)
        let middle = CGPoint(x: page.origin.x + old.width / 2, y: page.origin.y + old.height / 2)
        let origin = PadKeyboardFrame.clamp(CGPoint(x: middle.x - new.width / 2, y: middle.y - new.height / 2), size: new, in: screen.visible).origin
        page.resize(to: scale, origin: origin)
        emit("keyboard-size", pan)
        places.set(scale: scale, for: screen.key)
        if remembered { places.set(origin, for: screen.key) }
        return (true, limit)
    }
    package var percent: Int { Int(((page?.scale ?? 1) * 100).rounded()) }

    /// The Agent's way (`dsctl keyboard size`): `percent` big, or (nil) back to this screen's own size, forgetting it.
    package func size(_ percent: Int?, done: @escaping (CLIPadKeyboardSized) -> Void) {
        let c = coordinator(), wasOpen = c.padKeyboard.isOpen
        if let refused = open() { done(CLIPadKeyboardSized(state: state(wasOpen: wasOpen, refused: refused), changed: false, limit: false)); return }
        AppEngine.loop.schedule(after: wasOpen ? 0 : ThemeScale.Motion.focus / 1000) { [weak self] in
            guard let self, let page else { return }
            var wanted = Double(percent ?? 100) / 100
            if percent == nil, let screen = screenOf(CGRect(origin: page.origin, size: page.size)) {
                wanted = PadKeyboardFrame.defaultScale(for: screen.visible)
            }
            let (changed, limit) = setScale((wanted * 10).rounded() / 10, pan: 0)
            if percent == nil, let screen = screenOf(CGRect(origin: page.origin, size: page.size)) { places.set(scale: nil, for: screen.key) }
            AppEngine.loop.schedule(after: ThemeScale.Motion.focus / 1000) { [weak self] in
                guard let self else { return }
                done(CLIPadKeyboardSized(state: state(wasOpen: wasOpen), changed: changed, limit: limit, reset: percent == nil))
            }
        }
    }

    // MARK: KBD-MORE · 中/英

    /// 中/英 (Options, ✕ on the cap, `dsctl keyboard lang`): the cap dips, the input source switches; once it has, the
    /// coils say which way — a drawer in for 中, out for 英 — so it is felt without looking. None to go to: refused.
    private func switchLanguage(pan: Double, done: ((Bool) -> Void)? = nil) {
        page?.press(PadKeyboard.langCode)
        let switched = switchInput()
        if !switched { emit("keyboard-deny", 0) }
        AppEngine.loop.schedule(after: switched ? Self.settle : 0) { [weak self] in
            guard let self else { return }
            refresh()
            if switched { emit(inputSource().method ? "keyboard-lang-zh" : "keyboard-lang-en", pan) }
            done?(switched)
        }
    }

    /// The Agent's way (`dsctl keyboard move`): a glide of `points` that way, kept on the screen and remembered, with the
    /// same cues as the stick; or (`direction` nil) back to where it opens by default, forgetting the place.
    package func move(_ direction: PadKeyboard.Direction?, points: Double, done: @escaping (CLIPadKeyboardMoved) -> Void) {
        let c = coordinator(), wasOpen = c.padKeyboard.isOpen
        if let refused = open() { done(CLIPadKeyboardMoved(state: state(wasOpen: wasOpen, refused: refused), moved: false, edge: false)); return }
        AppEngine.loop.schedule(after: wasOpen ? 0 : ThemeScale.Motion.focus / 1000) { [weak self] in
            guard let self, let page else { return }
            let from = page.origin
            guard let screen = screenOf(CGRect(origin: from, size: page.size)) else {
                done(CLIPadKeyboardMoved(state: state(wasOpen: wasOpen), moved: false, edge: false)); return
            }
            var to: CGPoint, edge = false
            if let direction {
                let (dx, dy): (Double, Double) = switch direction { case .left: (-points, 0); case .right: (points, 0); case .up: (0, points); case .down: (0, -points) }
                (to, edge) = PadKeyboardFrame.clamp(CGPoint(x: from.x + dx, y: from.y + dy), size: page.size, in: screen.visible)
            } else {
                places.forget(screen.key)
                let placed = place(page.size)
                to = placed.origin; byField = placed.byField; remembered = false
            }
            let moved = to != from
            if moved { emit(PadKeyboardCue.move.event, 0); page.move(to: to, animated: true) }
            if edge { emit("keyboard-edge", 0) }
            if direction != nil, moved { byField = false; places.set(to, for: screen.key); remembered = true }
            AppEngine.loop.schedule(after: ThemeScale.Motion.focus / 1000) { [weak self] in
                guard let self else { return }
                done(CLIPadKeyboardMoved(state: state(wasOpen: wasOpen), moved: moved, edge: edge, reset: direction == nil))
            }
        }
    }

    /// KBD-SHIFT: the emoji page came up or went (the machine's `.page`): the page turns, the focus goes to its home.
    private func turnPage(_ emoji: Bool) {
        emojiPage = emoji; focusedText = nil
        if emoji { shownRecent = recents.top() }
        refresh()
        emit("keyboard-page", 0)
        page?.home { [weak self] step in
            guard let self, let step, shown else { return }
            focused = step.code; focusedText = step.text; focusPan = step.pan
        }
    }

    /// KBD-SHIFT: ✕ on the emoji page: the focused emoji goes in as text (not keys: the input method does not see it,
    /// so it lands as it is with Pinyin on too) and counts for the recent row. The page stays.
    private func pressEmoji(pan: Double) {
        page?.press(focused)
        guard let text = focusedText else { return }
        if postText(text) { emit(PadKeyboardCue.click.event, pan); recents.record(text) }
    }

    /// ✕ on a cap: 中/英 switches the input source; a modifier latches (or comes off); any other key goes out with the
    /// latched modifiers and shift.
    private func press(_ code: UInt16, pan: Double) {
        page?.press(code)
        if code == Self.emojiCapCode { coordinator().turnKeyboard(emoji: true); return }
        if code == PadKeyboard.langCode { switchLanguage(pan: pan); return }
        if Key(macCode: Int(code)).flatMap(KeyTable.modifier(for:)) != nil {
            if let index = latched.firstIndex(of: code) { latched.remove(at: index) } else { latched.append(code) }
            // KBD-SHIFT: a ⇧ cap latched (or let go) is shift on or off, and feels like L2.
            emit(Self.shiftCodes.contains(code) ? PadKeyboardCue.shift.event : PadKeyboardCue.click.event, pan); refresh(); return
        }
        var keys = latched
        if shift, !keys.contains(56), !keys.contains(60) { keys.append(56) }
        if send(keys + [code]) { emit(PadKeyboardCue.click.event, pan) }
        if !latched.isEmpty { latched = []; refresh() }
    }

    /// The Agent's way: the focus goes to the cap first (a `move`), then it is pressed (a `click`).
    private func focusThen(_ code: UInt16, _ then: @escaping (Double) -> Void) {
        guard let page else { then(0); return }
        page.focus(code) { [weak self] step in
            guard let self else { return }
            let pan = step?.pan ?? 0
            if let step { focused = step.code; focusPan = pan; emit(PadKeyboardCue.move.event, pan) }
            AppEngine.loop.schedule(after: Self.showFor) { then(pan) }
        }
    }

    // MARK: dsctl

    package func state(wasOpen: Bool, refused: String? = nil) -> CLIPadKeyboardState {
        let input = inputSource()
        let open = coordinator().padKeyboard.isOpen
        return CLIPadKeyboardState(open: open, wasOpen: wasOpen, refused: refused,
                                   app: frontApp(), input: input.name,
                                   inputMethod: input.method, byField: byField, remembered: remembered, scale: percent, emojiPage: open && emojiPage,
                                   recent: open && emojiPage ? shownRecent : [])
    }

    /// Opens it for the Agent. nil when it is open now; otherwise why not (`ownWindow`, `voice`).
    package func open() -> String? {
        let c = coordinator()
        if c.padKeyboard.isOpen { return nil }
        if c.openKeyboard(at: c.lastNow) { return nil }
        return c.session.voiceBlocked ? "voice" : "ownWindow"
    }

    package func close() -> Bool {
        let c = coordinator()
        guard c.padKeyboard.isOpen else { return false }
        c.closeKeyboard()
        return true
    }

    /// 中/英 for the Agent: the focus goes to the cap, then it is pressed (as ✕ on it does).
    package func lang(done: @escaping (CLIPadKeyboardSwitched) -> Void) {
        let c = coordinator(), wasOpen = c.padKeyboard.isOpen
        if let refused = open() { done(CLIPadKeyboardSwitched(state: state(wasOpen: wasOpen, refused: refused), switched: false)); return }
        AppEngine.loop.schedule(after: wasOpen ? 0 : ThemeScale.Motion.focus / 1000) { [weak self] in
            guard let self else { return }
            focusThen(PadKeyboard.langCode) { [weak self] pan in
                self?.switchLanguage(pan: pan) { [weak self] switched in
                    guard let self else { return }
                    done(CLIPadKeyboardSwitched(state: state(wasOpen: wasOpen), switched: switched))
                }
            }
        }
    }

    /// KBD-SHIFT: the emoji page or the letters for the Agent, as Options turns them (opening the keyboard if needed).
    package func page(emoji: Bool, done: @escaping (CLIPadKeyboardTurned) -> Void) {
        let c = coordinator(), wasOpen = c.padKeyboard.isOpen
        if let refused = open() { done(CLIPadKeyboardTurned(state: state(wasOpen: wasOpen, refused: refused), turned: false)); return }
        let turned = c.padKeyboard.emoji != emoji
        c.turnKeyboard(emoji: emoji)
        AppEngine.loop.schedule(after: ThemeScale.Motion.focus / 1000) { [weak self] in
            guard let self else { return }
            done(CLIPadKeyboardTurned(state: state(wasOpen: wasOpen), turned: turned))
        }
    }

    /// Types `text` cap by cap: the focus goes to the character's cap (a `move`), then it is pressed (a `click`).
    /// A character the keyboard has no cap for goes in as text, with a `click`. KBD-SHIFT: an emoji the emoji page has is
    /// typed there — the page turns to it, the focus goes to its cap, it is pressed — and a letter after it turns back.
    package func type(_ text: String, done: @escaping (CLIPadKeyboardTyped) -> Void) {
        let run = { [weak self] in
            guard let self else { return }
            let wasOpen = coordinator().padKeyboard.isOpen
            if let refused = open() {
                done(CLIPadKeyboardTyped(state: state(wasOpen: wasOpen, refused: refused), keys: 0, asText: 0)); next(); return
            }
            step(Array(text), Typed(), delay: wasOpen ? 0 : ThemeScale.Motion.focus / 1000) { typed in
                done(CLIPadKeyboardTyped(state: self.state(wasOpen: wasOpen), keys: typed.keys, asText: typed.asText, emoji: typed.emoji))
                self.next()
            }
        }
        typing.append(run)
        if !typingBusy { next() }
    }
    private func next() {
        guard !typing.isEmpty else { typingBusy = false; return }
        typingBusy = true
        typing.removeFirst()()
    }
    /// What an Agent run has put in so far: on a letter cap, as text, on an emoji cap.
    private struct Typed { var keys = 0, asText = 0, emoji = 0 }
    /// An emoji the emoji page may have: a pictograph shown as emoji (on its own or with the emoji selector).
    package static func looksLikeEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        return scalars.contains { $0.properties.isEmojiPresentation } || (scalars.contains { $0.properties.isEmoji } && scalars.contains { $0.value == 0xFE0F })
    }
    private func step(_ rest: [Character], _ typed: Typed, delay: Double, finished: @escaping (Typed) -> Void) {
        guard let character = rest.first else {
            if agentShift { agentShift = false; refresh(); emit(PadKeyboardCue.shift.event, 0) }
            finished(typed); return
        }
        let after = { (work: @escaping () -> Void) in _ = AppEngine.loop.schedule(after: delay, work) }
        let more = Array(rest.dropFirst())
        after { [weak self] in
            guard let self else { return }
            let c = coordinator()
            // Closed meanwhile (○, the person took over): stop here and say what went in.
            guard c.padKeyboard.isOpen else { finished(typed); return }
            let stroke = PadKeyboard.stroke(for: character)
            // KBD-SHIFT: a shifted character shows shift on the caps while its cap is pressed, as L2 held would.
            if (stroke?.shift ?? false) != agentShift { agentShift.toggle(); refresh(); emit(PadKeyboardCue.shift.event, 0) }
            guard let stroke else {
                let asText = { [weak self] in
                    guard let self else { return }
                    if postText(String(character)) { emit(PadKeyboardCue.click.event, 0) }
                    var next = typed; next.asText += 1
                    step(more, next, delay: Self.keyEvery, finished: finished)
                }
                guard Self.looksLikeEmoji(character), let page else { asText(); return }
                // KBD-SHIFT: on the emoji page, as a person would: turn to it, find its cap, press it.
                c.turnKeyboard(emoji: true)
                page.find(String(character)) { [weak self] found in
                    guard let self else { return }
                    guard let found, let text = found.text else { asText(); return }
                    focused = found.code; focusedText = text; focusPan = found.pan
                    emit(PadKeyboardCue.move.event, found.pan)
                    AppEngine.loop.schedule(after: Self.showFor) { [weak self] in
                        guard let self, coordinator().padKeyboard.isOpen else { finished(typed); return }
                        pressEmoji(pan: found.pan)
                        var next = typed; next.emoji += 1
                        step(more, next, delay: Self.keyEvery - Self.showFor, finished: finished)
                    }
                }
                return
            }
            // A letter after an emoji: back to the letters first.
            c.turnKeyboard(emoji: false)
            focusThen(stroke.code) { [weak self] pan in
                guard let self, coordinator().padKeyboard.isOpen else { finished(typed); return }
                if send(stroke.keys) { emit(PadKeyboardCue.click.event, pan) }
                page?.press(stroke.code)
                var next = typed; next.keys += 1
                step(more, next, delay: Self.keyEvery - Self.showFor, finished: finished)
            }
        }
    }
}
