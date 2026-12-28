import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

extension Names {
    /// CFG-CORE · 技能轮 (WHEEL): the wheel's events. Pick and folder play the current feel's tick (TSK-WHEEL R8),
    /// panned to the droplet, as shipped. CFG-WHEEL adds the other moments, on the web layer's matching cues (the
    /// same family of short lifts and taps): open, back (a tick, like moving), fire (activate), cancel (close).
    package static let wheel = Names(events: [
        .init(name: "wheel-open", cue: "web-open"),
        .init(name: "wheel-pick", cue: "tick"),
        .init(name: "wheel-folder", cue: "tick"),
        .init(name: "wheel-back", cue: "tick"),
        .init(name: "wheel-fire", cue: "web-activate"),
        .init(name: "wheel-cancel", cue: "web-close"),
    ])
}
