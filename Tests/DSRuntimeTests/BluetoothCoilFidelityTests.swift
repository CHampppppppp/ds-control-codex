import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// BT-CLICK: what the scroll click (`WebCue.ratchet`) is after the Bluetooth coil channel, against what USB plays.
///
/// USB: the cue buffer goes through the mixer of `HapticSynth` (48 kHz float, `softClip` at the output).
/// Bluetooth: `BluetoothReport.coilPCM` (the same `softClip`, mean of 16, int8 at 3 kHz), one report of 32 samples.
/// The controller's own playback is not known, so the 3 kHz samples are brought back to 48 kHz two ways (held, and
/// joined by straight lines) and both must stay close to the USB signal inside the band a coil can move (600 Hz).
final class BluetoothCoilFidelityTests: XCTestCase {
    private typealias Stereo = (L: [Float], R: [Float])

    private func click(_ strength: Double, pan: Double = 0) -> Stereo {
        VoiceCoilHaptics.web(.ratchet, feel: "", strength: strength, pan: pan)
    }
    /// What the USB audio device is given: the buffer played through the real mixer.
    private func usb(_ cue: Stereo) -> Stereo {
        let synth = HapticSynth(), count = cue.L.count
        synth.send(.play(id: "feedback", L: cue.L, R: cue.R, loop: false, .haptic))
        var left = [Float](repeating: 0, count: count), right = left, quiet = left, quiet2 = left
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            quiet.withUnsafeMutableBufferPointer { a in quiet2.withUnsafeMutableBufferPointer { b in
                synth.render(frames: count, coilLeft: l.baseAddress!, coilRight: r.baseAddress!,
                             audioLeft: a.baseAddress!, audioRight: b.baseAddress!)
            } }
        } }
        return (left, right)
    }
    /// The 3 kHz samples the controller is sent, as -1…1.
    private func bluetooth(_ cue: Stereo) -> Stereo {
        let pcm = BluetoothReport.coilPCM(left: cue.L, right: cue.R)
        func channel(_ offset: Int) -> [Float] {
            stride(from: offset, to: pcm.count, by: 2).map { Float(Int8(bitPattern: pcm[$0])) / 127 }
        }
        return (channel(0), channel(1))
    }
    /// Each 3 kHz sample held for its 16 samples.
    private func held(_ samples: [Float], count: Int) -> [Float] {
        (0..<count).map { $0 / 16 < samples.count ? samples[$0 / 16] : 0 }
    }
    /// Each 3 kHz sample at the middle of its 16 samples, joined by straight lines (silence before and after).
    private func joined(_ samples: [Float], count: Int) -> [Float] {
        func at(_ index: Int) -> Float { index >= 0 && index < samples.count ? samples[index] : 0 }
        return (0..<count).map { n in
            let x = (Double(n) - 7.5) / 16, k = Int(x.rounded(.down)), part = Float(x - Double(k))
            return at(k) * (1 - part) + at(k + 1) * part
        }
    }
    /// Second-order Butterworth low-pass at 600 Hz: about what a coil and a hand follow.
    private func band(_ signal: [Float]) -> [Double] {
        let w = 2 * Double.pi * 600 / 48_000, alpha = sin(w) / (2 * 0.70710678), a0 = 1 + alpha
        let b0 = (1 - cos(w)) / 2 / a0, b1 = (1 - cos(w)) / a0, a1 = -2 * cos(w) / a0, a2 = (1 - alpha) / a0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        return signal.map { sample in
            let x = Double(sample), y = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }
    private func energy(_ signal: [Double]) -> Double { signal.reduce(0) { $0 + $1 * $1 } }
    private func energy(_ signal: [Float]) -> Double { signal.reduce(0) { $0 + Double($1) * Double($1) } }
    /// How far `other` is from `reference` inside the band, in dB of the reference's energy (lower is closer).
    private func residual(_ other: [Float], from reference: [Float]) -> Double {
        let pad = [Float](repeating: 0, count: 960)   // 20 ms for the filter to ring out
        let a = band(reference + pad), b = band(other + pad)
        return 10 * log10(energy(zip(a, b).map { $0 - $1 }) / energy(a))
    }

    func testUSBPlaysTheCueThroughTheSoftClipAndNothingElse() {
        let cue = click(1), wire = usb(cue)
        XCTAssertEqual(wire.L.count, cue.L.count)
        for (played, made) in zip(wire.L, cue.L) { XCTAssertEqual(played, softClip(made), accuracy: 1e-6) }
        for (played, made) in zip(wire.R, cue.R) { XCTAssertEqual(played, softClip(made), accuracy: 1e-6) }
    }

    /// Both links are given one signal: every Bluetooth sample is the mean of the 16 USB samples it stands for.
    func testEveryBluetoothSampleIsTheMeanOfTheUSBSamplesItStandsFor() {
        for strength in [0.1, 0.5, 1.0] { for pan in [-1.0, 0, 0.6] {
            let cue = click(strength, pan: pan), wire = usb(cue), sent = bluetooth(cue)
            for (channel, samples) in [(wire.L, sent.L), (wire.R, sent.R)] {
                XCTAssertEqual(samples.count, (channel.count + 15) / 16)
                for (index, sample) in samples.enumerated() {
                    let range = (16 * index)..<min(16 * index + 16, channel.count)
                    let mean = channel[range].reduce(0, +) / 16
                    XCTAssertEqual(sample, mean, accuracy: 0.5 / 127 + 1e-5, "strength \(strength) pan \(pan) sample \(index)")
                }
            }
        } }
    }

    func testTheClickKeepsItsShapeAndEnergyThroughTheChannel() {
        // Residual limits by strength: the int8 steps are the same size, so a weaker click is coarser.
        for (strength, limit) in [(1.0, -28.0), (0.5, -26.0), (0.25, -23.0), (0.1, -18.0)] {
            let cue = click(strength), wire = usb(cue), sent = bluetooth(cue), count = wire.L.count
            let hold = residual(held(sent.L, count: count), from: wire.L)
            let line = residual(joined(sent.L, count: count), from: wire.L)
            let kept = 16 * energy(sent.L) / energy(wire.L)
            print(String(format: "BT click strength %.2f: held %.1f dB, joined %.1f dB, energy %.1f %%", strength, hold, line, 100 * kept))
            XCTAssertLessThan(hold, limit, "held, strength \(strength)")
            XCTAssertLessThan(line, limit, "joined, strength \(strength)")
            XCTAssertEqual(kept, 1, accuracy: strength < 0.2 ? 0.12 : 0.05, "energy, strength \(strength)")
        }
    }

    /// The peak is where it was and as high as it was: the knock is not rounded off or moved.
    func testThePeakStaysInPlace() {
        let cue = click(1), wire = usb(cue), sent = bluetooth(cue), count = wire.L.count
        func peak(_ signal: [Double]) -> (at: Int, value: Double) {
            let index = signal.indices.max { abs(signal[$0]) < abs(signal[$1]) }!
            return (index, signal[index])
        }
        let reference = peak(band(wire.L))
        for rebuilt in [held(sent.L, count: count), joined(sent.L, count: count)] {
            let other = peak(band(rebuilt))
            XCTAssertLessThanOrEqual(abs(other.at - reference.at), 12, "within a quarter of a millisecond")
            XCTAssertEqual(other.value / reference.value, 1, accuracy: 0.04)
        }
    }

    func testTheSideIsKept() {
        let left = bluetooth(click(1, pan: -1))
        XCTAssertTrue(left.R.allSatisfy { $0 == 0 }); XCTAssertGreaterThan(energy(left.L), 0)
        let cue = click(1, pan: 0.6), wire = usb(cue), sent = bluetooth(cue)
        let balance = 10 * log10(energy(sent.R) / energy(sent.L)), reference = 10 * log10(energy(wire.R) / energy(wire.L))
        XCTAssertEqual(balance, reference, accuracy: 0.2)
    }

    /// One click is one report: nothing of it waits for the stream clock, and the coil is at rest when it ends.
    func testOneClickIsOneReportThatEndsAtRest() throws {
        let cue = click(1), pcm = BluetoothReport.coilPCM(left: cue.L, right: cue.R)
        XCTAssertLessThanOrEqual(pcm.count, 64)
        XCTAssertLessThanOrEqual(abs(Int(Int8(bitPattern: pcm[pcm.count - 2]))), 1)
        var composer = BluetoothComposer()
        composer.play(coil: pcm)
        let report = try XCTUnwrap(composer.next(speaker: nil))
        XCTAssertEqual(Array(report[8..<10]), [0x92, 64])
        XCTAssertEqual(Array(report[10..<(10 + pcm.count)]), pcm)
        XCTAssertTrue(report[(10 + pcm.count)..<74].allSatisfy { $0 == 0 })
        XCTAssertFalse(composer.coiling); XCTAssertNil(composer.next(speaker: nil))
    }

    /// BT-CLICK (accelerometer bench 2026-12-08): the controller plays once it holds as many reports as the second
    /// buffer byte says, 8 for each. A cue asks for itself and no more, so a short one is never held back.
    func testACueTellsTheControllerToWaitForItselfOnly() throws {
        func header(_ samples: Int) throws -> [[UInt8]] {
            var composer = BluetoothComposer(), headers = [[UInt8]]()
            composer.play(coil: BluetoothReport.coilPCM(left: [Float](repeating: 0.1, count: samples), right: [Float](repeating: 0.1, count: samples)))
            while let report = composer.next(speaker: nil) { headers.append(Array(report[2..<7])) }
            return headers
        }
        let cue = click(1)
        var composer = BluetoothComposer()
        composer.play(coil: BluetoothReport.coilPCM(left: cue.L, right: cue.R))
        XCTAssertEqual(Array(try XCTUnwrap(composer.next(speaker: nil))[2..<7]), [0x91, 4, 0x66, 48, 8], "the scroll click plays as it arrives")
        for (reports, depth) in [(1, 8), (2, 16), (3, 24), (5, 40), (6, 48), (7, 48), (40, 48)] {
            let headers = try header(reports * 512)
            XCTAssertEqual(headers.count, reports)
            XCTAssertTrue(headers.allSatisfy { $0 == [0x91, 4, 0x66, 48, UInt8(depth)] }, "\(reports) reports")
        }
        XCTAssertEqual(try header(513).count, 2, "one sample over is a second report")
        XCTAssertEqual(try header(513).first, [0x91, 4, 0x66, 48, 16])
        // The speaker's reports are as they were, whatever the last cue was.
        composer.play(coil: BluetoothReport.coilPCM(left: cue.L, right: cue.R)); _ = composer.next(speaker: nil)
        let voice = [UInt8](repeating: 7, count: 2 * BluetoothComposer.speakerFrame)
        XCTAssertEqual(Array(try XCTUnwrap(composer.next(speaker: voice))[2..<7]), [0x91, 4, 0x66, 48, 48])
    }

    /// The report leaves when the click is asked for, not on a later tick of the stream clock.
    func testAClickIsWrittenAtOnce() {
        let hardware = FakeHIDSystem(), clock = ConnectionClock(), link = HIDConnection(system: hardware.system)
        link.tasks = ConnectionTasks(clock.scheduler); link.start(); defer { link.stop() }
        hardware.match?(hardware.endpoint(1, transport: "Bluetooth")); XCTAssertTrue(link.activate(1))
        let cue = click(1)
        for _ in 0..<3 {
            let before = hardware.reports.count
            XCTAssertTrue(link.playCoils(left: cue.L, right: cue.R) { XCTFail("\($0)") })
            XCTAssertEqual(hardware.reports.count, before + 1); XCTAssertEqual(hardware.reports.last?.1[8], 0x92)
            XCTAssertEqual(clock.active, 0, "no clock left running after a one-report click")
            clock.advance(ScrollRatchet.gap)
            XCTAssertEqual(hardware.reports.count, before + 1)
        }
    }
}
