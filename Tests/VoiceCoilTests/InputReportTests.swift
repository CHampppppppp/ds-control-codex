import XCTest
@testable import VoiceCoil

/// A1：输入报告解析。真机录的数据（`--dump-input`）验证偏移和单位，构造的报告逐位覆盖按钮、触点和边界。
final class InputReportTests: XCTestCase {
    /// Fixtures/input-resting.hex：手柄平放桌上、不碰，录 1 秒（2026-11-15，USB）。
    func loadFixture(_ name: String) throws -> (calibration: [UInt8], reports: [[UInt8]]) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
        var calibration: [UInt8] = []
        var reports: [[UInt8]] = []
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("# calibration ") { calibration = hex(line.dropFirst(14)) }
            else if !line.hasPrefix("#") { reports.append(hex(line)) }
        }
        return (calibration, reports)
    }

    func hex<S: StringProtocol>(_ s: S) -> [UInt8] {
        var out: [UInt8] = []
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    /// 一个「什么都没按」的报告：摇杆居中、十字键松开、两个触点都没按着。
    func blank() -> [UInt8] {
        var r = [UInt8](repeating: 0, count: InputReport.length)
        r[0] = 0x01
        r[1...4] = [128, 128, 128, 128]
        r[8] = 0x08
        r[33] = 0x80; r[37] = 0x80
        return r
    }

    func testRecordedRestingReportsHaveSaneValues() throws {
        let (calBytes, reports) = try loadFixture("input-resting.hex")
        XCTAssertGreaterThan(reports.count, 200)
        let cal = InputReport.parseCalibration(calBytes)
        XCTAssertNotEqual(cal, .identity, "真机的校准报告应能解析")
        var last: UInt32?
        for r in reports {
            let s = try XCTUnwrap(InputReport.parse(r, calibration: cal))
            let g = (s.accel * s.accel).sum().squareRoot()
            XCTAssertEqual(g, 1, accuracy: 0.05, "静止时加速度模长 ≈ 1 g")
            XCTAssertLessThan(max(abs(s.gyro.x), abs(s.gyro.y), abs(s.gyro.z)), 3, "静止时陀螺 < 3 deg/s")
            XCTAssertEqual(s.buttons, [])
            XCTAssertFalse(s.touch[0].active || s.touch[1].active)
            XCTAssertLessThan(max(abs(s.leftX), abs(s.leftY), abs(s.rightX), abs(s.rightY)), 0.15)
            if let last {
                // USB 每 4 ms 一个报告，3 MHz 计数 → 约 12000
                let dt = Double(s.timestamp &- last) / InputReport.timestampHz
                XCTAssertEqual(dt, 0.004, accuracy: 0.002)
            }
            last = s.timestamp
        }
    }

    func testEveryButtonBit() {
        let cases: [(Int, UInt8, Buttons)] = [
            (8, 0x10, .square), (8, 0x20, .cross), (8, 0x40, .circle), (8, 0x80, .triangle),
            (9, 0x01, .l1), (9, 0x02, .r1), (9, 0x04, .l2), (9, 0x08, .r2),
            (9, 0x10, .create), (9, 0x20, .options), (9, 0x40, .l3), (9, 0x80, .r3),
            (10, 0x01, .ps), (10, 0x02, .touchpad), (10, 0x04, .mute),
            (10, 0x10, .fnLeft), (10, 0x20, .fnRight), (10, 0x40, .paddleLeft), (10, 0x80, .paddleRight),
        ]
        for (byte, mask, button) in cases {
            var r = blank()
            r[byte] |= mask
            XCTAssertEqual(InputReport.parse(r)?.buttons, button, "\(button)")
        }
        XCTAssertEqual(Buttons.named.count, 23)
    }

    func testDpadHat() {
        let cases: [(UInt8, Buttons)] = [
            (0, .dpadUp), (1, [.dpadUp, .dpadRight]), (2, .dpadRight), (3, [.dpadRight, .dpadDown]),
            (4, .dpadDown), (5, [.dpadDown, .dpadLeft]), (6, .dpadLeft), (7, [.dpadLeft, .dpadUp]), (8, []), (15, []),
        ]
        for (hat, expected) in cases {
            var r = blank()
            r[8] = hat
            XCTAssertEqual(InputReport.parse(r)?.buttons, expected, "hat \(hat)")
        }
        var r = blank()
        r[8] = 0x22   // 东 + ✕：低 4 位与高 4 位互不干扰
        XCTAssertEqual(InputReport.parse(r)?.buttons, [.dpadRight, .cross])
        XCTAssertEqual(InputReport.parse(r)?.buttons.names, ["cross", "dpadRight"])
    }

    func testSticksAndTriggers() throws {
        var r = blank()
        r[1...6] = [0, 255, 128, 64, 0, 255]
        let s = try XCTUnwrap(InputReport.parse(r))
        XCTAssertEqual(s.leftX, -1)
        XCTAssertEqual(s.leftY, 1)
        XCTAssertEqual(s.rightX, 0)
        XCTAssertEqual(s.rightY, -64.0 / 127, accuracy: 1e-9)
        XCTAssertEqual([s.l2, s.r2], [0, 1])
    }

    func testTouchPressAndRelease() throws {
        var r = blank()
        // 触点 0：按着，id 5，x = 1919（0x77F），y = 1079（0x437）
        r[33] = 0x05; r[34] = 0x7F; r[35] = 0x77; r[36] = 0x43
        // 触点 1：抬起（最高位 1），id 9，坐标仍照常解析
        r[37] = 0x89; r[38] = 0x10; r[39] = 0x20; r[40] = 0x03
        let s = try XCTUnwrap(InputReport.parse(r))
        XCTAssertEqual(s.touch[0], TouchPoint(active: true, id: 5, x: 1919, y: 1079))
        XCTAssertEqual(s.touch[1], TouchPoint(active: false, id: 9, x: 0x010, y: 0x032))
    }

    func testTimestampAndImuRaw() throws {
        var r = blank()
        r[28...31] = [0xFF, 0xFF, 0xFF, 0xFF]
        // 未校准：陀螺 16.384 LSB = 1 deg/s，加速度 8192 LSB = 1 g
        r[16] = 0x00; r[17] = 0x40        // 16384 → 1000 deg/s
        r[22] = 0x00; r[23] = 0xE0        // −8192 → −1 g
        let s = try XCTUnwrap(InputReport.parse(r))
        XCTAssertEqual(s.timestamp, .max)
        XCTAssertEqual(s.gyro.x, 1000, accuracy: 1e-9)
        XCTAssertEqual(s.accel.x, -1, accuracy: 1e-9)
        // 回绕：下一帧时间戳 0x00000BB8 与上一帧的差按无符号减法算
        XCTAssertEqual(UInt32(0x0BB8) &- s.timestamp, 0x0BB9)
    }

    func testBattery() throws {
        var r = blank()
        r[53] = 0x07
        XCTAssertEqual(InputReport.parse(r).map { [$0.battery, $0.charging ? 1 : 0] }, [75, 0])
        r[53] = 0x13
        XCTAssertEqual(InputReport.parse(r).map { [$0.battery, $0.charging ? 1 : 0] }, [35, 1])
        r[53] = 0x2A
        XCTAssertEqual(InputReport.parse(r)?.battery, 100)
    }

    func testRejectsOtherReports() {
        var r = blank()
        r[0] = 0x31
        XCTAssertNil(InputReport.parse(r))
        XCTAssertNil(InputReport.parse(Array(blank().prefix(63))))
    }

    func testCalibrationMath() throws {
        let (calBytes, _) = try loadFixture("input-resting.hex")
        let cal = InputReport.parseCalibration(calBytes)
        // 按 hid-playstation：gyro numer = (speed+ + speed−) × 1024，denom = plus − minus；accel bias = plus − range/2
        func s16(_ o: Int) -> Double { Double(Int16(bitPattern: UInt16(calBytes[o]) | UInt16(calBytes[o + 1]) << 8)) }
        XCTAssertEqual(cal.gyro[0], AxisCalibration(bias: s16(1), numer: (s16(19) + s16(21)) * 1024, denom: s16(7) - s16(9)))
        let range = s16(23) - s16(25)
        XCTAssertEqual(cal.accel[0], AxisCalibration(bias: s16(23) - range / 2, numer: 16384, denom: range))
    }

    func testBadCalibrationFallsBackToIdentity() {
        XCTAssertEqual(InputReport.parseCalibration([]), .identity)
        XCTAssertEqual(InputReport.parseCalibration([UInt8](repeating: 0, count: 41)), .identity)   // 报告 ID 不对
        var zeros = [UInt8](repeating: 0, count: 41)
        zeros[0] = 0x05
        XCTAssertEqual(InputReport.parseCalibration(zeros), .identity)                              // denom = 0
    }
}
