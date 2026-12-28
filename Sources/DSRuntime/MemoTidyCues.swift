// AC-COVER B10: the voice-coil cues of 录完自动整理 (maintainer rule: every new event gets one; PCM grains, so they play
// over USB audio and the Bluetooth sender alike). First-pass shapes for tuning on the controller.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum MemoTidyCue: String, CaseIterable {
    case tidied = "memo-tidied"          // the Agent wrote the tidied note (`memo write --tidied`)
    case failed = "memo-tidy-failed"     // the Agent ended without writing it (timed out, failed, not found)

    package var event: String { rawValue }
    package func emit() { HapticEvents.shared.emit(event) }

    package func grains(strength s: Double) -> [Grain] {
        switch self {
        case .tidied:
            // Two light taps rising: put in order.
            return [Grain(freq: 220, freqEnd: 260, duration: 0.05, attack: 0.004, decay: 0.035, amp: 0.35 * s, pan: 0),
                    Grain(freq: 300, freqEnd: 340, duration: 0.06, attack: 0.004, decay: 0.04, amp: 0.4 * s, pan: 0).after(0.09)]
        case .failed:
            // One low knock falling, then a short buzz: it did not happen, and needs a look.
            return [Grain(freq: 140, freqEnd: 90, duration: 0.09, attack: 0.005, decay: 0.06, amp: 0.45 * s, pan: 0),
                    Grain(freq: 110, freqEnd: 110, duration: 0.12, attack: 0.01, decay: 0.08, amp: 0.3 * s, pan: 0).after(0.14)]
        }
    }
    package func render(strength: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength), seed: 43))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}

extension Names {
    /// CFG-CORE · 音圈: 录完自动整理's cues (AC-COVER B10), each also an event of the same name.
    package static let memoTidy = Names(
        cues: MemoTidyCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: MemoTidyCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}
