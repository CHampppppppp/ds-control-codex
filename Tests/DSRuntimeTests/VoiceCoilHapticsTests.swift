import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// Design COIL 返工三: a material feel keeps each preset's rhythm, one impact per motor pulse, scaled by strength.
final class VoiceCoilHapticsTests: XCTestCase {
    func testRubberKnocksOncePerPulseAndFollowsStrength() throws {
        let release = try HapticPresets.builtIn.preset(named: "speech-release")   // pulses at 0 and 100 ms
        let sound = VoiceCoilHaptics.render(release, feel: "rubber", strength: 1)
        func peak(_ from: Double, _ to: Double, _ samples: [Float] = sound.L) -> Float {
            samples[Int(from * 48)..<min(samples.count, Int(to * 48))].map(abs).max() ?? 0
        }
        XCTAssertGreaterThan(peak(0, 40), 0.2); XCTAssertGreaterThan(peak(100, 140), 0.2)
        XCTAssertLessThan(peak(90, 100), peak(0, 40) / 4)   // the first knock has died away before the second
        XCTAssertGreaterThanOrEqual(sound.ms, 140)          // never shorter than the preset's timeline
        XCTAssertLessThan(peak(0, 40, VoiceCoilHaptics.render(release, feel: "rubber", strength: 0.3).L), peak(0, 40) * 0.5)
        XCTAssertEqual(VoiceCoilHaptics.render(release, feel: "motor", strength: 1).ms, 148)
    }
    func testSettingsAcceptOnlyKnownFeelsAndStrengths() {
        let haptics = VoiceCoilHaptics.shared, before = (haptics.feel, haptics.strength)
        defer { _ = haptics.configure(feel: before.0, strength: before.1) }
        XCTAssertTrue(haptics.configure(feel: "metal", strength: 0.5)); XCTAssertEqual(haptics.feel, "metal")
        XCTAssertFalse(haptics.configure(feel: "plastic", strength: 0.5)); XCTAssertFalse(haptics.configure(feel: "rubber", strength: 2))
        XCTAssertEqual(haptics.status["feels"] as? [String], ["wood", "glass", "metal", "rubber", "stone", "soft", "motor"])
    }
}

/// AUDIO-FREEZE (hang report 2026-11-20): starting the USB coil output waits for coreaudiod, which can be stuck for
/// minutes. The caller (the controller's input callback, on the main thread) must never wait for it.
final class VoiceCoilOutputQueueTests: XCTestCase {
    final class Fake {
        let gate = DispatchSemaphore(value: 0), lock = NSLock()
        var starts = 0, running = false, fail = false
        var output: VoiceCoilHaptics.Output {
            .init(start: { [self] in
                lock.withLock { starts += 1 }
                gate.wait()
                if lock.withLock({ fail }) { throw VoiceCoilError.noDevice }
                lock.withLock { running = true }
            }, running: { [self] in lock.withLock { running } })
        }
        var startCount: Int { lock.withLock { starts } }
    }
    func wait(_ what: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !done(), Date() < end { Thread.sleep(forTimeInterval: 0.001) }
        XCTAssertTrue(done(), what)
    }

    func testAStuckAudioServiceNeverHoldsTheCallerAndStartsOnlyOnce() {
        let fake = Fake(), haptics = VoiceCoilHaptics(output: fake.output)
        let began = Date()
        for _ in 0..<20 { XCTAssertFalse(haptics.playOnController(left: [0.1], right: [0.1]), "not running yet") }
        XCTAssertFalse(haptics.playSpeaker([0.1]))
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.2, "nothing waited for the stuck start")
        wait("one start is under way") { fake.startCount == 1 }
        Thread.sleep(forTimeInterval: 0.02); XCTAssertEqual(fake.startCount, 1, "presses while it is stuck add no starts")
        fake.gate.signal()
        wait("running once the audio service answers") { haptics.outputRunning }
        XCTAssertTrue(haptics.playOnController(left: [0.1], right: [0.1]))
        XCTAssertTrue(haptics.playSpeaker([0.1]))
        XCTAssertEqual(fake.startCount, 1, "a running output is not started again")
    }

    func testAFailedStartIsTriedAgainOnTheNextPlay() {
        let fake = Fake(), haptics = VoiceCoilHaptics(output: fake.output)
        var said: [String] = []; let lock = NSLock()
        haptics.log = { text in lock.withLock { said.append(text) } }
        fake.fail = true
        haptics.prepareOutput(); fake.gate.signal()
        wait("the failure is told") { lock.withLock { said.count } == 1 }
        XCTAssertFalse(haptics.outputRunning)
        fake.lock.withLock { fake.fail = false }
        XCTAssertFalse(haptics.playOnController(left: [0.1], right: [0.1])); fake.gate.signal()
        wait("started on the next play") { haptics.outputRunning }
        XCTAssertEqual(fake.startCount, 2)
        wait("the recovery is told") { lock.withLock { said.count } == 2 }
    }
}

/// TSK-INPUT R6: the summon cue swells up and rises in pitch, follows strength, and stays within full scale.
final class SummonHapticTests: XCTestCase {
    /// Zero crossings per millisecond over a window: a rough pitch.
    private func crossings(_ s: [Float], _ from: Double, _ to: Double) -> Double {
        let a = Int(from * 48), b = min(s.count, Int(to * 48))
        var n = 0
        for i in (a + 1)..<b where (s[i - 1] < 0) != (s[i] < 0) { n += 1 }
        return Double(n) / (to - from)
    }
    func testSummonRisesInPitchAndFollowsStrength() {
        let sound = VoiceCoilHaptics.summon(strength: 1)
        XCTAssertEqual(sound.L, sound.R)
        let peak = sound.L.map(abs).max() ?? 0
        XCTAssertGreaterThan(peak, 0.2); XCTAssertLessThanOrEqual(peak, 1)
        XCTAssertGreaterThan(crossings(sound.L, 180, 250), crossings(sound.L, 20, 90) * 1.5)
        let quiet = VoiceCoilHaptics.summon(strength: 0.3).L.map(abs).max() ?? 0
        XCTAssertLessThan(quiet, peak * 0.5)
    }
    func testDismissSinksInPitchAndFollowsStrength() {
        let sound = VoiceCoilHaptics.dismiss(strength: 1)
        XCTAssertEqual(sound.L, sound.R)
        let peak = sound.L.map(abs).max() ?? 0
        XCTAssertGreaterThan(peak, 0.2); XCTAssertLessThanOrEqual(peak, 1)
        XCTAssertGreaterThan(crossings(sound.L, 50, 120), crossings(sound.L, 220, 300) * 1.5)
        let quiet = VoiceCoilHaptics.dismiss(strength: 0.3).L.map(abs).max() ?? 0
        XCTAssertLessThan(quiet, peak * 0.5)
    }
}

/// TSK-VIMIUM R6: every web cue is a voice-coil waveform: audible, within full scale, panned, following strength.
final class WebHapticTests: XCTestCase {
    private func energy(_ s: [Float]) -> Float { s.reduce(0) { $0 + $1 * $1 } }

    func testEveryCueSoundsAndStaysWithinFullScale() {
        for cue in WebCue.allCases {
            let sound = VoiceCoilHaptics.web(cue, feel: "rubber", strength: 1, pan: 0)
            let peak = (sound.L + sound.R).map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.05, "\(cue)"); XCTAssertLessThanOrEqual(peak, 1, "\(cue)")
            XCTAssertLessThan(Double(sound.L.count) / 48000, 0.4, "\(cue) is short")
        }
    }

    func testPanLeansTowardsTheSide() {
        for cue in [WebCue.select, .wall, .activate] {
            let left = VoiceCoilHaptics.web(cue, feel: "rubber", strength: 1, pan: -1)
            let right = VoiceCoilHaptics.web(cue, feel: "rubber", strength: 1, pan: 1)
            XCTAssertGreaterThan(energy(left.L), energy(left.R), "\(cue)")
            XCTAssertGreaterThan(energy(right.R), energy(right.L), "\(cue)")
        }
    }

    /// The maintainer, 2026-11-20: moving the selection feels like the skill wheel's tick, panned the same way.
    func testSelectIsTheWheelTick() {
        for pan in [-1.0, -0.3, 0, 0.6, 1] {
            let select = VoiceCoilHaptics.web(.select, feel: "rubber", strength: 0.8, pan: pan)
            let tick = VoiceCoilHaptics.tick(feel: "rubber", strength: 0.8, pan: pan)
            XCTAssertEqual(select.L, tick.L, "pan \(pan)"); XCTAssertEqual(select.R, tick.R, "pan \(pan)")
        }
    }

    func testStrengthScalesAndCuesDiffer() {
        let loud = VoiceCoilHaptics.web(.select, feel: "rubber", strength: 1, pan: 0)
        let soft = VoiceCoilHaptics.web(.select, feel: "rubber", strength: 0.3, pan: 0)
        XCTAssertLessThan(energy(soft.L), energy(loud.L) * 0.5)
        let deny = VoiceCoilHaptics.web(.deny, feel: "rubber", strength: 1, pan: 0)
        XCTAssertGreaterThan(deny.L.count, loud.L.count, "the refusal is a double knock, longer than a step")
        XCTAssertNotEqual(VoiceCoilHaptics.web(.open, feel: "rubber", strength: 1, pan: 0).L,
                          VoiceCoilHaptics.web(.close, feel: "rubber", strength: 1, pan: 0).L)
    }

    /// TASTE-406: each motion's cue is as long as the motion (design.md §3.4; the table is `ui/src/pad/cues.ts`).
    func testMotionCuesLastAsLongAsTheirMotion() {
        let motions: [(WebCue, Double)] = [(.page, 0.3), (.section, 0.3), (.drawerIn, 0.3), (.drawerOut, 0.18), (.moment, 0.3)]
        for (cue, seconds) in motions {
            let grains = VoiceCoilHaptics.webGrains(cue, strength: 1, pan: 0.6) ?? []
            let length = grains.map { ($0.delay ?? 0) + $0.duration }.max() ?? 0
            XCTAssertEqual(length, seconds, accuracy: 0.005, "\(cue)")
            XCTAssertEqual(PadRequests.cues.contains(cue.rawValue), true, "the page may ask for \(cue)")
        }
        let page = VoiceCoilHaptics.web(.page, feel: "rubber", strength: 1, pan: 0.6), back = VoiceCoilHaptics.web(.page, feel: "rubber", strength: 1, pan: -0.6)
        XCTAssertGreaterThan(page.R.map(abs).reduce(0, +), page.L.map(abs).reduce(0, +), "turning right leans right")
        XCTAssertGreaterThan(back.L.map(abs).reduce(0, +), back.R.map(abs).reduce(0, +))
    }

    /// TASTE-606: the dice in 工坊 › 主题 rattle and land — three knocks, each weaker and closer, then a heavier landing,
    /// all within 150 ms (more than five Bluetooth reports, a length class already measured on the bench) — and the page
    /// may ask for it.
    func testTheThemeRollRattlesAndLands() {
        let grains = VoiceCoilHaptics.webGrains(.themeRoll, strength: 1, pan: 0) ?? []
        XCTAssertEqual(grains.count, 4)
        let starts = grains.map { $0.delay ?? 0 }
        XCTAssertEqual(starts, starts.sorted())
        XCTAssertLessThan(starts[2] - starts[1], starts[1] - starts[0], "the knocks come closer, like a die settling")
        XCTAssertGreaterThan(grains[0].amp, grains[2].amp)
        let length = grains.map { ($0.delay ?? 0) + $0.duration }.max() ?? 0
        XCTAssertLessThanOrEqual(length, 0.15)
        XCTAssertTrue(PadRequests.cues.contains(WebCue.themeRoll.rawValue))
        XCTAssertEqual(WebCue.themeRoll.event, "web-theme-roll")
        let buffer = VoiceCoilHaptics.web(.themeRoll, feel: "rubber", strength: 1, pan: 0)
        XCTAssertGreaterThan(buffer.L.map(abs).reduce(0, +), 0)
    }

    /// REMIND-WHEEL: a scroll's or a time wheel's click is one sharp pulse (maintainer 12-08: not 3–5 small ones), and the
    /// page may ask for it.
    func testTheRatchetIsOneSharpPulse() {
        let click = VoiceCoilHaptics.webGrains(.ratchet, strength: 1, pan: 0.3) ?? []
        XCTAssertEqual(click.count, 1)
        guard let pulse = click.first else { return XCTFail("no click") }
        XCTAssertLessThanOrEqual(pulse.duration * pulse.freq, 2, "at most two cycles: one knock, not a buzz")
        XCTAssertNil(pulse.noise); XCTAssertNil(pulse.freqEnd)
        XCTAssertTrue(PadRequests.cues.contains(WebCue.ratchet.rawValue))
        // Scrolling clicks as fast as it goes: twice the speed, twice the clicks over the same time (ticks of 1/120 s).
        func clicks(perTick pixels: Double) -> Int {
            var ratchet = ScrollRatchet(); return (0..<100).filter { ratchet.moved(pixels, at: Double($0) / 120) != nil }.count
        }
        let pitch = ScrollRatchet.pitch
        XCTAssertEqual(clicks(perTick: pitch / 20), 5)
        XCTAssertEqual(clicks(perTick: pitch / 10), 10)
        XCTAssertEqual(clicks(perTick: -pitch / 10), 10, "either way")
        // Never denser than 20 a second (maintainer 12-08): a click every tick would be 120 a second.
        XCTAssertLessThanOrEqual(clicks(perTick: pitch), Int(100.0 / 120 / ScrollRatchet.gap) + 1)
        // Evenly spaced: a click every 10⅔ ticks, played where the mark fell, not on 11, 11, 10 ticks.
        var ratchet = ScrollRatchet()
        let times = (0..<240).compactMap { tick -> Double? in ratchet.moved(pitch * 3 / 32, at: Double(tick) / 120).map { Double(tick) / 120 + $0 } }
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }.dropFirst()
        XCTAssertGreaterThan(gaps.count, 15)
        for gap in gaps { XCTAssertEqual(gap, 32.0 / 3 / 120, accuracy: 1e-9) }
        let buffer = VoiceCoilHaptics.web(.ratchet, feel: "rubber", strength: 1, pan: 0.6)
        XCTAssertGreaterThan(buffer.R.map(abs).reduce(0, +), buffer.L.map(abs).reduce(0, +), "the minutes column leans right")
    }
}
