// GO-5: the light during a `dsctl go` run. The bar takes the tier's colour while
// the run goes; the five player lights fill left to right with the run's progress; while a line waits (`w`, `z`) the
// lit lights breathe (the front one blinks); at the end all five light up, then the run's light goes; when it breaks
// the bar blinks and the progress lights stay where it broke for a moment.
//
// The player lights only show with `light.playerLEDs` on (CFG-LIGHT rule 5: by default DS Control never touches them);
// the bar always shows. The frame goes into the one light loop in Feedback.swift, below the stillness alarm.
import DSConfig
import Foundation
import DSBase
import DSProtocol
import DSRuntime
import PAL

package enum GoLightEvent: Equatable {
    case start(AgentTier)
    /// How far through the program the run is, 0…1.
    case progress(Double)
    case waiting(Bool)
    case done
    case broke
}

package struct GoLightState: Equatable {
    package enum Phase: Equatable { case idle, running, done(at: Double), broke(at: Double) }

    package var phase = Phase.idle
    package var tier = AgentTier.direct
    package var progress = 0.0
    package var waiting = false
    package init(phase: Phase = .idle, tier: AgentTier = .direct, progress: Double = 0, waiting: Bool = false) {
        self.phase = phase; self.tier = tier; self.progress = progress; self.waiting = waiting
    }

    /// All five lit after the last line, this long.
    package static let doneHold = 1.0
    /// After a break: the bar blinks this long, and the progress lights stay this long.
    package static let breakBlink = 0.6
    package static let breakHold = 2.0
    /// The breath of a waiting line, one on-off per second.
    package static let breathPeriod = 1.0

    package mutating func apply(_ event: GoLightEvent, at now: Double) {
        switch event {
        case .start(let tier):
            self = GoLightState(phase: .running, tier: tier)
        case .progress(let value):
            progress = min(1, max(0, value))
        case .waiting(let on):
            waiting = on
        case .done:
            guard phase == .running else { return }
            progress = 1
            waiting = false
            phase = .done(at: now)
        case .broke:
            guard phase == .running else { return }
            waiting = false
            phase = .broke(at: now)
        }
    }

    /// The tier's colour (档位色): `direct` the App's danger red (the Agent acts on its own), `confirm` amber (asks
    /// before each step), `guide` the highlight blue (the person chooses).
    package static func color(_ tier: AgentTier) -> LightRGB {
        switch tier {
        case .direct: return LightRGB(0.97, 0.29, 0.29)
        case .confirm: return LightRGB(1, 0.75, 0)
        case .guide: return LightRGB(0.29, 0.42, 0.98)
        }
    }

    /// The player lights for this much progress: lit from the left, one fifth each (bit 0 is the leftmost).
    package static func lit(_ progress: Double) -> UInt8 {
        let count = min(5, max(0, Int((min(1, max(0, progress)) * 5).rounded(.up))))
        return UInt8((1 << count) - 1)
    }

    /// The frame for this moment; nil when no run is showing.
    package func frame(at now: Double, brightness: Double) -> LightFrame? {
        let b = Float(brightness), c = Self.color(tier)
        let bar = LightRGB(c.r * b, c.g * b, c.b * b)
        switch phase {
        case .idle:
            return nil
        case .running:
            var player = Self.lit(progress)
            if waiting {
                // The front light breathes: on for the first half of each period, off for the second (the first light
                // when none is lit yet).
                let front: UInt8 = player == 0 ? 1 : UInt8(1) << UInt8(player.nonzeroBitCount - 1)
                let on = now.truncatingRemainder(dividingBy: Self.breathPeriod) < Self.breathPeriod / 2
                player = on ? player | front : player & ~front
            }
            return LightFrame(rgb: bar, player: player, effect: waiting ? .breathe : .solid)
        case .done(let at):
            guard now - at < Self.doneHold else { return nil }
            return LightFrame(rgb: bar, player: 0b11111, effect: .solid)
        case .broke(let at):
            let since = now - at
            guard since < Self.breakHold else { return nil }
            // Blinking: on and off five times a second for the first moment.
            let off = since < Self.breakBlink && (since * 10).rounded(.down).truncatingRemainder(dividingBy: 2) == 1
            return LightFrame(rgb: off ? LightRGB(0, 0, 0) : bar, player: Self.lit(progress), effect: .blink)
        }
    }
}

/// The run's light, for the light loop (which runs on its own clock, the system uptime).
package final class PickGoLight {
    package static let shared = PickGoLight()

    private let lock = NSLock()
    private var state = GoLightState()
    package var clock: () -> Double = { AppEngine.clock.now }

    package func apply(_ event: GoLightEvent) {
        let now = clock()
        lock.lock(); defer { lock.unlock() }
        state.apply(event, at: now)
    }

    package func frame(at now: Double, settings: Configuration.Light) -> LightFrame? {
        lock.lock(); defer { lock.unlock() }
        return state.frame(at: now, brightness: settings.brightness)
    }
}
