import Foundation
import IOKit
import XCTest
@testable import ds_pad

/// BT-CLICK, on hardware: what the coils really do with the scroll click over Bluetooth, read from the controller's own
/// accelerometer (the coils are too quiet for a microphone, maintainer 2026-12-08).
///
/// Opt-in: quit DS Control (it holds the controller), lay the controller still on a table, then
///   DSCTRL_TEST_PHYSICAL_CLICK=/path/to/log swift test --filter BluetoothClickHardwareTests
/// The log has one line per input report (`S host sensor ax ay az gx gy gz`) and one per click sent (`M host label`);
/// it is for analysis by hand.
final class BluetoothClickHardwareTests: XCTestCase {
    func testRecordClicksWithTheAccelerometer() throws {
        guard let path = ProcessInfo.processInfo.environment["DSCTRL_TEST_PHYSICAL_CLICK"] else { throw XCTSkip("opt-in") }
        let link = HIDConnection(system: .live()); link.start(); defer { link.stop() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let id = try XCTUnwrap(link.devices.count == 1 ? link.devices.first : nil, "one controller, and DS Control quit")
        XCTAssertTrue(link.activate(id)); guard link.transport == .bluetooth else { return XCTFail("Bluetooth required") }
        var lines = [String]()
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        let cancel = link.subscribeInput { report in
            guard report.reportID == 0x31, BluetoothReport.validInput(report.bytes), report.bytes[1] & 2 == 0 else { return }
            let b = report.bytes
            func s16(_ at: Int) -> Int { Int(Int16(bitPattern: UInt16(b[at]) | UInt16(b[at + 1]) << 8)) }
            let sensor = UInt32(b[29]) | UInt32(b[30]) << 8 | UInt32(b[31]) << 16 | UInt32(b[32]) << 24
            lines.append(String(format: "S %.6f %u %d %d %d %d %d %d", now(), sensor, s16(23), s16(25), s16(27), s16(17), s16(19), s16(21)))
        }; defer { cancel() }
        func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func play(_ left: [Float], _ right: [Float], _ label: String) {
            lines.append(String(format: "M %.6f %@", now(), label))
            XCTAssertTrue(link.playCoils(left: left, right: right) { XCTFail("Coil write failed: \($0)") })
        }
        let strength = Double(ProcessInfo.processInfo.environment["DSCTRL_TEST_CLICK_STRENGTH"] ?? "") ?? 1
        let click = VoiceCoilHaptics.web(.ratchet, feel: "", strength: strength, pan: 0)
        let packet = 512   // one report: 32 samples at 3 kHz
        func quiet(_ packets: Int) -> [Float] { [Float](repeating: 0, count: packets * packet) }
        var seed: UInt64 = 7
        func jitter() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) * 0.0075 }
        // DSCTRL_TEST_CLICK_PLAN: comma-separated, each played `count` times, `gap` seconds apart:
        //   tailN  the click, then N reports of silence        leadN  N reports of silence, then the click
        //   pairMS two lone clicks MS milliseconds apart       trainMS 12 clicks in one stream, MS apart
        let environment = ProcessInfo.processInfo.environment
        let plan = (environment["DSCTRL_TEST_CLICK_PLAN"] ?? "tail0,tail1,tail2,tail3,tail6,pair60").split(separator: ",").map(String.init)
        let count = Int(environment["DSCTRL_TEST_CLICK_COUNT"] ?? "") ?? 25, gap = Double(environment["DSCTRL_TEST_CLICK_GAP"] ?? "") ?? 0.3
        wait(1.0)
        let tone = (0..<(2 * packet)).map { Float(0.6 * sin(2 * Double.pi * 170 * Double($0) / 48_000)) }
        for entry in plan {
            // "tone@8/48": the same with the controller's two buffer bytes set to 8 and 48.
            let parts = entry.split(separator: "@"), item = String(parts[0])
            BluetoothComposer.probeDepths = nil
            if parts.count == 2 {
                let depths = parts[1].split(separator: "/").compactMap { UInt8($0) }
                if depths.count == 2 { BluetoothComposer.probeDepths = (depths[0], depths[1]) }
            }
            let number = Int(item.drop { !$0.isNumber }) ?? 0
            if item == "flush" {   // whatever the controller still holds comes out
                BluetoothComposer.probeDepths = (48, 8); play(quiet(12), quiet(12), "flush"); wait(0.5); BluetoothComposer.probeDepths = nil; continue
            }
            for _ in 0..<count {
                var length = 0.0107
                if item.hasPrefix("tone") { play(tone, tone, entry); length *= 2 }
                else if item.hasPrefix("tail") { play(click.L + quiet(number), click.R + quiet(number), entry); length *= Double(number + 1) }
                else if item.hasPrefix("lead") { play(quiet(number) + click.L, quiet(number) + click.R, item); length *= Double(number + 1) }
                else if item.hasPrefix("pair") { play(click.L, click.R, item); wait(Double(number) / 1000); play(click.L, click.R, item + "b"); length += Double(number) / 1000 }
                else if item.hasPrefix("scan") || item.hasPrefix("steady") {
                    // The accelerometer is read on the link's beat, and so is the report's arrival: to see the click at
                    // every phase it is moved inside the stream, a third of a millisecond at a time.
                    let around = item.hasPrefix("steady") ? number : 0
                    for shift in stride(from: 0, to: 46, by: 2) {
                        var sound = quiet(around) + [Float](repeating: 0, count: 16 * shift) + click.L
                        let total = item.hasPrefix("steady") ? around : max(0, number * packet - sound.count)
                        sound += item.hasPrefix("steady") ? quiet(total) : [Float](repeating: 0, count: total)
                        play(sound, sound, "\(item) \(shift)")
                        wait(Double(sound.count) / 48_000 + gap + jitter())
                    }
                    continue
                }
                else if item.hasPrefix("train") {
                    let step = number * 48, clicks = 12
                    var train = [Float](repeating: 0, count: clicks * step)
                    for index in 0..<clicks { for (offset, sample) in click.L.enumerated() { train[index * step + offset] = sample } }
                    play(train, train, "\(item) \(step) \(clicks)"); length = Double(train.count) / 48_000
                }
                wait(length + gap + jitter())
            }
            wait(0.3)
        }
        link.stopCoils(); BluetoothComposer.probeDepths = nil
        try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        print("wrote \(lines.count) lines to \(path)")
    }
}
