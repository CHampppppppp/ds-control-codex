// X2 (GH#4): the floating keyboard's voice-coil cues. PCM grains, so they play over USB audio and the Bluetooth sender
// alike. Their shapes are the web layer's, already measured on the controller over Bluetooth (one report each:
// `move` is the detent's tap, `click` the activate's 40 ms knock), only pitched apart so a key and a step are told apart.
// KBD-SHIFT: `shift` is a short, bright 咔 (30 ms, inside one Bluetooth report like `move`) on L2 down and up and on a
// ⇧ cap latched, so shift is felt as well as seen. Its length is new: the accelerometer bench is pending (work.md).

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum PadKeyboardCue: String, CaseIterable {
    case move = "keyboard-move"     // the focus stepped onto another cap; panned to where it sits
    case click = "keyboard-click"   // a key went out (a cap, △, □, R2, L1 / R1); panned like `move`
    case shift = "keyboard-shift"   // KBD-SHIFT: shift on or off (L2 down / up, a ⇧ cap latched or let go)

    package var event: String { rawValue }

    package func grains(strength s: Double, pan rawPan: Double) -> [Grain] {
        let p = max(-1, min(1, rawPan))
        switch self {
        case .move:
            return [Grain.tap(amp: 0.32 * s, pan: p, freq: 250)]
        case .click:
            return [Grain(freq: 360, freqEnd: 190, duration: 0.04, attack: 0.001, decay: 0.012, amp: 0.62 * s, pan: p, noise: 0.3)]
        case .shift:
            return [Grain(freq: 420, freqEnd: 300, duration: 0.03, attack: 0.001, decay: 0.006, amp: 0.5 * s, pan: p, noise: 0.35)]
        }
    }
    package func render(strength: Double, pan: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength, pan: pan), seed: 47))
    }
}

extension Names {
    /// CFG-CORE · 音圈: the keyboard's own cues (each also an event of the same name), and its moments on the web
    /// layer's cues: open and close lift and sink like the layer's, the top and bottom rows knock like its walls, and
    /// 中/英 with no input method to switch to is its refusal.
    package static let padKeyboard = Names(
        cues: PadKeyboardCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength, pan: $0.pan) } },
        events: PadKeyboardCue.allCases.map { .init(name: $0.event, cue: $0.event) } + [
            .init(name: "keyboard-open", cue: "web-open"),
            .init(name: "keyboard-close", cue: "web-close"),
            .init(name: "keyboard-wall", cue: "web-wall"),
            .init(name: "keyboard-deny", cue: "web-deny"),
            // KBD-SHIFT: the emoji page and back, and its categories, feel as the web layer's pages and sections do.
            .init(name: "keyboard-page", cue: "web-page"),
            .init(name: "keyboard-section", cue: "web-section"),
            // KBD-SHIFT 补: the right stick pushed the panel against a side of the screen.
            .init(name: "keyboard-edge", cue: "web-edge"),
            // KBD-MORE: 中 and 英 (a drawer in, out), a size step (the ratchet) and a word deleted (the snap).
            .init(name: "keyboard-lang-zh", cue: "web-drawer-in"),
            .init(name: "keyboard-lang-en", cue: "web-drawer-out"),
            .init(name: "keyboard-size", cue: "web-ratchet"),
            .init(name: "keyboard-word", cue: "web-snap"),
        ])
}
