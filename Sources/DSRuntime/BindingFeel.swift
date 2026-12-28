// BindingFeel.swift — PROFILE-VIEW §18：一处按键、组合键或触控板做了它的功能，就播这一处的音圈手感

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// What a place of the keys page (`base.cross`, `macro.l1`, `triggers.hold:cross`) sounds when its function fires:
/// `Configuration.feelSound` (DSConfig, AC-COVER B3: the same answer `dsctl key` and `dsctl try feel` give), played on
/// the voice coils.
package enum BindingFeel {
    package static let event = Configuration.defaultFeelEvent
    package typealias Sound = Configuration.FeelSound

    package static func ownCue(_ action: Configuration.Action) -> Bool { Configuration.ownCue(action) }

    /// What `place` sounds in `configuration` (Global with its App layers) with `app`'s Profile in effect; nil: nothing.
    package static func sound(_ place: String, action: Configuration.Action?, app: String?, in configuration: Configuration) -> Sound? {
        configuration.feelSound(place, action: action, app: app)
    }

    @discardableResult
    package static func play(_ place: String, action: Configuration.Action?, app: String?,
                     in configuration: Configuration = .live, events: HapticEvents = .shared) -> Bool {
        sound(place, action: action, app: app, in: configuration).map { play($0, events: events) } ?? false
    }

    /// Plays a feel on the voice coils (USB audio or the Bluetooth sender).
    @discardableResult
    package static func play(_ sound: Sound, events: HapticEvents = .shared) -> Bool {
        switch sound {
        case .event(let name): return events.emit(name)
        case .cue(let cue, let gain): return events.emit(cue: cue, gain: gain)
        }
    }
}

extension HapticEvents {
    /// PROFILE-VIEW §18: any cue by name (built in or the user's), at the current feel and strength × `gain`, on the
    /// voice coils (USB audio or the Bluetooth sender). Silent while `haptics.enabled` is off or another Mac drives the
    /// controller.
    @discardableResult package func emit(cue name: String, gain: Double, pan: Double = 0) -> Bool {
        guard enabled(), !forwarding() else { return false }
        let (feel, strength) = feel()
        do {
            let sound = try HapticCueRouting.render(cue: name, feel: feel, strength: strength * gain, pan: pan, haptics: haptics(), table: table)
            return playCoils(sound.L, sound.R)
        } catch {
            log("⚠️ 音圈提示 \(name) 放不出来：\(error)")
            return false
        }
    }
}
