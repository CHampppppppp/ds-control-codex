import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// CFG-CORE · 输入 (INPUT): the names the input domain contributes. CFG-INPUT: `gesture-confirmed`, a hold of a group
/// with no trigger in it reached its time (the system gestures' "已确认"; one with a trigger has the wall instead).
/// PROFILE-VIEW §18: `binding-fired`, a key, combo or touchpad place did its function and that function has no feel
/// of its own (`haptics.bindings`): the light default tap. Switching it off here silences every such function at once.
extension Names {
    package static let input = Names(events: [
        .init(name: "gesture-confirmed", cue: "click", priority: .layer),
        .init(name: "binding-fired", cue: "tick", priority: .layer),
    ])
}
