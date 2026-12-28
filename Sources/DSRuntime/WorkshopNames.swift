// WorkshopNames.swift — CFG-REMIND: Workshop's voice-coil cues. Every action on the page has one (maintainer rule: every
// new event gets a voice-coil cue). Each is an event of the same name; the page sends it with `workshopEvent`. First-pass
// shapes, short and told apart from each other, for tuning on the controller.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum WorkshopCue: String, CaseIterable {
    case select          // a selection was made
    case split           // cut in two at the playhead
    case cut             // kept or deleted the selection
    case splice          // a piece joined the end, or moved
    case remove          // a piece deleted
    case undo            // undo / redo
    case recordStart = "record-start", recordStop = "record-stop"
    case saved, saveFailed = "save-failed"
    case tooLong = "too-long"   // the voice just went over 20 s
    case open, play, stop
    case tool            // another Workshop tool opened

    package var event: String { "workshop-" + rawValue }

    package func render(strength s: Double) -> (L: [Float], R: [Float]) {
        let grains: [Grain]
        switch self {
        case .select:      grains = [Grain.tap(amp: 0.35 * s, pan: 0, freq: 240)]
        case .split:       grains = [Grain(freq: 380, freqEnd: 200, duration: 0.03, attack: 0.001, decay: 0.01, amp: 0.6 * s, pan: 0, noise: 0.35)]
        case .cut:         grains = [Grain.tap(amp: 0.45 * s, pan: 0, freq: 300), Grain.thump(amp: 0.35 * s, pan: 0, freq: 90).after(0.05)]
        case .splice:      grains = [Grain.tap(amp: 0.3 * s, pan: -0.5, freq: 220), Grain.tap(amp: 0.35 * s, pan: 0.5, freq: 260).after(0.07)]
        case .remove:      grains = [Grain(freq: 200, freqEnd: 70, duration: 0.12, attack: 0.005, decay: 0.07, amp: 0.5 * s, pan: 0)]
        case .undo:        grains = [Grain(freq: 260, freqEnd: 160, duration: 0.07, attack: 0.005, decay: 0.04, amp: 0.35 * s, pan: 0)]
        case .recordStart: grains = [Grain(freq: 90, freqEnd: 200, duration: 0.14, attack: 0.03, decay: 0.08, amp: 0.55 * s, pan: 0),
                                     Grain.tap(amp: 0.35 * s, pan: 0, freq: 280).after(0.13)]
        case .recordStop:  grains = [Grain(freq: 200, freqEnd: 80, duration: 0.14, attack: 0.01, decay: 0.08, amp: 0.5 * s, pan: 0)]
        case .saved:       grains = [Grain.tap(amp: 0.4 * s, pan: 0, freq: 220), Grain.tap(amp: 0.45 * s, pan: 0, freq: 300).after(0.09),
                                     Grain.tap(amp: 0.5 * s, pan: 0, freq: 380).after(0.18)]
        case .saveFailed:  grains = [Grain.thump(amp: 0.6 * s, pan: 0, freq: 70), Grain.thump(amp: 0.6 * s, pan: 0, freq: 60).after(0.16)]
        case .tooLong:     grains = (0..<3).map { Grain.thump(amp: 0.5 * s, pan: 0, freq: 80).after(Double($0) * 0.09) }
        case .open:        grains = [Grain.tap(amp: 0.35 * s, pan: 0, freq: 180), Grain.tap(amp: 0.25 * s, pan: 0, freq: 360).after(0.06)]
        case .play:        grains = [Grain(freq: 160, freqEnd: 320, duration: 0.06, attack: 0.01, decay: 0.03, amp: 0.3 * s, pan: 0)]
        case .stop:        grains = [Grain.thump(amp: 0.3 * s, pan: 0, freq: 110)]
        case .tool:        grains = [Grain(freq: 120, freqEnd: 240, duration: 0.09, attack: 0.02, decay: 0.05, amp: 0.4 * s, pan: 0)]
        }
        return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains, seed: 17))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}

extension Names {
    package static let workshop = Names(
        cues: WorkshopCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: WorkshopCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}
