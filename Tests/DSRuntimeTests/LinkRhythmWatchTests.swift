import XCTest
@testable import DSRuntime
import VoiceCoil

/// BT-RHYTHM: the controller's own report clock tells whether the 7.5 ms link rhythm took.
final class LinkRhythmWatchTests: XCTestCase {
    /// Feeds reports `step` sensor ticks apart, every `every` seconds of host time, until `until`.
    private func run(_ watch: inout LinkRhythmWatch, step: UInt32, from: Double, until: Double, every: Double = 0.01,
                     start: UInt32 = 0, listening: Bool = false) -> [LinkRhythmWatch.Step] {
        var steps: [LinkRhythmWatch.Step] = [], sensor = start, now = from
        while now < until {
            let result = watch.report(sensor: sensor, at: now, listening: listening)
            if result != .none { steps.append(result) }
            sensor &+= step; now += every
        }
        return steps
    }

    func testTheSlowRhythmIsSwitchedAgainAndTheFastOneIsLeft() {
        var slow = LinkRhythmWatch(); slow.held(at: 0)
        XCTAssertEqual(run(&slow, step: 45_000, from: 0, until: 5), [.reapply], "15 ms: once, then it waits for `held`")
        var fast = LinkRhythmWatch(); fast.held(at: 0)
        XCTAssertEqual(run(&fast, step: 22_500, from: 0, until: 20), [], "7.5 ms")
    }

    func testNothingIsJudgedBeforeTheGraceOrWhileTheMicrophoneIsOpen() {
        var watch = LinkRhythmWatch()
        XCTAssertEqual(run(&watch, step: 45_000, from: 0, until: 10), [], "not held")
        watch.held(at: 0)
        XCTAssertEqual(run(&watch, step: 45_000, from: 0, until: LinkRhythmWatch.grace), [], "within the grace")
        XCTAssertEqual(run(&watch, step: 45_000, from: 2, until: 30, listening: true), [], "the microphone's frames share the link")
    }

    func testRepeatsAndBackwardsStepsDoNotCountAndTheClockWraps() {
        var watch = LinkRhythmWatch(); watch.held(at: 0)
        XCTAssertEqual(run(&watch, step: 0, from: 0, until: 10), [], "the same report again")
        watch.held(at: 10)
        XCTAssertEqual(run(&watch, step: 45_000, from: 10, until: 15, start: UInt32.max - 100_000), [.reapply], "wraps")
    }

    /// The App's side of the loop: reports arrive at the link's real rhythm (`interval` of host time), a `reapply`
    /// switches the rhythm on again after `gap` (`held`), as ConnectionLifecycle does. Returns each step with its time.
    private func live(_ watch: inout LinkRhythmWatch, from: Double, until: Double,
                      interval: (_ now: Double, _ lastHeld: Double?) -> Double) -> [(Double, LinkRhythmWatch.Step)] {
        var seen: [(Double, LinkRhythmWatch.Step)] = [], now = from, sensor: UInt32 = 7, holdAt: Double?, lastHeld: Double?
        while now < until {
            if let at = holdAt, now >= at { watch.held(at: now); holdAt = nil; lastHeld = now }
            let step = watch.report(sensor: sensor, at: now, listening: false)
            if step != .none { seen.append((now, step)) }
            if step == .reapply { holdAt = now + LinkRhythmWatch.gap }
            let gap = interval(now, lastHeld); now += gap; sensor &+= UInt32(gap * InputReport.timestampHz)
        }
        return seen
    }

    /// B10 (2026-12-07): headphones held the radio, every quick try failed, and the old watch gave up for the
    /// connection. Now it backs off with growing gaps and keeps trying for as long as the link stays slow.
    func testItNeverGivesUpButBacksOffWithGrowingGaps() {
        var watch = LinkRhythmWatch(); watch.held(at: 0)
        let seen = live(&watch, from: 0, until: 400) { _, _ in 0.030 }
        let stuck = seen.filter { $0.1 == .stuck }.map(\.0)
        let tries = seen.filter { $0.1 == .reapply }.map(\.0)
        XCTAssertGreaterThanOrEqual(stuck.count, 4, "rounds keep coming")
        XCTAssertEqual(tries.filter { $0 < stuck[0] }.count, LinkRhythmWatch.tries, "quick tries first")
        for (round, pair) in zip(stuck, stuck.dropFirst()).enumerated() {
            let next = tries.first { $0 > pair.0 }!
            XCTAssertGreaterThanOrEqual(next - pair.0, LinkRhythmWatch.backoff[round], "no try inside the gap")
            XCTAssertLessThan(next - pair.0, LinkRhythmWatch.backoff[round] + 3, "and soon after it")
            XCTAssertEqual(tries.filter { $0 > pair.0 && $0 < pair.1 }.count, LinkRhythmWatch.tries)
        }
        let gaps = zip(stuck, stuck.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(gaps, gaps.sorted(), "gaps grow")
        XCTAssertEqual(watch.interval ?? 0, 0.030, accuracy: 0.001)
    }

    /// The headphones went quiet during the back-off: the next try takes, the watch settles; when they start again
    /// later, the drop gets quick tries at once instead of waiting out an old gap.
    func testARecoveryEndsTheBackOffAndALaterDropIsTriedAtOnce() {
        var watch = LinkRhythmWatch(); watch.held(at: 0)
        // Slow until a switch made after the headphones went quiet takes; slow again from `dropAt`.
        let quietAt = 20.0, dropAt = 200.0
        let seen = live(&watch, from: 0, until: 220) { now, lastHeld in
            now < dropAt && (lastHeld ?? 0) >= quietAt ? 0.0075 : 0.030
        }
        let stuck = seen.filter { $0.1 == .stuck }.map(\.0)
        XCTAssertEqual(stuck.count, 2, "one round before the recovery and one after the drop, not a long wait")
        XCTAssertTrue(seen.contains { $0.1 == .reapply && $0.0 > quietAt && $0.0 < 40 }, "tried again after the first gap")
        XCTAssertFalse(seen.contains { $0.0 > 40 && $0.0 < dropAt }, "quiet while fast")
        let afterDrop = seen.filter { $0.0 >= dropAt }
        XCTAssertEqual(afterDrop.first?.1, .reapply)
        XCTAssertLessThan(afterDrop.first!.0 - dropAt, 5, "a drop is tried at once")
        XCTAssertEqual(afterDrop.prefix(LinkRhythmWatch.tries).map(\.1), Array(repeating: .reapply, count: LinkRhythmWatch.tries))
    }

    func testTheRhythmIsMeasuredForDiagnosticsButNotWhileListening() {
        var watch = LinkRhythmWatch()
        _ = run(&watch, step: 90_000, from: 0, until: 3, every: 0.03)
        XCTAssertEqual(watch.interval ?? 0, 0.030, accuracy: 0.0001, "measured before the rhythm is held")
        _ = watch.report(sensor: 0, at: 3.1, listening: true)
        XCTAssertNil(watch.interval)
        watch.reset(); XCTAssertNil(watch.interval)
    }

    func testANewConnectionStartsOver() {
        var watch = LinkRhythmWatch(); watch.held(at: 0)
        _ = live(&watch, from: 0, until: 25) { _, _ in 0.015 }
        XCTAssertNotNil(watch.retryAt)
        watch.reset(); watch.held(at: 100)
        XCTAssertEqual(run(&watch, step: 45_000, from: 100, until: 106), [.reapply])
        XCTAssertNil(watch.retryAt); XCTAssertEqual(watch.rounds, 0)
    }
}
