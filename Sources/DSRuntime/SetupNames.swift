// SetupNames.swift — CFG-SETUP: voice-coil cues for exporting, importing and restoring a Setup (maintainer rule: every
// new event gets a voice-coil cue). The App plays them itself when each step ends, so they work from the controller and
// over Bluetooth like every other cue. First-pass shapes for tuning on the controller.

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum SetupCue: String, CaseIterable {
    case exported        // a package was written
    case preview         // a package was opened and checked; the preview is up
    case imported        // the import is in and live
    case restored        // went back to a backup
    case rejected        // the package (or the import) was refused; nothing changed
    case cancelled       // the preview was closed without importing

    package var event: String { "setup-" + rawValue }

    package func render(strength s: Double) -> (L: [Float], R: [Float]) {
        let grains: [Grain]
        switch self {
        case .exported: grains = [Grain.tap(amp: 0.35 * s, pan: -0.4, freq: 240), Grain.tap(amp: 0.4 * s, pan: 0.4, freq: 320).after(0.08)]
        case .preview:  grains = [Grain(freq: 140, freqEnd: 260, duration: 0.08, attack: 0.02, decay: 0.04, amp: 0.4 * s, pan: 0)]
        case .imported: grains = [Grain.tap(amp: 0.4 * s, pan: 0, freq: 200), Grain.tap(amp: 0.45 * s, pan: 0, freq: 280).after(0.09),
                                  Grain.thump(amp: 0.45 * s, pan: 0, freq: 110).after(0.18)]
        case .restored: grains = [Grain(freq: 300, freqEnd: 150, duration: 0.12, attack: 0.01, decay: 0.07, amp: 0.45 * s, pan: 0),
                                  Grain.tap(amp: 0.35 * s, pan: 0, freq: 220).after(0.14)]
        case .rejected: grains = [Grain.thump(amp: 0.6 * s, pan: 0, freq: 70), Grain.thump(amp: 0.6 * s, pan: 0, freq: 60).after(0.16)]
        case .cancelled: grains = [Grain.thump(amp: 0.3 * s, pan: 0, freq: 100)]
        }
        return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains, seed: 23))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}

extension Names {
    package static let setup = Names(
        cues: SetupCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: SetupCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}
