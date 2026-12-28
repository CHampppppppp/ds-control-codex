// AC-CLI: the voice-coil cues of an Agent's writes (maintainer rule: every new event gets one; PCM grains, so they play
// over USB audio and the Bluetooth sender alike). Queries and `plan` stay silent. First-pass shapes for tuning.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum ToolCue: String, CaseIterable {
    /// An Agent's write was written and loaded (not a duplicate, not unchanged).
    case commit = "tool-commit"
    /// An Agent's write was refused (human-only, stale, a check said no).
    case refused = "tool-refused"

    package func grains(strength s: Double) -> [Grain] {
        switch self {
        case .commit:
            // Lighter than confirm-done: two short rising grains.
            var second = Grain(freq: 260, freqEnd: 340, duration: 0.05, attack: 0.004, decay: 0.03, amp: 0.32 * s, pan: 0)
            second.delay = 0.07
            return [Grain(freq: 180, freqEnd: 260, duration: 0.05, attack: 0.004, decay: 0.03, amp: 0.3 * s, pan: 0), second]
        case .refused:
            // One thump fewer and lighter than confirm-untrusted.
            var second = Grain.thump(amp: 0.38 * s, pan: 0, freq: 75)
            second.delay = 0.11
            return [Grain.thump(amp: 0.38 * s, pan: 0, freq: 75), second]
        }
    }
    package func render(strength: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength), seed: 41))
    }
}

extension Names {
    /// AC-CLI · 音圈: the Agent write cues, each also an event of the same name.
    package static let tool = Names(
        cues: ToolCue.allCases.map { cue in .grains(cue.rawValue) { cue.render(strength: $0.strength) } },
        events: ToolCue.allCases.map { .init(name: $0.rawValue, cue: $0.rawValue) })
}
