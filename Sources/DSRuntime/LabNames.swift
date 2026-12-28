// LabNames.swift — LAB-AIRDRAW: the Lab's voice-coil cues (maintainer rule: every new event gets one). Each is an event
// of the same name; the page sends it with `labEvent`. First-pass shapes for tuning on the controller.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum LabCue: String, CaseIterable {
    case strokeStart = "stroke-start", strokeEnd = "stroke-end"
    case ink             // every few centimetres drawn: the pen's grain on paper
    case calibrated      // held still long enough: bias and gravity taken
    case recentre        // the cursor back to the origin
    case undo, clear
    case mode            // tracking mode or brush changed
    case view            // the sticks turning or moving the view: a detent every 15° or so
    // LAB-DICE: the page sends each with a gain that follows how hard the hit was. The two hits are normally made of
    // a material the page names (glass dice, a metal coin: `LabImpact`); these shapes are what plays without one.
    case diceHit = "dice-hit"        // a die or coin on the box: a woody knock
    case diceClack = "dice-clack"    // two of them against each other: shorter and brighter
    case diceSettle = "dice-settle"  // everything at rest: the result can be read
    case diceThrow = "dice-throw"    // a throw from the button
    case diceRoll = "dice-roll"      // one grain of rolling or sliding along the box; the page sends them faster the faster it goes
    case diceCrit = "dice-crit"      // at rest with every die on its highest face (or every coin the same): a rising flourish
    case diceFumble = "dice-fumble"  // at rest with every die on 1: a sinking thud

    package var event: String { "lab-" + rawValue }
    /// LAB-DICE: a hit that can be made of a material and sounded on the speaker (`LabImpact`).
    package var isHit: Bool { self == .diceHit || self == .diceClack || self == .diceRoll }

    package func render(strength s: Double, pan: Double) -> (L: [Float], R: [Float]) {
        let grains: [Grain]
        switch self {
        case .strokeStart: grains = [Grain(freq: 140, freqEnd: 260, duration: 0.05, attack: 0.004, decay: 0.025, amp: 0.45 * s, pan: pan)]
        case .strokeEnd:   grains = [Grain(freq: 240, freqEnd: 120, duration: 0.05, attack: 0.002, decay: 0.025, amp: 0.35 * s, pan: pan)]
        case .ink:         grains = [Grain(freq: 320, freqEnd: 280, duration: 0.012, attack: 0.001, decay: 0.004, amp: 0.22 * s, pan: pan, noise: 0.5)]
        case .calibrated:  grains = [Grain.tap(amp: 0.35 * s, pan: 0, freq: 260), Grain.tap(amp: 0.4 * s, pan: 0, freq: 360).after(0.08)]
        case .recentre:    grains = [Grain(freq: 300, freqEnd: 150, duration: 0.08, attack: 0.004, decay: 0.04, amp: 0.4 * s, pan: 0)]
        case .undo:        grains = [Grain(freq: 260, freqEnd: 160, duration: 0.07, attack: 0.005, decay: 0.04, amp: 0.35 * s, pan: 0)]
        case .clear:       grains = [Grain(freq: 200, freqEnd: 60, duration: 0.16, attack: 0.005, decay: 0.09, amp: 0.5 * s, pan: 0, noise: 0.3)]
        case .mode:        grains = [Grain.tap(amp: 0.3 * s, pan: 0, freq: 220)]
        case .view:        grains = [Grain(freq: 180, freqEnd: 160, duration: 0.01, attack: 0.001, decay: 0.004, amp: 0.18 * s, pan: pan)]
        case .diceHit:     grains = [Grain(freq: 190, freqEnd: 150, duration: 0.07, attack: 0.0015, decay: 0.018, amp: 0.6 * s, pan: pan, noise: 0.35)]
        case .diceClack:   grains = [Grain(freq: 330, freqEnd: 300, duration: 0.04, attack: 0.001, decay: 0.009, amp: 0.5 * s, pan: pan, noise: 0.25)]
        case .diceSettle:  grains = [Grain.tap(amp: 0.3 * s, pan: 0, freq: 240), Grain.tap(amp: 0.38 * s, pan: 0, freq: 320).after(0.07)]
        case .diceThrow:   grains = [Grain(freq: 110, freqEnd: 220, duration: 0.09, attack: 0.01, decay: 0.05, amp: 0.45 * s, pan: 0)]
        case .diceRoll:    grains = [Grain(freq: 210, freqEnd: 190, duration: 0.014, attack: 0.001, decay: 0.004, amp: 0.3 * s, pan: pan, noise: 0.55)]
        case .diceCrit:    grains = [Grain.tap(amp: 0.4 * s, pan: 0, freq: 220), Grain.tap(amp: 0.45 * s, pan: 0, freq: 290).after(0.07),
                                     Grain(freq: 360, freqEnd: 420, duration: 0.16, attack: 0.004, decay: 0.07, amp: 0.55 * s, pan: 0, partial: 2.4).after(0.14)]
        case .diceFumble:  grains = [Grain(freq: 150, freqEnd: 55, duration: 0.22, attack: 0.004, decay: 0.11, amp: 0.6 * s, pan: 0, noise: 0.15)]
        }
        return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains, seed: 29))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}

extension Names {
    package static let lab = Names(
        cues: LabCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength, pan: $0.pan) } },
        events: LabCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}
