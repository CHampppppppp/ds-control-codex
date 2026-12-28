import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

extension AgentKind {
    package var preset: String { HapticEvents.shared.cue(for: event) ?? event }
    /// CFG-LIGHT: the color of the state `light.agent.<kind>` points at (by default the state of the same name).
    package var color: LightRGB { Configuration.live.light.look(event).color ?? .init(0,0,0) }
    /// CFG-LIGHT: `light.states.<state>.duration`, when set: how long the notice stays at least (else its cue's length).
    package var lightSeconds: Double? { Configuration.live.light.look(event).duration }
}
