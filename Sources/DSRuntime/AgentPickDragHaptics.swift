// GO-6: what a drag feels like. A firm low grab when the button goes down; while
// it moves, short friction grains, played one at a time by the drag (state/PickDrag.swift) with the pan walking from
// the source's side to the target's and closer together the faster it goes; a dull drop when it lets go. A cancelled
// drag has no drop: a break instead (a snapped, falling knock).
//
// All four are new lengths: they are measured on the accelerometer bench over USB and Bluetooth before they are called
// done (CLAUDE.md).
import Foundation
import VoiceCoil

extension AgentPickCue {
    /// The drag's cues; nil for every other cue.
    package func dragGrains(strength s: Double, pan p: Double) -> [Grain]? {
        switch self {
        case .dragGrab:
            // A solid low catch with a little grit, then a short seat: "got it".
            return [
                Grain(freq: 150, freqEnd: 120, duration: 0.05, attack: 0.002, decay: 0.032, amp: 0.66 * s, pan: p, noise: 0.14),
                Grain.thump(amp: 0.42 * s, pan: p, freq: 100).later(0.045),
            ]
        case .dragGrain:
            // One grain of friction: short, noisy, in the coils' strong band, lighter than a click.
            return [Grain(freq: 205, freqEnd: 190, duration: 0.012, attack: 0.001, decay: 0.006, amp: 0.34 * s, pan: p, noise: 0.45)]
        case .dragDrop:
            // Landing: a soft falling contact and a dull thud.
            return [
                Grain(freq: 190, freqEnd: 130, duration: 0.04, attack: 0.003, decay: 0.026, amp: 0.44 * s, pan: p, noise: 0.10),
                Grain.thump(amp: 0.60 * s, pan: p, freq: 85).later(0.04),
            ]
        case .dragBreak:
            // Snapped: a sharp high cut falling away, no landing.
            return [
                Grain(freq: 340, freqEnd: 140, duration: 0.04, attack: 0.001, decay: 0.024, amp: 0.56 * s, pan: p, noise: 0.30),
                Grain(freq: 150, freqEnd: 110, duration: 0.03, attack: 0.002, decay: 0.02, amp: 0.30 * s, pan: p, noise: 0.20).later(0.07),
            ]
        default:
            return nil
        }
    }
}

private extension Grain {
    package func later(_ seconds: Double) -> Grain { var g = self; g.delay = seconds; return g }
}
