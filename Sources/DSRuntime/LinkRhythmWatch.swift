// LinkRhythmWatch.swift — checks that the 7.5 ms Bluetooth link rhythm (BT-SPEAKER D1) really took (BT-RHYTHM).
//
// The helper's console-mode switch asks bluetoothd for a 7.5 ms sniff interval. When it arrives while bluetoothd is
// still setting a new connection's default 15 ms interval, the second mode change fails (HCI STATUS 712) and nothing
// retries: the link stays at 15 ms (66 reports a second) for the whole connection, the microphone frames no longer
// fit and recordings crackle (hardware and bluetoothd log 2026-11-26/27, 12 of 12 switch-ons explained).
//
// So the App switches the rhythm on only once the new link has settled (`settle`), and then reads the controller's
// own report clock: a median step of the slow interval while the rhythm is held means it did not take, and the
// switch is turned off and on again on the settled link, which bluetoothd then applies. Only while the microphone is
// closed (its frames share the link and thin the control reports).
//
// B10 (2026-12-07): while headphones held the radio with A2DP and HFP, all quick tries failed, the watch gave up for
// the connection, and the link stayed at 30 ms after the headphones went quiet (physical confirm refused every hold).
// So it never gives up: after `tries` quick tries it reports `stuck` and tries again after `backoff` gaps that grow to
// five minutes; a fast window ends the back-off, so a later drop (headphones starting) gets quick tries again.
// The latest measured step is kept for the diagnostics copy (`LinkRhythmReading`).

import Foundation
import DSConfig
import VoiceCoil

package struct LinkRhythmWatch {
    package enum Step: Equatable {
        case none
        /// The rhythm did not take: switch it off now and on again after `LinkRhythmWatch.gap`.
        case reapply
        /// The quick tries of this round did not take; the next try waits for the back-off gap.
        case stuck
    }

    /// After a new connection, before the rhythm is switched on (bluetoothd sets its default within ~50 ms).
    package static let settle = 1.0
    /// Between switching off and on again: bluetoothd's own change to 15 ms takes ~150 ms.
    package static let gap = 0.5
    /// One judgement per window of reports.
    package static let window = 1.0
    /// Time for a switch to take before reports are judged again.
    package static let grace = 1.5
    /// Median step at or above this is the slow rhythm (15 ms); 7.5 ms is well below.
    package static let slowStep = 0.011
    /// Quick tries in a row before backing off.
    package static let tries = 3
    /// Gaps before each later round of tries, in seconds; the last one repeats.
    package static let backoff: [Double] = [15, 30, 60, 120, 300]

    private var since: Double = .infinity
    private var windowStart: Double?
    private var last: UInt32?
    private var steps: [Double] = []
    private var slowWindows = 0
    /// Quick tries made in this round.
    package private(set) var tried = 0
    /// Rounds that ended stuck since the rhythm was last seen fast.
    package private(set) var rounds = 0
    /// While backing off: no try before this host time.
    package private(set) var retryAt: Double?
    /// The latest window's median report step in seconds, while it is measured (connected, microphone closed).
    package private(set) var interval: Double?

    package init() {}

    /// The rhythm was just switched on (or on again): reports are judged from `grace` on.
    package mutating func held(at now: Double) {
        since = now + Self.grace; windowStart = nil; last = nil; steps.removeAll(); slowWindows = 0
    }
    /// A new connection or none: no try made yet, nothing judged until `held`.
    package mutating func reset() {
        since = .infinity; windowStart = nil; last = nil; steps.removeAll(); slowWindows = 0
        tried = 0; rounds = 0; retryAt = nil; interval = nil
    }

    /// One control report's sensor timestamp (3 MHz, wraps). `listening` while the microphone is open.
    package mutating func report(sensor: UInt32, at now: Double, listening: Bool) -> Step {
        guard !listening else { last = nil; windowStart = nil; steps.removeAll(); interval = nil; return .none }
        defer { last = sensor }
        guard let last else { windowStart = now; return .none }
        let step = sensor &- last
        guard step > 0, step < UInt32.max / 2 else { return .none }   // the same report again, or backwards
        steps.append(Double(step) / InputReport.timestampHz)
        guard let start = windowStart, now - start >= Self.window, steps.count >= 10 else { return .none }
        let median = steps.sorted()[steps.count / 2]
        windowStart = now; steps.removeAll(); interval = median
        guard now >= since else { return .none }
        guard median >= Self.slowStep else { slowWindows = 0; tried = 0; rounds = 0; retryAt = nil; return .none }
        slowWindows += 1
        guard slowWindows >= 2 else { return .none }
        slowWindows = 0
        if let retryAt, now < retryAt { return .none }
        retryAt = nil
        if tried < Self.tries { tried += 1; since = .infinity; return .reapply }
        retryAt = now + Self.backoff[min(rounds, Self.backoff.count - 1)]
        rounds += 1; tried = 0
        return .stuck
    }
}

/// The latest measured link step, for the diagnostics copy; written on the input thread, read on the main one.
package enum LinkRhythmReading {
    private static let lock = NSLock()
    private static var value: Double?
    package static var interval: Double? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
