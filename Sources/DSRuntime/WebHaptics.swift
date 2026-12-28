// TSK-VIMIUM R6: the web selection layer's voice-coil cues. Rendered on the spot like the wheel's tick and the
// summon cue, and sent through `playOnController` (USB audio or the Bluetooth sender). First-pass parameters, all
// here, for tuning on the controller.
import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum WebCue: String, CaseIterable {
    case open, close
    case select     // the selection moved; panned to where the element sits
    case wall       // nothing that way; panned towards the direction
    case detent     // every ~120 px of scrolling
    case edge       // scrolled as far as it goes
    case snap       // after scrolling, the selection jumped to another element
    case activate   // clicked
    case focus      // a field got the focus: now type
    case deny       // not a browser / extension not connected / nothing to pick
    case menu       // PICK-PAD: □ opened a context menu; its items are picked now
    case fallback   // PICK-PAD: the app had no AX action for it, so a synthesized click did it (before the cue of what happened)
    // TASTE-406: the interface's motions, each as long as the motion it goes with (design.md §3.4 「动」; table in
    // `ui/src/pad/cues.ts`). Panned towards where the motion goes.
    case page                       // the page turns: 300 ms (--motion-page)
    case section                    // the section plate slides: 300 ms, lighter than a page
    case drawerIn = "drawer-in"     // the edit drawer slides out from the right: 300 ms
    case drawerOut = "drawer-out"   // it goes back: 180 ms (exit is faster, 0.6 of the way in)
    case moment                     // a moment (TASTE-208) appears: 300 ms
    case ratchet                    // REMIND-WHEEL: a scroll or a time wheel moved one step; one sharp pulse
    case themeRoll = "theme-roll"   // TASTE-606: 工坊 › 主题's dice rolled a theme; a short rattle and a landing
}

/// REMIND-WHEEL (maintainer 2026-12-07): every scroll clicks like a ratchet — one click (`ratchet`) every `pitch`
/// pixels moved, so the faster the scroll goes, the denser the clicks (linear in speed).
/// Used by the desktop stick scroll, the web layer, picking and (the same pitch in `ui/src/pad/engine.ts`) the page.
///
/// Evenly spaced (maintainer 2026-12-08: "not smooth"): the scroll comes in whole ticks, so a click due 2.7 ticks apart
/// would come 3, 3, 2 ticks apart. Instead each click is played as far into the next tick as the 120 px mark fell inside
/// this one: always one tick late, never uneven.
///
/// Not too dense (maintainer 2026-12-08: "the gaps are too short, fast scrolling is too tight"): one click per 120 px,
/// and never closer than `gap` (at most 20 a second); a click that would come sooner is left out, not queued.
package struct ScrollRatchet {
    package init() {}
    package static let pitch = 120.0, gap = 0.05
    private var run = 0.0, last: Double?, clicked: Double?
    /// Moved this far at `now` (seconds): when a click is due, how long to wait before playing it (at most one per call).
    package mutating func moved(_ distance: Double, at now: Double = AppEngine.clock.now) -> Double? {
        let step = abs(distance), tick = min(0.05, max(0, now - (last ?? now)))
        last = now
        run += step
        guard run >= Self.pitch else { return nil }
        run.formTruncatingRemainder(dividingBy: Self.pitch)
        let delay = step > 0 ? (1 - min(1, run / step)) * tick : 0
        if let clicked, now + delay - clicked < Self.gap - 1e-9 { return nil }
        clicked = now + delay
        return delay
    }
    package mutating func reset() { run = 0; last = nil; clicked = nil }
    /// Plays a click `delay` seconds from now (at once when it is under a millisecond).
    package static func play(after delay: Double, _ click: @escaping () -> Void) {
        if delay < 0.001 { click() } else { _ = AppEngine.loop.schedule(after: delay, click) }
    }
}

extension Names {
    /// CFG-CORE · 音圈 (HAPTIC): the web layer's and the interface mode's cues (`web-open` … `web-deny`), each also an
    /// event of the same name. Played with `HapticEvents.shared.emit(WebCue.event, pan:)`.
    package static let web = Names(
        cues: WebCue.allCases.map { cue in .grains(cue.event) { VoiceCoilHaptics.web(cue, feel: $0.feel, strength: $0.strength, pan: $0.pan) } },
        events: WebCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}

extension WebCue {
    package var event: String { "web-" + rawValue }
}

extension VoiceCoilHaptics {
    /// Silent while another Mac drives the controller (or the voice coils are switched off).
    @discardableResult package func web(_ cue: WebCue, pan: Double = 0) -> Bool {
        HapticEvents.shared.emit(cue.event, pan: pan)
    }

    package static func web(_ cue: WebCue, feel: String, strength s: Double, pan: Double) -> (L: [Float], R: [Float]) {
        // The skill wheel's tick (maintainer, 2026-11-20): one feel for "picked the next one".
        guard let grains = webGrains(cue, strength: s, pan: max(-1, min(1, pan))) else { return tick(feel: feel, strength: s, pan: pan) }
        return clipped(grainBuffer(grains, seed: 11))
    }

    /// The grains of a web cue (nil for `select`, which is the wheel's tick). CFG-HAPTIC: at strength 1 and pan 0 they
    /// are the cue's copyable description (`HapticBuiltInCues`).
    package static func webGrains(_ cue: WebCue, strength s: Double, pan p: Double) -> [Grain]? {
        switch cue {
        case .open:      // a quick lift: shorter and lighter than the app's summon
            return [Grain(freq: 90, freqEnd: 220, duration: 0.12, attack: 0.03, decay: 0.08, amp: 0.5 * s, pan: 0),
                    Grain.tap(amp: 0.3 * s, pan: 0, freq: 280).delayed(0.1)]
        case .close:     // the same, sinking
            return [Grain(freq: 200, freqEnd: 80, duration: 0.12, attack: 0.01, decay: 0.06, amp: 0.45 * s, pan: 0)]
        case .select:
            return nil
        case .wall:
            return [Grain.thump(amp: 0.55 * s, pan: p, freq: 90)]
        case .detent:
            return [Grain.tap(amp: 0.22 * s, pan: p, freq: 200)]
        case .edge:
            return [Grain.thump(amp: 0.5 * s, pan: p, freq: 70)]
        case .snap:
            return [Grain.tap(amp: 0.3 * s, pan: p, freq: 240), Grain.tap(amp: 0.25 * s, pan: p, freq: 260).delayed(0.045)]
        case .activate:
            return [Grain(freq: 320, freqEnd: 180, duration: 0.04, attack: 0.001, decay: 0.012, amp: 0.6 * s, pan: p, noise: 0.25)]
        case .focus:
            return [Grain(freq: 320, freqEnd: 180, duration: 0.04, attack: 0.001, decay: 0.012, amp: 0.6 * s, pan: p, noise: 0.25),
                    Grain(freq: 140, freqEnd: 300, duration: 0.14, attack: 0.04, decay: 0.08, amp: 0.4 * s, pan: p, delay: 0.06)]
        case .deny:
            return [Grain.thump(amp: 0.45 * s, pan: 0, freq: 75), Grain.thump(amp: 0.45 * s, pan: 0, freq: 75).delayed(0.13)]
        case .menu:      // two rising taps, then a short unfolding sweep
            return [Grain.tap(amp: 0.3 * s, pan: p, freq: 180), Grain.tap(amp: 0.3 * s, pan: p, freq: 260).delayed(0.05),
                    Grain(freq: 120, freqEnd: 240, duration: 0.12, attack: 0.03, decay: 0.07, amp: 0.35 * s, pan: p, delay: 0.1)]
        case .fallback:  // one dull, grainy tap: it worked, the long way round
            return [Grain(freq: 110, freqEnd: 100, duration: 0.05, attack: 0.002, decay: 0.03, amp: 0.25 * s, pan: p, noise: 0.4)]
        case .page:      // a long low glide across, landing with a tap where the new page settles
            return [Grain(freq: 70, freqEnd: 150, duration: 0.27, attack: 0.08, decay: 0.12, amp: 0.4 * s, pan: p),
                    Grain.tap(amp: 0.3 * s, pan: p, freq: 220).delayed(0.27)]
        case .section:   // the same, higher and lighter: the small plate
            return [Grain(freq: 150, freqEnd: 240, duration: 0.27, attack: 0.06, decay: 0.12, amp: 0.25 * s, pan: p),
                    Grain.tap(amp: 0.2 * s, pan: p, freq: 280).delayed(0.27)]
        case .drawerIn:  // rising from the right as the drawer comes in
            return [Grain(freq: 80, freqEnd: 200, duration: 0.27, attack: 0.07, decay: 0.12, amp: 0.45 * s, pan: p),
                    Grain.tap(amp: 0.25 * s, pan: p, freq: 260).delayed(0.27)]
        case .drawerOut: // sinking, quicker
            return [Grain(freq: 200, freqEnd: 75, duration: 0.18, attack: 0.01, decay: 0.08, amp: 0.4 * s, pan: p)]
        case .ratchet:   // one click of a scroll or a time wheel: a single sharp pulse (`click`)
            return [Self.click(strength: s, pan: p)]
        case .themeRoll: // a die in the hand: three quick knocks, each weaker and closer, then it lands (135 ms)
            return [Self.click(strength: 0.8 * s, pan: 0), Self.click(strength: 0.62 * s, pan: 0).delayed(0.032),
                    Self.click(strength: 0.48 * s, pan: 0).delayed(0.058),
                    Grain(freq: 130, freqEnd: 95, duration: 0.05, attack: 0.001, decay: 0.02, amp: 0.6 * s, pan: 0, noise: 0.15, delay: 0.085)]
        case .moment:    // two swells: something needs you
            return [Grain(freq: 90, freqEnd: 160, duration: 0.14, attack: 0.03, decay: 0.07, amp: 0.45 * s, pan: 0),
                    Grain(freq: 110, freqEnd: 200, duration: 0.16, attack: 0.03, decay: 0.09, amp: 0.5 * s, pan: 0, delay: 0.14)]
        }
    }
    /// REMIND-WHEEL (maintainer 2026-12-08: "one click is one clear pulse, not 3–5 small ones"): one and a half cycles at
    /// 170 Hz, 9 ms with no noise and no glide, so the coil knocks once and is still again. Even 30 clicks a second stay
    /// apart instead of blurring into a buzz.
    package static func click(strength s: Double, pan p: Double) -> Grain {
        Grain(freq: 170, duration: 0.009, attack: 0.0004, decay: 0.004, amp: 0.85 * s, pan: p)
    }

    /// The cues whose grains sit where the event says (the rest are centred).
    package static let webFollowsPan: Set<WebCue> = [.wall, .detent, .edge, .snap, .activate, .focus, .menu, .fallback, .page, .section, .drawerIn, .drawerOut, .ratchet]
}

private extension Grain {
    func delayed(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}
