import Foundation

// AC-CORE: moved from LightStates.swift (`light.states` in the configuration are looks); the states stay in the App.
/// How one light state looks: its color, its effect with that effect's numbers, how long it shows (notice states) and
/// its pattern on the five player lights. A nil color, effect or pattern means "the next state on, in priority order"
/// (CFG-CORE's rule, unchanged): `listening` only breathes faster and keeps whatever color is under it.
package struct LightLook: Equatable {
    package enum Effect: String, CaseIterable {
        /// Brightness `max`.
        case solid
        /// Brightness `min`…`max` on a sine of `period` seconds; `max` while `light.breathe` is off.
        case breathe
        /// Brightness follows the voice: `min + (max - min) * level^curve`.
        case reactive
        /// `max` for `duty` of each `period`, `min` for the rest (not affected by `light.breathe`).
        case blink
    }
    package var color: LightRGB?
    package var effect: Effect?
    package var period = 4.0
    package var min = 0.2, max = 1.0
    package var curve = 1.4
    package var duty = 0.5
    /// Notice states only (`LightBarState.timed`): how long the state stays on. nil: as long as its cause (an agent
    /// notice lasts as long as its voice-coil cue).
    package var duration: Double?
    /// Bits 0…4 are the five player lights from the left; nil: the next state's.
    package var player: UInt8?

    package static func solid(_ color: LightRGB, player: UInt8? = nil) -> Self { .init(color: color, effect: .solid, player: player) }

    /// The brightness this effect gives at `now` (0…1).
    package func scale(at now: Double, level: Float?, breathe: Bool) -> Float {
        switch effect ?? .solid {
        case .solid: return Float(max)
        case .breathe:
            return breathe ? Float(min + (max - min) * (0.5 + 0.5 * sin(2 * .pi * now / period))) : Float(max)
        case .reactive:
            return Float(min) + Float(max - min) * Float(pow(Double(Swift.min(1, Swift.max(0, level ?? 0))), curve))
        case .blink:
            let phase = (now / period).truncatingRemainder(dividingBy: 1)
            return Float((phase < 0 ? phase + 1 : phase) < duty ? max : min)
        }
    }
    package init(color: LightRGB? = nil, effect: Effect? = nil, period: Double = 4.0, min: Double = 0.2, max: Double = 1.0, curve: Double = 1.4, duty: Double = 0.5, duration: Double? = nil, player: UInt8? = nil) { self.color = color; self.effect = effect; self.period = period; self.min = min; self.max = max; self.curve = curve; self.duty = duty; self.duration = duration; self.player = player }
}
