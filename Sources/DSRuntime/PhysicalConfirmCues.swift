// PICK-GUARD: the physical confirmation's voice-coil cues (maintainer rule: every new event gets one; PCM grains, so
// they play over USB audio and the Bluetooth sender alike). First-pass shapes for tuning on the controller.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum PhysicalConfirmCue: Equatable, CaseIterable {
    case start              // a request began: the gesture is wanted
    case hold(Int)          // the hold reached 1/4, 2/4, 3/4: each a little stronger and higher
    case restart            // something left the range: the hold starts over
    case cancel             // given up, timed out, the controller went, or unavailable
    case untrusted          // the hold ended but a check failed
    case done               // confirmed
    // N2 · turning the stillness guard off (AgentPermissions): each warning has its own alarm, more urgent
    // each step; the run voided (the guard stays on); the guard turned off.
    case warning(Int)
    case guardKept
    case guardOff

    package static let allCases: [PhysicalConfirmCue] = [.start, .hold(1), .hold(2), .hold(3), .restart, .cancel, .untrusted, .done,
                                  .warning(1), .warning(2), .warning(3), .guardKept, .guardOff]

    package var event: String {
        switch self {
        case .start: "confirm-start"
        case .hold(let step): "confirm-hold-\(step)"
        case .restart: "confirm-restart"
        case .cancel: "confirm-cancel"
        case .untrusted: "confirm-untrusted"
        case .done: "confirm-done"
        case .warning(let step): "confirm-guard-warning-\(step)"
        case .guardKept: "confirm-guard-kept"
        case .guardOff: "confirm-guard-off"
        }
    }

    package func grains(strength s: Double) -> [Grain] {
        switch self {
        case .start:
            return [Grain(freq: 110, freqEnd: 200, duration: 0.14, attack: 0.04, decay: 0.08, amp: 0.45 * s, pan: 0)]
        case .hold(let step):
            let rise = Double(min(max(step, 1), 3))
            return [Grain(freq: 150 + 50 * rise, freqEnd: 170 + 50 * rise, duration: 0.05, attack: 0.004, decay: 0.03,
                          amp: (0.2 + 0.12 * rise) * s, pan: 0)]
        case .restart:
            return [Grain.thump(amp: 0.4 * s, pan: 0, freq: 80)]
        case .cancel:
            return [Grain(freq: 200, freqEnd: 80, duration: 0.14, attack: 0.01, decay: 0.07, amp: 0.45 * s, pan: 0)]
        case .untrusted:
            return [Grain.thump(amp: 0.5 * s, pan: 0, freq: 70), Grain.thump(amp: 0.5 * s, pan: 0, freq: 70).after(0.12),
                    Grain.thump(amp: 0.5 * s, pan: 0, freq: 70).after(0.24)]
        case .done:
            return [Grain(freq: 220, freqEnd: 330, duration: 0.08, attack: 0.005, decay: 0.05, amp: 0.5 * s, pan: 0),
                    Grain(freq: 330, freqEnd: 440, duration: 0.12, attack: 0.005, decay: 0.08, amp: 0.55 * s, pan: 0).after(0.09)]
        case .warning(let step):
            // After the start chirp (0.14 s): an alarm of falling pairs. Step 1 two, step 2 three, step 3 four,
            // lower and closer together each step, so each warning feels different and worse.
            let n = min(max(step, 1), 3)
            let gap = 0.15 - 0.025 * Double(n - 1), top = 260 - 30 * Double(n - 1)
            return (0...n).map { i in
                Grain(freq: top, freqEnd: top * 0.55, duration: 0.09, attack: 0.004, decay: 0.05,
                      amp: (0.5 + 0.08 * Double(n)) * s, pan: i.isMultiple(of: 2) ? -0.35 : 0.35).after(0.18 + gap * Double(i))
            }
        case .guardKept:
            // After the cancel slide: one firm low thump, then a settling rise: void, the guard is still on.
            return [Grain.thump(amp: 0.55 * s, pan: 0, freq: 70).after(0.2),
                    Grain(freq: 120, freqEnd: 180, duration: 0.12, attack: 0.01, decay: 0.08, amp: 0.4 * s, pan: 0).after(0.34)]
        case .guardOff:
            // After the done chime: a long, low, falling growl: protection is gone.
            return [Grain(freq: 150, freqEnd: 60, duration: 0.42, attack: 0.02, decay: 0.3, amp: 0.6 * s, pan: 0).after(0.25)]
        }
    }
    package func render(strength: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength), seed: 37))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}

extension Names {
    /// CFG-CORE · 音圈: the physical confirmation's cues, each also an event of the same name.
    package static let physicalConfirm = Names(
        cues: PhysicalConfirmCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: PhysicalConfirmCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}
