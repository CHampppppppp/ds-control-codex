// PICK-AGENT (design §4.7): dedicated voice-coil cues for Agent screen picking and permission confirmation.
// Rendered as stereo PCM grains so every cue plays identically over USB audio and Bluetooth (never motor-only),
// and sounds distinct from both the user's own `web-*` cues and `AgentStatus` (`agent-done` / `agent-approval` / `agent-error`).

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum AgentPickCue: String, CaseIterable {
    case act = "agent-pick-act"                 // `direct`: Agent acted on an element itself (panned to element)
    case ask = "agent-pick-ask"                 // `confirm` / `guide`: firm triple-knock ("噔噔噔") repeated while waiting
    case approve = "agent-pick-approve"         // User pressed Cross to approve / choose candidate
    case deny = "agent-pick-deny"               // User pressed Circle to deny
    case takeover = "agent-pick-takeover"       // User held Create + Options to abort and take over immediately
    case queued = "agent-pick-queued"           // Request arrived while user's own selection layer was open
    case scroll = "agent-pick-scroll"           // Crisp 5-detent ratchet ("咯噔噔噔") while Agent scrolls a page
    case unconfirmed = "agent-pick-unconfirmed" // Configured permissions are looser than physically confirmed baseline
    case stillnessWarn = "agent-pick-stillness-warn"       // Countdown double-pulse urging the user to pick up the controller
    case stillnessBlocked = "agent-pick-stillness-blocked" // Firm lock-out thump when stillness blocks computer use
    case stillnessResumed = "agent-pick-stillness-resumed" // Crisp rising chime when hand tremor resumes computer use
    case controlOn = "agent-pick-control-on"     // N1: the screen-edge glow comes on (DS Control is now in control)
    case controlOff = "agent-pick-control-off"   // N1: the glow goes out (control is back with the person)
    case targetOn = "agent-pick-target-on"       // N4: an app is bound as the target and gets its glow
    case targetOff = "agent-pick-target-off"     // N4: the target is cleared, or quit
    case front = "agent-pick-front"              // N4: DS Control brings the target app to the front
    case hold = "agent-pick-hold"                // The Agent's next action waits: the person is using the computer
    case release = "agent-pick-release"          // The person has been still: the held action goes ahead
    case handBack = "agent-pick-hand-back"       // A held action is handed back undone (person still busy, or changed it)
    // GO-6 drag (AgentPickDragHaptics.swift): grab on the press, friction grains on the way, drop on the release, and
    // the break that replaces the drop when a drag is cancelled.
    case dragGrab = "agent-pick-drag-grab"
    case dragGrain = "agent-pick-drag-grain"
    case dragDrop = "agent-pick-drag-drop"
    case dragBreak = "agent-pick-drag-break"
    // GO-5 `dsctl go` (AgentPickGoHaptics.swift): one feel per kind of action, the slide between targets, and the run's
    // start, end and break.
    case goStart = "agent-pick-go-start"
    case goDone = "agent-pick-go-done"
    case goBreak = "agent-pick-go-break"
    case goSlide = "agent-pick-go-slide"
    case goPress = "agent-pick-go-press"
    case goOpen = "agent-pick-go-open"
    case goStepUp = "agent-pick-go-step-up"
    case goStepDown = "agent-pick-go-step-down"
    case goWipe = "agent-pick-go-wipe"
    case goGrain = "agent-pick-go-grain"
    case goKey = "agent-pick-go-key"
    case goKeyMod = "agent-pick-go-key-mod"
    case goClip = "agent-pick-go-clip"
    case goBeat = "agent-pick-go-beat"
    case goDing = "agent-pick-go-ding"
    case goLook = "agent-pick-go-look"
    case goSkip = "agent-pick-go-skip"

    package var event: String { rawValue }

    @discardableResult
    package func emit(pan: Double = 0) -> Bool {
        HapticEvents.shared.emit(event, pan: pan)
    }

    package static let followsPan: Set<AgentPickCue> = Set<AgentPickCue>([.act, .ask, .approve, .scroll, .dragGrab, .dragGrain, .dragDrop, .dragBreak])
        .union(goFollowsPan)
    package static let seed: UInt32 = 59
    /// 3 pulses in 1.0 s (0, 1/3, 2/3 s) followed by a 0.5 s rest before the next triplet (1.5 s cycle).
    package static let askPulseOffsets: [Double] = [0, 1.0 / 3.0, 2.0 / 3.0]
    package static let askPulseCycle: Double = 1.5

    package func grains(strength s: Double, pan rawPan: Double = 0) -> [Grain] {
        let p = Self.followsPan.contains(self) ? max(-1, min(1, rawPan)) : 0
        if let drag = dragGrains(strength: s, pan: p) { return drag }
        if let go = goGrains(strength: s, pan: p) { return go }
        switch self {
        case .act:
            // Distinct double-crystal tap: lighter and higher than `web-activate` so the user feels "the Agent tapped there".
            return [
                Grain(freq: 420, freqEnd: 310, duration: 0.032, attack: 0.002, decay: 0.018, amp: 0.48 * s, pan: p, noise: 0.12),
                Grain(freq: 520, freqEnd: 480, duration: 0.028, attack: 0.002, decay: 0.016, amp: 0.36 * s, pan: p).after(0.038),
            ]
        case .ask:
            // Distinct 3-pulse burst over 1.0 s (3 Hz) + 0.5 s rest in `startAskReminderLoop` (1.5 s total cycle),
            // panned to the highlighted element's horizontal screen position in the voice coils' strongest 195–250 Hz band.
            return [
                Grain(freq: 195, freqEnd: 180, duration: 0.068, attack: 0.002, decay: 0.046, amp: 0.74 * s, pan: p, noise: 0.10).after(Self.askPulseOffsets[0]),
                Grain(freq: 215, freqEnd: 200, duration: 0.068, attack: 0.002, decay: 0.046, amp: 0.78 * s, pan: p, noise: 0.10).after(Self.askPulseOffsets[1]),
                Grain(freq: 250, freqEnd: 235, duration: 0.078, attack: 0.002, decay: 0.054, amp: 0.85 * s, pan: p, noise: 0.10).after(Self.askPulseOffsets[2]),
            ]
        case .approve:
            // Crisp confirmation: solid tap followed by a warm rising chime.
            return [
                Grain.tap(amp: 0.45 * s, pan: p, freq: 300),
                Grain(freq: 380, freqEnd: 480, duration: 0.06, attack: 0.004, decay: 0.042, amp: 0.50 * s, pan: p).after(0.05),
            ]
        case .deny:
            // Two firm descending steps: request dismissed cleanly.
            return [
                Grain(freq: 210, freqEnd: 145, duration: 0.055, attack: 0.004, decay: 0.038, amp: 0.46 * s, pan: 0),
                Grain(freq: 150, freqEnd: 95, duration: 0.07, attack: 0.004, decay: 0.048, amp: 0.50 * s, pan: 0).after(0.08),
            ]
        case .takeover:
            // Crisp brake cut + grounded low thump: control is immediately back in the user's hands.
            return [
                Grain(freq: 360, freqEnd: 115, duration: 0.045, attack: 0.001, decay: 0.028, amp: 0.62 * s, pan: 0, noise: 0.28),
                Grain.thump(amp: 0.58 * s, pan: 0, freq: 92).after(0.048),
            ]
        default:
            return stateGrains(strength: s, pan: p)
        }
    }

    /// Waiting, scrolling, held permissions and the stillness guard.
    private func stateGrains(strength s: Double, pan p: Double) -> [Grain] {
        switch self {
        case .queued:
            // Quiet distant double-knock: someone is waiting at the door without interrupting.
            return [
                Grain.tap(amp: 0.26 * s, pan: 0, freq: 235),
                Grain.tap(amp: 0.24 * s, pan: 0, freq: 235).after(0.065),
            ]
        case .scroll:
            // The ratchet ("咯-噔-噔-噔-噔") built from the scroll click (`VoiceCoilHaptics.click`, maintainer 2026-12-08:
            // every scroll is the same clean click, never the old blurred teeth): a firmer catch, then four clicks 60 ms
            // apart, as far apart as the person's own scroll clicks can come.
            var catchClick = VoiceCoilHaptics.click(strength: s, pan: p)
            catchClick.amp = min(1, catchClick.amp * 1.15)
            return [catchClick] + (1...4).map { VoiceCoilHaptics.click(strength: s, pan: p).after(0.06 * Double($0)) }
        case .unconfirmed:
            // Three low cautious pulses: looser permissions in config.json are held until confirmed on the controller.
            return [
                Grain(freq: 130, freqEnd: 120, duration: 0.05, attack: 0.004, decay: 0.035, amp: 0.42 * s, pan: 0),
                Grain(freq: 130, freqEnd: 120, duration: 0.05, attack: 0.004, decay: 0.035, amp: 0.42 * s, pan: 0).after(0.09),
                Grain(freq: 105, freqEnd: 90, duration: 0.07, attack: 0.004, decay: 0.048, amp: 0.48 * s, pan: 0).after(0.18),
            ]
        case .stillnessWarn:
            // Urgent rising double-knock in the voice coils' strongest band: pick up the controller before computer use locks.
            return [
                Grain(freq: 225, freqEnd: 205, duration: 0.062, attack: 0.002, decay: 0.042, amp: 0.72 * s, pan: 0, noise: 0.10),
                Grain(freq: 275, freqEnd: 255, duration: 0.068, attack: 0.002, decay: 0.046, amp: 0.80 * s, pan: 0, noise: 0.10).after(0.11),
            ]
        case .stillnessBlocked:
            // Descending lock-out cadence + low thump: controller stayed still, computer use is now blocked.
            return [
                Grain(freq: 185, freqEnd: 125, duration: 0.068, attack: 0.003, decay: 0.045, amp: 0.74 * s, pan: 0, noise: 0.16),
                Grain.thump(amp: 0.68 * s, pan: 0, freq: 95).after(0.085),
            ]
        case .stillnessResumed:
            // Light rising release chime: hand tremor detected again, computer use unlocked.
            return [
                Grain(freq: 280, freqEnd: 420, duration: 0.062, attack: 0.004, decay: 0.042, amp: 0.48 * s, pan: 0),
            ]
        default:
            return presenceGrains(strength: s)
        }
    }

    /// N1 / N4 cues: the glow coming on and going out, the target's glow, bringing the target forward; and the hold for
    /// the person (collaboration).
    private func presenceGrains(strength s: Double) -> [Grain] {
        switch self {
        case .controlOn:
            // Slow swell in the strong band, then a firm seat: "hands on".
            return [
                Grain(freq: 160, freqEnd: 230, duration: 0.07, attack: 0.03, decay: 0.03, amp: 0.46 * s, pan: 0, noise: 0.06),
                Grain(freq: 240, freqEnd: 225, duration: 0.034, attack: 0.002, decay: 0.022, amp: 0.56 * s, pan: 0).after(0.074),
            ]
        case .controlOff:
            // The swell turned around: a soft fall and a light release.
            return [
                Grain(freq: 230, freqEnd: 150, duration: 0.07, attack: 0.004, decay: 0.05, amp: 0.44 * s, pan: 0, noise: 0.06),
                Grain.tap(amp: 0.22 * s, pan: 0, freq: 140).after(0.08),
            ]
        case .targetOn:
            // Two light rising ticks: "this one".
            return [
                Grain.tap(amp: 0.32 * s, pan: 0, freq: 260),
                Grain.tap(amp: 0.38 * s, pan: 0, freq: 320).after(0.06),
            ]
        case .targetOff:
            // One low soft tick: let go.
            return [Grain.tap(amp: 0.30 * s, pan: 0, freq: 170)]
        case .front:
            // A quick rising slide with grit: something was pulled to the front.
            return [
                Grain(freq: 170, freqEnd: 300, duration: 0.06, attack: 0.006, decay: 0.036, amp: 0.50 * s, pan: 0, noise: 0.18),
                Grain.tap(amp: 0.34 * s, pan: 0, freq: 300).after(0.066),
            ]
        default:
            return holdGrains(strength: s)
        }
    }

    /// Collaboration: the Agent waits for the person, goes ahead, or gives the action back.
    private func holdGrains(strength s: Double) -> [Grain] {
        switch self {
        case .hold:
            // A soft press that settles and stays: "after you".
            return [
                Grain(freq: 205, freqEnd: 165, duration: 0.09, attack: 0.012, decay: 0.06, amp: 0.48 * s, pan: 0, noise: 0.04),
                Grain.tap(amp: 0.24 * s, pan: 0, freq: 160).after(0.11),
            ]
        case .release:
            // Two light lifting ticks: "going on".
            return [
                Grain.tap(amp: 0.30 * s, pan: 0, freq: 230),
                Grain(freq: 250, freqEnd: 330, duration: 0.05, attack: 0.004, decay: 0.034, amp: 0.40 * s, pan: 0).after(0.055),
            ]
        case .handBack:
            // A level knock, a pause, a lower knock: "not done, over to you".
            return [
                Grain(freq: 220, freqEnd: 200, duration: 0.05, attack: 0.003, decay: 0.034, amp: 0.46 * s, pan: 0, noise: 0.08),
                Grain(freq: 170, freqEnd: 130, duration: 0.07, attack: 0.003, decay: 0.05, amp: 0.48 * s, pan: 0, noise: 0.08).after(0.13),
            ]
        default:
            return []
        }
    }

    /// Seconds the cue lasts, so a cue that follows it does not cut it off (one coil voice at a time).
    package var length: Double {
        grains(strength: 1).map { ($0.delay ?? 0) + $0.duration }.max() ?? 0
    }

    package func render(strength: Double, pan: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength, pan: pan), seed: Self.seed))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var g = self; g.delay = seconds; return g }
}

extension Names {
    /// PICK-AGENT: voice-coil cues and events for three-tier Agent interaction.
    package static let agentPick = Names(
        cues: AgentPickCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength, pan: $0.pan) } },
        events: AgentPickCue.allCases.map { .init(name: $0.event, cue: $0.event) }
    )
}
