import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// CFG-CORE · 提醒 (REMIND): each reminder kind's voice-coil cue (`reminder-<kind>`, the shapes in `ReminderCues`) and the
/// event that opens that reminder (same name). The reminder service plays it with `HapticEvents.shared.emitTimed`, so
/// the voice starts after it.
///
/// CFG-REMIND: plus `reminder-custom`, the cue a new item starts with (a soft two-note chime, told apart from the four).
/// Every item opens with `reminder-<id>`: the built-in four are events in the table, so a later event table can retune
/// them; a user's own item plays the cue it names (`HapticEvents.reminderCue`).
extension Names {
    package static let reminders = Names(
        cues: ReminderKind.allCases.map { kind in .grains("reminder-" + kind.rawValue) { ReminderCues.cue(kind, strength: $0.strength) } }
            + [.grains(ReminderItem.defaultCue) { ReminderCues.custom(strength: $0.strength) }],
        events: ReminderKind.allCases.map { .init(name: "reminder-" + $0.rawValue, cue: "reminder-" + $0.rawValue) }
            + [.init(name: ReminderItem.defaultCue, cue: ReminderItem.defaultCue)])
}

/// The voice-coil cue that opens each reminder: its own shape per kind, so it is told apart before the voice starts.
package enum ReminderCues {
    package static func cue(_ kind: ReminderKind, strength: Double) -> (L: [Float], R: [Float]) {
        let s = strength
        let grains: [Grain]
        switch kind {
        case .batteryLow, .batteryCritical:
            // Sinking: two low pulses, each a little lower; three when it is critical.
            let count = kind == .batteryCritical ? 3 : 2
            grains = (0..<count).map { i in
                Grain(freq: 120 - Double(i) * 25, freqEnd: 70 - Double(i) * 10, duration: 0.16, attack: 0.01, decay: 0.09,
                      amp: 0.75 * s, pan: 0, delay: Double(i) * 0.24)
            }
        case .water:
            // A drop: a bright tick, and its smaller echo.
            grains = [Grain(freq: 320, freqEnd: 180, duration: 0.07, attack: 0.002, decay: 0.025, amp: 0.6 * s, pan: 0),
                      Grain(freq: 260, freqEnd: 150, duration: 0.06, attack: 0.002, decay: 0.02, amp: 0.35 * s, pan: 0, delay: 0.16)]
        case .stand:
            // Getting up: three pulses rising in pitch.
            grains = (0..<3).map { i in
                Grain(freq: 80 + Double(i) * 50, freqEnd: 110 + Double(i) * 60, duration: 0.12, attack: 0.01, decay: 0.07,
                      amp: (0.45 + Double(i) * 0.12) * s, pan: 0, delay: Double(i) * 0.18)
            }
        }
        return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains, seed: 11))
    }
}

extension ReminderCues {
    /// Two soft notes, up a fourth.
    package static func custom(strength s: Double) -> (L: [Float], R: [Float]) {
        let grains = [Grain(freq: 150, freqEnd: 150, duration: 0.11, attack: 0.015, decay: 0.07, amp: 0.5 * s, pan: 0),
                      Grain(freq: 200, freqEnd: 200, duration: 0.14, attack: 0.015, decay: 0.09, amp: 0.55 * s, pan: 0, delay: 0.17)]
        return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains, seed: 13))
    }
}

extension ReminderItem {
    /// The cues the page offers for an item: the reminder ones first, then every other cue.
    package static var cueChoices: [String] {
        let all = Names.table.cues.keys.sorted()
        return all.filter { $0.hasPrefix("reminder-") } + all.filter { !$0.hasPrefix("reminder-") }
    }
}

extension HapticEvents {
    /// A cue by name, as `emitTimed` plays an event's.
    package func playCue(_ name: String, pan: Double = 0) -> Double? {
        guard let cue = table.cues[name] else { log("⚠️ 未知的音圈提示：\(name)"); return nil }
        switch cue.kind {
        case .preset:
            return playPreset(cue.name, .layer) ? 0 : nil
        case .grains(let render):
            guard enabled(), !forwarding() else { return nil }
            let (feel, strength) = feel()
            let sound = render(.init(feel: feel, strength: strength, pan: pan))
            return playCoils(sound.L, sound.R) ? Double(sound.L.count) / 48_000 : nil
        }
    }
}
