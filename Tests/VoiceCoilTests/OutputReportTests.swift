import XCTest
import VoiceCoil

/// A2：输出报告字节。
final class OutputReportTests: XCTestCase {
    func testUnlockOnlySetsCompatibleRumbleWithMotorsAtZero() {
        let r = OutputReport.unlock()
        XCTAssertEqual(r.count, 63)
        XCTAssertEqual(r[0], 0x02)
        XCTAssertEqual(r[1], 0x01)
        XCTAssertEqual(Array(r[2...]), [UInt8](repeating: 0, count: 61))
    }

    func testTriggersLandInTheirSlots() {
        let right = TriggerBytes((1...11).map { UInt8($0) })!
        let left = TriggerBytes((101...111).map { UInt8($0) })!
        let cases: [(OutputState, UInt8, [UInt8]?, [UInt8]?)] = [
            (OutputState(rightTrigger: right), 0x04, right.bytes, nil),
            (OutputState(leftTrigger: left), 0x08, nil, left.bytes),
            (OutputState(rightTrigger: right, leftTrigger: left), 0x0C, right.bytes, left.bytes),
        ]
        for (state, flag0, r11, l22) in cases {
            let r = OutputReport.make(state)
            XCTAssertEqual(r[1], flag0)
            XCTAssertEqual(Array(r[11...21]), r11 ?? [UInt8](repeating: 0, count: 11))
            XCTAssertEqual(Array(r[22...32]), l22 ?? [UInt8](repeating: 0, count: 11))
        }
    }

    func testTriggerBytesMustBeElevenLong() {
        XCTAssertNil(TriggerBytes([]))
        XCTAssertNil(TriggerBytes([UInt8](repeating: 0, count: 10)))
        XCTAssertNil(TriggerBytes([UInt8](repeating: 0, count: 12)))
        XCTAssertNotNil(TriggerBytes([UInt8](repeating: 0, count: 11)))
    }

    func testSpeakerRouteBytesMatchTheProbe() {
        let on = OutputReport.make(OutputState(route: .speaker))
        XCTAssertEqual(on[1], 0xA0)
        XCTAssertEqual(on[2], 0x80)
        XCTAssertEqual(on[6], 0x64)
        XCTAssertEqual(on[8], 0x30)
        XCTAssertEqual(on[38], 0x02)

        let off = OutputReport.make(OutputState(route: .headphones))
        XCTAssertEqual(off[1], 0x80)
        XCTAssertEqual(off[8], 0x00)
        XCTAssertEqual(off[2], 0x00)
    }

    func testEmptyStateTouchesNothing() {
        let r = OutputReport.make(OutputState())
        XCTAssertEqual(r[0], 0x02)
        XCTAssertEqual(Array(r[1...]), [UInt8](repeating: 0, count: 62))
    }

    func testResetTurnsTriggersOffAndRoutesToHeadphones() {
        let r = OutputReport.reset()
        XCTAssertEqual(r[1], 0x04 | 0x08 | 0x80)
        XCTAssertEqual(r[11], 0x05)
        XCTAssertEqual(r[22], 0x05)
        XCTAssertEqual(r[8], 0x00)
    }

    /// 属性测试：任意状态组合生成的常规报告都不出现「兼容震动 / 震动选择」，以免关掉音圈。
    func testNoRegularReportEverDisablesTheVoiceCoils() {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed >> 33 }
        func randomTrigger() -> TriggerBytes? {
            next() % 3 == 0 ? nil : TriggerBytes((0..<11).map { _ in UInt8(truncatingIfNeeded: next()) })
        }
        let routes: [SpeakerRoute?] = [nil, .speaker, .headphones]
        for _ in 0..<2000 {
            let state = OutputState(rightTrigger: randomTrigger(), leftTrigger: randomTrigger(),
                                    route: routes[Int(next() % 3)])
            let r = OutputReport.make(state)
            XCTAssertEqual(r[1] & 0x03, 0, "valid_flag0 0x01/0x02 for \(state)")
            XCTAssertEqual(r[39] & 0x04, 0, "valid_flag2 0x04 for \(state)")
            XCTAssertEqual(r[3], 0)
            XCTAssertEqual(r[4], 0)
        }
        XCTAssertEqual(OutputReport.reset()[1] & 0x03, 0)
    }
}
