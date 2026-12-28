// PICK-GUARD / PICK-AGENT: blocks Agent computer use (`dsctl pick` actions/scroll/run) when this Mac's DualSense
// controller rests still instead of being held in a hand.
//
// Reuses `PhysicalConfirm.Checks.tremor(_:_:)` and `PhysicalConfirm.Tuning` (gyro & accel spread) directly so the
// stillness detector stays identical to physical confirmation. During the countdown window (when Agent computer use
// is active or recently active), drives an accelerating amber-orange warning light + per-second PCM voice-coil cues
// urging the user to pick the controller back up before computer use locks.

import DSConfig
import Foundation
import VoiceCoil

package final class AgentStillnessGuard {
    package static let shared = AgentStillnessGuard(environment: .live())

    package struct Tuning: Equatable {
        /// Reused anti-forgery tremor thresholds (`gyroTremor = 0.4 °/s`, `accelTremor = 0.003 g`).
        package var tremor: PhysicalConfirm.Tuning = .shipped
        /// Sliding IMU analysis window in seconds.
        package var sampleWindow: Double = 1.0
        /// Minimum distinct sensor-timestamped reports in `sampleWindow` before judging stillness.
        package var minSamples: Int = 10
        /// Minimum interval between tremor evaluations so 250 Hz HID reports stay lightweight.
        package var evaluateInterval: Double = 0.1
        /// Stillness grace period before visual/haptic countdown starts (seconds).
        package var graceBeforeCountdown: Double = 1.0
        /// Countdown duration urging the user to pick up the controller (seconds).
        package var countdownDuration: Double = 3.0
        /// Total continuous stillness required before computer use is blocked (`4.0 s` default).
        package var blockAfterStill: Double { graceBeforeCountdown + countdownDuration }
        /// How long after the most recent Agent pick activity countdown/block alerts stay active without disturbing idle use.
        package var activeReminderWindow: Double = 60.0
        /// Duration of the visual nudge shown when an Agent request is refused while blocked.
        package var blockedNudgeDuration: Double = 3.0
        /// Cooldown between repeated block-refusal audio cues (seconds).
        package var blockedCueCooldown: Double = 1.0

        package static let shipped = Tuning()
    }

    package enum State: Equatable {
        /// Not enough local controller reports yet (disconnected, handed back, or just connected).
        case unknown
        /// Hand tremor detected (`PhysicalConfirm.Checks.tremor == nil`).
        case held
        /// Stillness detected, still within `graceBeforeCountdown`.
        case still(elapsed: Double)
        /// Stillness countdown running: `remaining` seconds until computer use is blocked.
        case countdown(remaining: Double, elapsed: Double)
        /// Continuous stillness reached `blockAfterStill`: computer use is blocked until picked up.
        case blocked(elapsed: Double)
    }

    package struct Environment {
        package var observe: (@escaping (HIDConnection.RawReport) -> Void) -> (() -> Void)
        package var now: () -> Double
        package var every: (Double, @escaping () -> Void) -> (() -> Void)
        package var emit: (AgentPickCue) -> Void
        package var log: (String) -> Void
        /// True while an Agent computer-use session or script is running/queued.
        package var isAgentActive: () -> Bool
        /// False only when the user completed 3 consecutive physical confirmations to disable stillness detection in `direct` mode.
        package var isEnabled: () -> Bool = { true }

        package init(observe: @escaping (@escaping (HIDConnection.RawReport) -> Void) -> (() -> Void), now: @escaping () -> Double,
                     every: @escaping (Double, @escaping () -> Void) -> (() -> Void), emit: @escaping (AgentPickCue) -> Void,
                     log: @escaping (String) -> Void, isAgentActive: @escaping () -> Bool, isEnabled: @escaping () -> Bool = { true }) {
            self.observe = observe; self.now = now; self.every = every; self.emit = emit
            self.log = log; self.isAgentActive = isAgentActive; self.isEnabled = isEnabled
        }

        /// `connection`: this machine's controller, the app's to give. Without one nothing is seen and nothing blocked.
        package static func live(connection: (() -> HIDConnection)? = nil) -> Self {
            let scheduler = ConnectionScheduler.live
            return .init(
                observe: { receive in connection.map { $0().observeRawReports(receive) } ?? {} },
                now: scheduler.now,
                every: { scheduler.schedule($0, $0, $1) },
                emit: { _ = $0.emit() },
                log: { print($0) },
                isAgentActive: { false },
                isEnabled: { AgentPermissions.shared.isStillnessGuardEnabled }
            )
        }
    }

    package var environment: Environment
    package var tuning: Tuning
    /// Fired once when transitioning into `.blocked` so active Agent sessions can abort immediately.
    package var onBlocked: (() -> Void)?

    package private(set) var state: State = .unknown
    private var samples: [PhysicalConfirm.Sample] = []
    private var lastEvaluatedAt: Double = -.infinity
    private var stillSince: Double?
    private var lastCountdownSecond: Int?
    private var lastAgentActivityAt: Double = -.infinity
    private var nudgeUntil: Double = -.infinity
    private var lastBlockedCueAt: Double = -.infinity
    private var stopObserving: (() -> Void)?
    private var stopTicking: (() -> Void)?

    package init(environment: Environment, tuning: Tuning = .shipped) {
        self.environment = environment
        self.tuning = tuning
    }

    package var isBlocked: Bool {
        if case .blocked = state { return true }
        return false
    }

    /// Starts observing raw local controller reports and periodic countdown ticks (idempotent).
    package func start() {
        if stopObserving == nil {
            stopObserving = environment.observe { [weak self] raw in self?.receive(raw) }
        }
        if stopTicking == nil {
            stopTicking = environment.every(0.1) { [weak self] in self?.tick() }
        }
    }

    package func stop() {
        stopObserving?(); stopObserving = nil
        stopTicking?(); stopTicking = nil
    }

    /// Clears transient sample history and stillness state when the controller disconnects or switches.
    package func reset() {
        samples = []
        lastEvaluatedAt = -.infinity
        stillSince = nil
        lastCountdownSecond = nil
        nudgeUntil = -.infinity
        state = .unknown
    }

    /// Records recent Agent pick activity so countdown light & voice-coil cues activate without disturbing idle use.
    package func noteAgentActivity(at time: Double? = nil) {
        let now = time ?? environment.now()
        lastAgentActivityAt = max(lastAgentActivityAt, now)
        // If already in countdown when Agent wakes up, emit an immediate warning cue for the current second.
        if case .countdown(let remaining, _) = state {
            let sec = max(1, Int(ceil(remaining)))
            if lastCountdownSecond != sec {
                lastCountdownSecond = sec
                environment.emit(.stillnessWarn)
            }
        }
    }

    /// Gate for computer-use commands (`pickAct`, `pickScroll`, `pickRun`). Returns `false` when blocked by stillness,
    /// triggering a short visual + voice-coil nudge so the user knows to pick up the controller.
    package func checkAllowed(at time: Double? = nil) -> Bool {
        guard environment.isEnabled() else { return true }
        let now = time ?? environment.now()
        noteAgentActivity(at: now)
        tick(at: now)
        guard isBlocked else { return true }
        nudgeUntil = max(nudgeUntil, now + tuning.blockedNudgeDuration)
        if now - lastBlockedCueAt >= tuning.blockedCueCooldown {
            lastBlockedCueAt = now
            environment.emit(.stillnessBlocked)
        }
        return false
    }

    /// Whether visual & haptic stillness alerts should be shown at `now`.
    package func shouldAlert(at now: Double) -> Bool {
        environment.isAgentActive() || (now - lastAgentActivityAt) <= tuning.activeReminderWindow
    }

    /// Consumes one raw HID report from this Mac's DualSense controller.
    package func receive(_ raw: HIDConnection.RawReport) {
        guard raw.transport == .usb || raw.transport == .bluetooth else { return }
        guard let decoded = PhysicalConfirm.decode(raw) else { return }
        receiveSample(PhysicalConfirm.Sample(decoded, host: raw.host))
    }

    /// Direct sample entry point (also used by deterministic unit tests).
    package func receiveSample(_ sample: PhysicalConfirm.Sample) {
        guard environment.isEnabled() else {
            if state != .unknown { reset() }
            return
        }
        if samples.last?.sensor != sample.sensor {
            samples.append(sample)
        }
        let cutoff = sample.host - tuning.sampleWindow
        if let firstValid = samples.firstIndex(where: { $0.host >= cutoff }), firstValid > 0 {
            samples.removeFirst(firstValid)
        }
        guard samples.count >= tuning.minSamples else { return }
        let span = sample.host - samples[0].host
        // Wait until the window covers enough time (or has plenty of samples) before declaring stillness.
        guard span >= min(0.25, tuning.sampleWindow * 0.5) else { return }
        guard (sample.host - lastEvaluatedAt) >= tuning.evaluateInterval || state == .unknown else { return }
        lastEvaluatedAt = sample.host

        let failure = PhysicalConfirm.Checks.tremor(samples, tuning.tremor)
        if failure == nil {
            handleHandHeld(at: sample.host)
        } else {
            handleStillness(at: sample.host)
        }
    }

    package func tick(at time: Double? = nil) {
        guard environment.isEnabled() else {
            if state != .unknown { reset() }
            return
        }
        let now = time ?? environment.now()
        guard let since = stillSince else { return }
        advanceStillness(since: since, now: now)
    }

    private func handleHandHeld(at now: Double) {
        let wasBlocked = isBlocked
        let alerting = shouldAlert(at: now) || now < nudgeUntil
        stillSince = nil
        lastCountdownSecond = nil
        nudgeUntil = -.infinity
        state = .held
        if wasBlocked {
            environment.log("静止守护：检测到手持微动，已恢复 Agent 屏幕操作")
            if alerting { environment.emit(.stillnessResumed) }
        }
    }

    private func handleStillness(at now: Double) {
        if stillSince == nil {
            stillSince = now
        }
        advanceStillness(since: stillSince!, now: now)
    }

    private func advanceStillness(since: Double, now: Double) {
        let elapsed = max(0, now - since)
        let blockAfter = tuning.blockAfterStill
        let alerting = shouldAlert(at: now)

        if elapsed < tuning.graceBeforeCountdown {
            state = .still(elapsed: elapsed)
            return
        }

        if elapsed < blockAfter {
            let remaining = max(0, blockAfter - elapsed)
            state = .countdown(remaining: remaining, elapsed: elapsed)
            if alerting {
                let sec = max(1, Int(ceil(remaining)))
                if lastCountdownSecond != sec {
                    lastCountdownSecond = sec
                    environment.emit(.stillnessWarn)
                }
            }
            return
        }

        let wasBlocked = isBlocked
        state = .blocked(elapsed: elapsed)
        if !wasBlocked {
            lastCountdownSecond = nil
            environment.log("静止守护：手柄持续静止 \(String(format: "%.1f", elapsed)) 秒，已阻止 Agent 屏幕操作")
            if alerting {
                lastBlockedCueAt = now
                nudgeUntil = max(nudgeUntil, now + tuning.blockedNudgeDuration)
                environment.emit(.stillnessBlocked)
            }
            onBlocked?()
        }
    }

    /// Light bar & player LED warning frame while counting down or blocked (nil when idle/held).
    package func lightFrame(at now: Double, settings: Configuration.Light) -> LightFrame? {
        guard environment.isEnabled() else { return nil }
        let brightness = Float(settings.brightness)
        switch state {
        case .countdown(let remaining, _):
            guard shouldAlert(at: now) else { return nil }
            let progress = max(0, min(1, 1 - remaining / max(0.1, tuning.countdownDuration)))
            // Accelerate flash cadence from 2.0 Hz to 4.5 Hz as lock-out nears.
            let hz = 2.0 + 2.5 * progress
            let wave = Float(0.5 + 0.5 * sin(2 * .pi * hz * now))
            let scale = (0.18 + 0.82 * wave) * brightness
            let player: UInt8 = wave >= 0.5 ? 0b11111 : 0b10101
            return LightFrame(rgb: .init(1.0 * scale, 0.28 * scale, 0.0), player: player, effect: .blink)
        case .blocked:
            guard shouldAlert(at: now) || now < nudgeUntil else { return nil }
            // Firm red-orange alert breath + outer warning player LEDs until picked up.
            let wave = Float(0.5 + 0.5 * sin(2 * .pi * now / 1.2))
            let scale = (0.24 + 0.76 * wave) * brightness
            return LightFrame(rgb: .init(1.0 * scale, 0.08 * scale, 0.0), player: 0b10001, effect: .breathe)
        case .unknown, .held, .still:
            return nil
        }
    }
}
