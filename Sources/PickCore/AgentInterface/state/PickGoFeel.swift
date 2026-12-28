// GO-5: the controller during a `dsctl go` run. What each line feels like, the slide
// between targets, and the speed of the whole run.
//
// The feel depends only on the kind of action (`GoVerbFeel.beats(for:)`, a function of the step's kind and nothing
// else): a step the small state machine runs in a loop or a rule feels exactly like the same line written on its own.
//
// The speed: a run eases in, cruises at the top speed, and eases out (`GoPace`). The top speed is the hard floor of the
// reaction time (0.25 s, `pick run` rule 6); nothing goes faster, and there is no throttle and no other limit.
import DSConfig
import Foundation
import DSBase
import DSProtocol
import DSRuntime
import PAL

/// The run's speed curve (§四 整串的速度曲线). Only `direct` lines that change something are on it: it is their
/// reaction time, from the highlight to the action.
package enum GoPace {
    /// Steps per second at the start and the end of a run.
    package static let startSpeed = 1.4
    /// Steps per second at most: one step every 0.25 s, the reaction-time floor (`agentStepDelayRange`).
    package static let topSpeed = 4.0
    /// The easing in (and out) lasts at most this many actions.
    package static let maxRamp = 8
    /// Shorter runs do not bend: every step at the top speed.
    package static let shortRun = 6

    /// The shortest interval: the reaction-time floor.
    package static var floor: Double { 1 / topSpeed }

    /// Actions to ease in over: a third of the run, at most `maxRamp`; `maxRamp` when the length is not known.
    package static func ramp(count: Int?) -> Int {
        guard let count else { return maxRamp }
        return min(maxRamp, count / 3)
    }

    /// The interval before action `index` (from 0). `remaining`: actions after it, nil while not known (a loop or a
    /// rule still ahead): the run then keeps cruising and eases out only once the rest is known. `count`: the whole
    /// run's actions, nil when not known.
    package static func interval(index: Int, remaining: Int?, count: Int?) -> Double {
        if let count, count < shortRun { return floor }
        let k = ramp(count: count)
        guard k > 0 else { return floor }
        let edge = min(index, remaining ?? Int.max)
        let t = min(1, max(0, Double(edge) / Double(k)))
        let s = 3 * t * t - 2 * t * t * t
        let speed = startSpeed + (topSpeed - startSpeed) * s
        return max(floor, 1 / speed)
    }

    /// A run of `count` actions, all known.
    package static func interval(index: Int, count: Int) -> Double {
        interval(index: index, remaining: count - 1 - index, count: count)
    }

    /// How slow the interval is, 0 at the top speed to 1 at the start speed.
    package static func slowness(_ interval: Double) -> Double {
        let slowest = 1 / startSpeed
        return min(1, max(0, (interval - floor) / (slowest - floor)))
    }
}

/// One sound of a line's feel, `delay` seconds after the line is performed.
package struct GoBeat: Equatable {
    package enum Sound: Equatable {
        case pick(AgentPickCue)
        case web(WebCue)
    }
    package var delay: Double
    package var sound: Sound
    package init(delay: Double, sound: Sound) { self.delay = delay; self.sound = sound }

    package static func pick(_ cue: AgentPickCue, at delay: Double = 0) -> GoBeat { GoBeat(delay: delay, sound: .pick(cue)) }
}

/// Each verb's feel (§四 table). A function of the kind of step only.
package enum GoVerbFeel {
    /// Typing: one grain per character, this far apart, at most `maxGrains` (a long text keeps the last grain's place).
    package static let charGap = 0.03
    package static let maxGrains = 32
    /// `f`: the grains start after the wipe.
    package static let wipeLead = 0.07
    /// Key codes of the modifier keys (⌘ ⇧ ⌥ ⌃, caps lock, fn), left and right.
    package static let modifierKeyCodes: Set<Int> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    package static func beats(for kind: CLIPickRunStepKind) -> [GoBeat] {
        switch kind {
        case let .target(_, action, text), let .act(_, action, text), let .find(_, _, action, text, _, _):
            return beats(action: action, text: text)
        case let .focusedInput(action, text):
            return beats(action: action, text: text)
        case .input(.keys(let combos)):
            return combos.enumerated().map { i, combo in
                .pick(combo.contains(where: modifierKeyCodes.contains) ? .goKeyMod : .goKey, at: Double(i) * AgentPickService.keyComboGap)
            }
        case .input(.type(let text)):
            return grains(text, from: 0)
        case .input(.clipboard):
            return [.pick(.goClip)]
        case .drag, .scroll, .scrollIn, .wait, .waitFor, .pause, .look, .stop, .fail, .refuse,
             .branch, .jump, .loop, .loopEnd, .ruleEnd:
            // The drag has its own four (GO-6), the scroll its ratchet; the lines that change nothing are felt as they
            // run (the heartbeat, the shutter).
            return []
        }
    }

    package static func beats(action: String, text: String?) -> [GoBeat] {
        switch action {
        case "menu": return [GoBeat(delay: 0, sound: .web(.menu))]
        case "new-tab": return [.pick(.goOpen)]
        case "increment": return [.pick(.goStepUp)]
        case "decrement": return [.pick(.goStepDown)]
        case "fill": return [.pick(.goWipe)] + grains(text ?? "", from: wipeLead)
        case "insert": return grains(text ?? "", from: 0)
        default: return [.pick(.goPress)]
        }
    }

    /// One fine grain per character, the rhythm following the text.
    package static func grains(_ text: String, from start: Double) -> [GoBeat] {
        let count = min(maxGrains, max(1, text.count))
        return (0..<count).map { .pick(.goGrain, at: start + Double($0) * charGap) }
    }
}

/// The slide between two targets (§四 「滑」): grains walking from the last target's side to this one's. Farther is
/// longer (more grains); faster is quicker (the grains closer together). Which cue and how many grains depend only on
/// the distance, never on the pace: a step at a different place on the speed curve (a loop's step against the same
/// line written on its own) has the same feel, only its timing follows the speed.
package enum GoSlide {
    package struct Grain: Equatable {
        package var delay: Double
        package var cue: AgentPickCue
        package var pan: Double
        package init(delay: Double, cue: AgentPickCue, pan: Double) { self.delay = delay; self.cue = cue; self.pan = pan }
    }

    /// Grains per unit of pan (the whole width is 2): a slide across the whole width is 7 grains.
    package static let grainsPerPan = 3.0
    /// Grains this far apart at the top speed, `slowGap` at the slowest (one voice at a time: a grain is 14 ms).
    package static let fastGap = 0.018
    package static let slowGap = 0.024

    /// The grains, the last of which is the arrival (the announcement's own cue). From nowhere: the arrival only.
    package static func grains(from: Double?, to: Double, interval: Double) -> [Grain] {
        let cue = AgentPickCue.goSlide
        guard let from else { return [Grain(delay: 0, cue: cue, pan: to)] }
        let count = 1 + Int((abs(to - from) * grainsPerPan).rounded())
        let gap = fastGap + (slowGap - fastGap) * GoPace.slowness(interval)
        guard count > 1 else { return [Grain(delay: 0, cue: cue, pan: to)] }
        return (0..<count).map { j in
            Grain(delay: Double(j) * gap, cue: cue, pan: from + (to - from) * Double(j) / Double(count - 1))
        }
    }
}

/// What the run tells the controller between its steps: the pace and feel of the step in hand, and where the last
/// target was.
package final class PickGoFeel {
    /// The side of the last target (-1 left … +1 right); nil before the first.
    package var lastPan: Double?
    /// The reaction time of the step in hand.
    package var interval = GoPace.floor
    /// The step in hand's feel, played as it is performed (once).
    package var verb: [GoBeat] = []
    package init() {}
}

extension AgentPickService {
    /// `go`: the announcement of a line that does something slides from the last target to this one; the slide's last
    /// grain is the announcement's cue (the one whose playing proves the person felt it). Any other cue, and outside
    /// a `go` run, the cue is as given. Answers the cue to play and how much later it comes.
    package func goAnnouncementCue(_ cue: (AgentPickCue, Double), kind: PickAnnouncement.Kind, lead: Double) -> ((AgentPickCue, Double), Double) {
        guard let feel = goFeel, cue.0 == .act, kind != .scroll else { return (cue, 0) }
        // Keys, typing and the clipboard go where the focus is: the last target's side.
        let to = kind == .input ? (feel.lastPan ?? 0) : cue.1
        let grains = GoSlide.grains(from: feel.lastPan, to: to, interval: feel.interval)
        feel.lastPan = to
        for grain in grains.dropLast() {
            after(lead + grain.delay) { [self] in onMain { _ = self.cue(grain.cue, grain.pan) } }
        }
        let arrival = grains[grains.count - 1]
        return ((arrival.cue, arrival.pan), arrival.delay)
    }

    /// `go`: the line in hand is performed now: its feel plays, on the target's side (`pan`) or, for keys and text,
    /// where the last target was.
    package func goPerforming(pan: Double?) {
        guard let feel = goFeel, !feel.verb.isEmpty else { return }
        let beats = feel.verb
        feel.verb = []
        if let pan { feel.lastPan = pan }
        playBeats(beats, pan: pan ?? feel.lastPan ?? 0)
    }

    package func playBeats(_ beats: [GoBeat], pan: Double) {
        for beat in beats {
            let play = { [self] in
                switch beat.sound {
                case .pick(let which): _ = cue(which, pan)
                case .web(let which): if controllerHere() { emitWebCue(which, pan) }
                }
            }
            if beat.delay <= 0 { play() } else { after(beat.delay) { [self] in onMain(play) } }
        }
    }
}
