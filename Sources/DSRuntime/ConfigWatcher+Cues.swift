// AC-SAFE: the voice-coil cues of the configuration's own events (maintainer rule: every new event gets one; PCM
// grains, so they play over USB audio and the Bluetooth sender alike). First-pass shapes for tuning on the controller.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum ConfigCue: String, CaseIterable {
    case fileLoaded = "config-file-loaded"       // a change in config.json was checked and is running
    case fileRejected = "config-file-rejected"   // a change in config.json was refused; the configuration before it runs
    case resetDone = "config-reset-done"         // the chosen blocks are back to the default
    case factoryResetDone = "factory-reset-done" // 恢复出厂设置 finished (after the confirmation's own `confirm-done`)

    package var event: String { rawValue }
    package func emit() { HapticEvents.shared.emit(event) }

    package func grains(strength s: Double) -> [Grain] {
        switch self {
        case .fileLoaded:
            return [Grain(freq: 180, freqEnd: 260, duration: 0.07, attack: 0.005, decay: 0.045, amp: 0.4 * s, pan: 0)]
        case .fileRejected:
            // Two low knocks falling: "not taken", softer than the confirmation's three-knock `untrusted`.
            return [Grain(freq: 150, freqEnd: 100, duration: 0.07, attack: 0.005, decay: 0.05, amp: 0.45 * s, pan: 0),
                    Grain(freq: 120, freqEnd: 75, duration: 0.09, attack: 0.005, decay: 0.06, amp: 0.45 * s, pan: 0).after(0.12)]
        case .resetDone:
            return [Grain(freq: 260, freqEnd: 180, duration: 0.06, attack: 0.004, decay: 0.04, amp: 0.4 * s, pan: 0),
                    Grain(freq: 180, freqEnd: 180, duration: 0.08, attack: 0.004, decay: 0.05, amp: 0.4 * s, pan: 0).after(0.08)]
        case .factoryResetDone:
            // A long settle downwards: everything is back where it started.
            return [Grain(freq: 330, freqEnd: 110, duration: 0.32, attack: 0.02, decay: 0.2, amp: 0.5 * s, pan: 0)]
        }
    }
    package func render(strength: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength), seed: 41))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}

extension Names {
    /// CFG-CORE · 音圈: the configuration's cues (AC-SAFE), each also an event of the same name.
    package static let configSafety = Names(
        cues: ConfigCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: ConfigCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}
