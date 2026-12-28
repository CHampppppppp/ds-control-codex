// GO-5: what each line of a `dsctl go` run feels like, so a run reads as a
// phrase and not the same tap 48 times. One feel per kind of action, and nothing else: a step the small state machine
// runs feels exactly like the same line written on its own (maintainer, 2026-12-20).
//
// Every cue here is a short grain sequence rendered as PCM, so it plays the same over USB audio and Bluetooth. The ones
// that last (the slide between targets, typing) are played one grain at a time by the run (state/PickGoFeel.swift),
// like the drag's friction grains. The drag's own four (grab, grain, drop, break) are GO-6's, in
// AgentPickDragHaptics.swift; `m` keeps `web-menu`, `s` keeps the scroll ratchet.
//
// All are new lengths: they are measured on the accelerometer bench over USB and Bluetooth before they are called done
// (CLAUDE.md).
import Foundation
import VoiceCoil

extension AgentPickCue {
    /// The cues of a `go` run that follow the target's side.
    package static let goFollowsPan: Set<AgentPickCue> = [
        .goBreak, .goSlide, .goPress, .goOpen, .goStepUp, .goStepDown, .goWipe, .goGrain, .goKey, .goKeyMod,
        .goBeat, .goDing, .goLook, .goSkip,
    ]

    /// A `go` run's cues; nil for every other cue.
    package func goGrains(strength s: Double, pan p: Double) -> [Grain]? {
        if let run = goRunGrains(strength: s, pan: p) { return run }
        if let verb = goVerbGrains(strength: s, pan: p) { return verb }
        return goReadGrains(strength: s, pan: p)
    }

    /// The whole run: it begins, it ends, it breaks.
    private func goRunGrains(strength s: Double, pan p: Double) -> [Grain]? {
        switch self {
        case .goStart:
            // One rising lift: "a series follows".
            return [Grain(freq: 170, freqEnd: 290, duration: 0.08, attack: 0.012, decay: 0.05, amp: 0.50 * s, pan: 0, noise: 0.04)]
        case .goDone:
            // Two closing notes, the second lower and longer: "that was all".
            return [
                Grain(freq: 300, freqEnd: 285, duration: 0.045, attack: 0.003, decay: 0.03, amp: 0.44 * s, pan: 0),
                Grain(freq: 225, freqEnd: 205, duration: 0.07, attack: 0.003, decay: 0.05, amp: 0.50 * s, pan: 0).at(0.09),
            ]
        case .goBreak:
            // Stuck: a dull blocked knock with grit, on the side of the line it broke on.
            return [
                Grain(freq: 140, freqEnd: 105, duration: 0.06, attack: 0.002, decay: 0.04, amp: 0.66 * s, pan: p, noise: 0.24),
                Grain.thump(amp: 0.40 * s, pan: p, freq: 90).at(0.05),
            ]
        default:
            return nil
        }
    }

    /// The lines that change something.
    private func goVerbGrains(strength s: Double, pan p: Double) -> [Grain]? {
        switch self {
        case .goSlide:
            // One grain of the slide between targets: soft, smooth, a little grit; the run walks it across.
            return [Grain(freq: 230, freqEnd: 215, duration: 0.014, attack: 0.003, decay: 0.008, amp: 0.30 * s, pan: p, noise: 0.18)]
        case .goPress:
            // Press: a sink, then the spring back up (two edges).
            return [
                Grain(freq: 200, freqEnd: 140, duration: 0.03, attack: 0.001, decay: 0.018, amp: 0.62 * s, pan: p, noise: 0.06),
                Grain(freq: 230, freqEnd: 300, duration: 0.026, attack: 0.002, decay: 0.016, amp: 0.40 * s, pan: p).at(0.055),
            ]
        case .goOpen:
            // New tab: a pop outwards with the tail lifting.
            return [
                Grain(freq: 210, freqEnd: 250, duration: 0.03, attack: 0.001, decay: 0.018, amp: 0.56 * s, pan: p, noise: 0.10),
                Grain(freq: 280, freqEnd: 420, duration: 0.05, attack: 0.004, decay: 0.034, amp: 0.38 * s, pan: p).at(0.032),
            ]
        case .goStepUp:
            // One gear tooth upwards.
            return [Grain(freq: 220, freqEnd: 330, duration: 0.03, attack: 0.001, decay: 0.018, amp: 0.52 * s, pan: p, noise: 0.08)]
        case .goStepDown:
            // One gear tooth downwards.
            return [Grain(freq: 330, freqEnd: 220, duration: 0.03, attack: 0.001, decay: 0.018, amp: 0.52 * s, pan: p, noise: 0.08)]
        case .goWipe:
            // Fill: the field wiped clean first, a falling rustle.
            return [Grain(freq: 260, freqEnd: 150, duration: 0.06, attack: 0.006, decay: 0.04, amp: 0.42 * s, pan: p, noise: 0.55)]
        case .goGrain:
            // One typed character: a fine grain, lighter than a click.
            return [Grain(freq: 250, freqEnd: 240, duration: 0.01, attack: 0.001, decay: 0.005, amp: 0.30 * s, pan: p, noise: 0.30)]
        case .goKey:
            // One key combination: a keycap.
            return [Grain(freq: 280, freqEnd: 240, duration: 0.024, attack: 0.001, decay: 0.014, amp: 0.54 * s, pan: p, noise: 0.12)]
        case .goKeyMod:
            // A combination with a modifier held: the keycap over a low layer.
            return [
                Grain(freq: 110, freqEnd: 100, duration: 0.05, attack: 0.004, decay: 0.03, amp: 0.40 * s, pan: p),
                Grain(freq: 280, freqEnd: 240, duration: 0.024, attack: 0.001, decay: 0.014, amp: 0.54 * s, pan: p, noise: 0.12).at(0.008),
            ]
        case .goClip:
            // Clipboard: a clip, two touches closing in from both sides to the middle.
            return [
                Grain.tap(amp: 0.30 * s, pan: -0.8, freq: 240),
                Grain.tap(amp: 0.30 * s, pan: 0.8, freq: 240),
                Grain(freq: 260, freqEnd: 230, duration: 0.03, attack: 0.001, decay: 0.018, amp: 0.56 * s, pan: 0, noise: 0.08).at(0.05),
            ]
        default:
            return nil
        }
    }

    /// The lines that change nothing (and the passed-over line).
    private func goReadGrains(strength s: Double, pan p: Double) -> [Grain]? {
        switch self {
        case .goBeat:
            // Waiting for something to show: a light heartbeat (lub-dub).
            return [
                Grain(freq: 120, freqEnd: 110, duration: 0.04, attack: 0.006, decay: 0.026, amp: 0.34 * s, pan: p),
                Grain(freq: 110, freqEnd: 100, duration: 0.035, attack: 0.006, decay: 0.022, amp: 0.24 * s, pan: p).at(0.14),
            ]
        case .goDing:
            // It showed: a bright ding.
            return [Grain(freq: 360, freqEnd: 350, duration: 0.07, attack: 0.002, decay: 0.055, amp: 0.48 * s, pan: p)]
        case .goLook:
            // `?`: a short shutter (two quick clicks).
            return [
                Grain(freq: 300, freqEnd: 260, duration: 0.012, attack: 0.001, decay: 0.006, amp: 0.50 * s, pan: p, noise: 0.20),
                Grain(freq: 260, freqEnd: 220, duration: 0.014, attack: 0.001, decay: 0.007, amp: 0.44 * s, pan: p, noise: 0.20).at(0.03),
            ]
        case .goSkip:
            // A `~` line that failed and was passed over: a soft empty beat.
            return [Grain(freq: 150, freqEnd: 130, duration: 0.05, attack: 0.012, decay: 0.03, amp: 0.26 * s, pan: p, noise: 0.04)]
        default:
            return nil
        }
    }
}

private extension Grain {
    package func at(_ seconds: Double) -> Grain { var g = self; g.delay = seconds; return g }
}
