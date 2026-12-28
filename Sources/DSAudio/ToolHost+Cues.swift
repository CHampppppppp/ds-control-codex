import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B4: `dsctl try cue` / `try event` play a cue as a draft defines it (not saved) on the voice coils, USB audio
/// or the Bluetooth sender; `dsctl try trigger` puts an effect on the triggers for a few seconds, then hands them back
/// to what they rest at.
extension StoreToolHost: CLICueTrying, CLITriggerTrying {
    package func playCue(_ name: String, gain: Double, haptics: Configuration.Haptics) -> Bool {
        HapticEvents.shared.emit(cue: name, gain: gain, haptics: haptics)
    }

    package func tryTrigger(_ effect: TriggerZoneEffect, sides: Set<String>, seconds: Double) -> Bool {
        guard Self.controller.free() else { return false }
        TriggerTrial.start(effect, sides: sides, seconds: seconds)
        return true
    }
}

/// One trial at a time: a later `try trigger` replaces the effect and the time, and only the last one's timer ends it.
package enum TriggerTrial {
    private static var token = 0
    package static func start(_ effect: TriggerZoneEffect, sides: Set<String>, seconds: Double) {
        token += 1
        let mine = token
        // A side not tried is stopped too, so an earlier trial on it does not linger.
        StoreToolHost.controller.haptics()?.audition(left: .some(sides.contains("L2") ? effect : nil), right: .some(sides.contains("R2") ? effect : nil))
        AppEngine.loop.schedule(after: seconds) {
            guard mine == token else { return }
            StoreToolHost.controller.haptics()?.audition(left: .some(nil), right: .some(nil))
        }
    }
}

extension HapticEvents {
    /// A cue by name as `haptics` defines it (a draft's cues and materials), at the current feel and strength × `gain`.
    package func emit(cue name: String, gain: Double, haptics: Configuration.Haptics) -> Bool {
        guard enabled(), !forwarding() else { return false }
        let (feel, strength) = feel()
        do {
            let sound = try HapticCueRouting.render(cue: name, feel: feel, strength: strength * gain, pan: 0, haptics: haptics, table: table)
            return playCoils(sound.L, sound.R)
        } catch {
            log("⚠️ 音圈提示 \(name) 放不出来：\(error)")
            return false
        }
    }
}
