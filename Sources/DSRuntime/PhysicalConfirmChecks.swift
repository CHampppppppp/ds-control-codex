// PICK-GUARD: the anti-forgery checks (card 「不得违背」 4, design §3.3). Pure functions over the reports of one
// completed hold, so each rule is tested on its own. Every failure names its check and what in it failed. All
// numbers come from `PhysicalConfirm.Tuning`.

import Foundation
import VoiceCoil

extension PhysicalConfirm {
    /// The five checks; all must pass.
    package enum Check: String, CaseIterable {
        case source       // 1: a raw report from this Mac's USB or Bluetooth controller
        case continuity   // 2: the sensor clock runs like a controller's
        case analog       // 3: the analog values jitter like a hand
        case tremor       // 4: the controller is held, not lying still
        case singleUse    // 5: this hold has not confirmed anything before
    }
    package struct Failure: Equatable, CustomStringConvertible {
        package var check: Check
        /// What in the check failed: `constant`, `ramp`, `periodic`, `simultaneous`, `gap`, `backwards`, `even`, …
        package var detail: String
        /// Which value, for the analog checks: `left`, `right`, `l2`, `r2`.
        package var subject: String? = nil
        package init(check: Check, detail: String, subject: String? = nil) { self.check = check; self.detail = detail; self.subject = subject }
        package var description: String { [check.rawValue, detail, subject].compactMap { $0 }.joined(separator: ":") }
    }

    /// One decoded raw report. Sticks are -1…1 with y up positive; triggers 0…1; gyro °/s, accelerometer g.
    package struct Sample: Equatable {
        package var sensor: UInt32
        package var host: Double
        package var left: SIMD2<Double>, right: SIMD2<Double>
        package var l2: Double, r2: Double
        package var gyro: SIMD3<Double>, accel: SIMD3<Double>

        package init(sensor: UInt32, host: Double, left: SIMD2<Double>, right: SIMD2<Double>, l2: Double, r2: Double,
             gyro: SIMD3<Double>, accel: SIMD3<Double>) {
            self.sensor = sensor; self.host = host; self.left = left; self.right = right; self.l2 = l2; self.r2 = r2
            self.gyro = gyro; self.accel = accel
        }
        package init(_ state: InputState, host: Double) {
            self.init(sensor: state.timestamp, host: host, left: [state.leftX, -state.leftY], right: [state.rightX, -state.rightY],
                      l2: state.l2, r2: state.r2, gyro: state.gyro, accel: state.accel)
        }
    }

    package enum Checks {
        /// Every check over one hold: the first failure, or nil when the hold is a hand on this Mac's controller.
        /// `entries` are the report indexes (into `samples`' stream) at which L2 and R2 last entered the band.
        package static func evaluate(_ samples: [Sample], entries: (l2: Int, r2: Int), confirmed: [Set<UInt32>],
                             tuning t: Tuning) -> Failure? {
            continuity(samples, t) ?? analog(samples, entries: entries, t) ?? tremor(samples, t) ?? singleUse(samples, confirmed, t)
        }

        // ---- 2 ----
        package static func continuity(_ samples: [Sample], _ t: Tuning) -> Failure? {
            func fail(_ detail: String) -> Failure { .init(check: .continuity, detail: detail) }
            // A repeated timestamp is the same report sent again (seen over Bluetooth); it carries nothing new.
            var reports: [Sample] = []
            for sample in samples where reports.last?.sensor != sample.sensor { reports.append(sample) }
            guard reports.count >= t.minimumReports else { return fail("few") }
            var steps: [UInt32] = []
            for index in 1..<reports.count {
                let step = reports[index].sensor &- reports[index - 1].sensor   // wraps like the counter
                if step > UInt32.max / 2 { return fail("backwards") }
                steps.append(step)
            }
            let seconds = steps.map { Double($0) / InputReport.timestampHz }
            if seconds.contains(where: { $0 > t.maximumGap }) { return fail("gap") }
            if Set(steps).count < 2 { return fail("even") }
            let median = seconds.sorted()[seconds.count / 2]
            guard median > 0, t.rate.contains(1 / median) else { return fail("rate") }
            let sensor = seconds.reduce(0, +), host = reports.last!.host - reports.first!.host
            guard host > 0, abs(sensor / host - 1) <= t.clockSkew else { return fail("clock") }
            return nil
        }

        // ---- 3 ----
        package static func analog(_ samples: [Sample], entries: (l2: Int, r2: Int), _ t: Tuning) -> Failure? {
            if abs(entries.l2 - entries.r2) < t.triggerEntryApart { return .init(check: .analog, detail: "simultaneous", subject: "triggers") }
            let series: [(String, [[Double]])] = [
                ("left", samples.map { [$0.left.x, $0.left.y] }), ("right", samples.map { [$0.right.x, $0.right.y] }),
                ("l2", samples.map { [$0.l2] }), ("r2", samples.map { [$0.r2] }),
            ]
            for (name, values) in series {
                guard let detail = jitter(values, t) else { continue }
                if detail == "constant", values.first?.count == 2, atRim(values, t) { continue }
                return .init(check: .analog, detail: detail, subject: name)
            }
            return nil
        }
        /// Every point of a stick at least `rimMagnitude` out: pushed against its gate (see `Tuning.rimMagnitude`).
        package static func atRim(_ values: [[Double]], _ t: Tuning) -> Bool {
            !values.isEmpty && values.allSatisfy { ($0[0] * $0[0] + $0[1] * $0[1]).squareRoot() >= t.rimMagnitude }
        }
        /// One analog value over the hold (a stick is one 2D point, so a stick pressed against its gate, whose main axis
        /// sits at the end, still jitters across): nil when it moves like a hand, else what is wrong with it.
        package static func jitter(_ values: [[Double]], _ t: Tuning) -> String? {
            guard Set(values).count >= t.minimumDistinct else { return "constant" }
            let steps = zip(values.dropFirst(), values).map { pair in zip(pair.0, pair.1).map { quantise($0 - $1) } }
            // Equal steps: it changes by the same step at the same interval, all through the hold (a hand drifting moves
            // by one count now and then, at no fixed pace, and a quick small move of a hand is over in a moment; a
            // script ramps on a clock).
            let changes = steps.indices.filter { steps[$0].contains { $0 != 0 } }
            if changes.count >= max(3, t.rampChanges), let first = changes.first, let last = changes.last,
               Double(last - first) >= t.rampSpan * Double(steps.count) {
                func share<T: Hashable>(_ items: [T]) -> Double {
                    Double(Dictionary(grouping: items, by: { $0 }).values.map(\.count).max() ?? 0) / Double(items.count)
                }
                let gaps = zip(changes.dropFirst(), changes).map { $0 - $1 }
                if share(changes.map { steps[$0] }) >= t.rampShare, share(gaps) >= t.rampShare { return "ramp" }
            }
            // Periodic: every axis that moves enough repeats itself.
            let axes = (0..<(values.first?.count ?? 0)).map { axis in steps.map { $0[axis] } }
            let active = axes.filter { axis in Double(axis.filter { $0 != 0 }.count) >= t.periodicActive * Double(axis.count) }
            if !active.isEmpty, active.allSatisfy({ periodic($0, t.periodic) }) { return "periodic" }
            return nil
        }
        /// Rounded to the report's own resolution, so float noise from the decode never reads as a step.
        private static func quantise(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
        /// A lag 2…n/2 at which the normalised autocorrelation reaches `threshold`, after it had fallen to zero or below
        /// at a shorter lag: the series comes back to itself. Smooth drift decays and never returns; noise never rises.
        package static let maximumLag = 400
        package static func periodic(_ series: [Double], _ threshold: Double) -> Bool {
            let n = series.count
            guard n >= 8 else { return false }
            let mean = series.reduce(0, +) / Double(n)
            let centred = series.map { $0 - mean }
            let variance = centred.reduce(0) { $0 + $1 * $1 } / Double(n)
            guard variance > 1e-12 else { return false }
            var fell = false
            for lag in 1...min(n / 2, maximumLag) {
                var sum = 0.0
                for index in 0..<(n - lag) { sum += centred[index] * centred[index + lag] }
                let r = sum / Double(n - lag) / variance
                if r <= 0 { fell = true }
                if lag >= 2, fell, r >= threshold { return true }
            }
            return false
        }

        // ---- 4 ----
        package static func tremor(_ samples: [Sample], _ t: Tuning) -> Failure? {
            func fail(_ detail: String) -> Failure { .init(check: .tremor, detail: detail) }
            if samples.allSatisfy({ $0.gyro == .zero && $0.accel == .zero }) { return fail("zero") }
            func spread(_ values: [SIMD3<Double>]) -> Double {
                let n = Double(values.count)
                let mean = values.reduce(SIMD3<Double>.zero, +) / n
                let variance = values.reduce(SIMD3<Double>.zero) { $0 + ($1 - mean) * ($1 - mean) } / n
                return max(variance.x, variance.y, variance.z).squareRoot()
            }
            if spread(samples.map(\.gyro)) < t.gyroTremor { return fail("gyro") }
            if spread(samples.map(\.accel)) < t.accelTremor { return fail("accel") }
            return nil
        }

        // ---- 5 ----
        /// The reports of an earlier confirmed hold coming again is a replay of it.
        package static func singleUse(_ samples: [Sample], _ confirmed: [Set<UInt32>], _ t: Tuning) -> Failure? {
            let stamps = Set(samples.map(\.sensor))
            guard !stamps.isEmpty else { return nil }
            for earlier in confirmed where Double(stamps.intersection(earlier).count) >= t.replayShare * Double(stamps.count) {
                return .init(check: .singleUse, detail: "replay")
            }
            return nil
        }
    }
}
