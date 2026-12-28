// USB 输入报告 0x01 与 IMU 校准特征报告 0x05 的解析（R4、R5 的设备侧，验证 A1）。
//
// 字节布局沿用 Linux drivers/hid/hid-playstation.c 的 `struct dualsense_input_report`，
// 解析逻辑移植自上游 DualSense Haptic Designer 的 device/inputReport.ts（MIT，见 THIRD_PARTY_NOTICES.md）。
// 与上游不同：IOHID 回调给的缓冲区**带报告 ID**，所以下面的偏移都比上游多 1。只做 USB；蓝牙不在范围内。
//
//   [0]      报告 ID 0x01
//   [1..4]   左摇杆 x/y、右摇杆 x/y（0..255，128 居中；y 向下为正）
//   [5..6]   L2 / R2 行程（0..255）
//   [8]      低 4 位十字键（0 北，顺时针，8 = 松开）；0x10 □ 0x20 ✕ 0x40 ○ 0x80 △
//   [9]      0x01 L1 0x02 R1 0x04 L2 0x08 R2 0x10 Create 0x20 Options 0x40 L3 0x80 R3
//   [10]     0x01 PS 0x02 触控板按下 0x04 麦克风键（Edge 还有 0x10/0x20 Fn、0x40/0x80 背键）
//   [16..21] 陀螺 pitch / yaw / roll，int16 小端
//   [22..27] 加速度 x / y / z，int16 小端（平放面朝上时 y ≈ +1 g）
//   [28..31] 传感器时间戳，uint32 小端，3 MHz 计数（会回绕）
//   [33..40] 两个触点，各 4 字节：b0 最高位为 1 表示「没按着」，低 7 位是触点 id；x 12 位（0..1919）、y 12 位（0..1079）
//   [53]     电量：低 4 位 0..10，高 4 位 0 放电 / 1 充电 / 2 充满

import Foundation

public struct Buttons: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let cross = Buttons(rawValue: 1 << 0)
    public static let circle = Buttons(rawValue: 1 << 1)
    public static let square = Buttons(rawValue: 1 << 2)
    public static let triangle = Buttons(rawValue: 1 << 3)
    public static let l1 = Buttons(rawValue: 1 << 4)
    public static let r1 = Buttons(rawValue: 1 << 5)
    public static let l2 = Buttons(rawValue: 1 << 6)
    public static let r2 = Buttons(rawValue: 1 << 7)
    public static let l3 = Buttons(rawValue: 1 << 8)
    public static let r3 = Buttons(rawValue: 1 << 9)
    public static let create = Buttons(rawValue: 1 << 10)
    public static let options = Buttons(rawValue: 1 << 11)
    public static let ps = Buttons(rawValue: 1 << 12)
    public static let touchpad = Buttons(rawValue: 1 << 13)
    public static let mute = Buttons(rawValue: 1 << 14)
    public static let dpadUp = Buttons(rawValue: 1 << 15)
    public static let dpadDown = Buttons(rawValue: 1 << 16)
    public static let dpadLeft = Buttons(rawValue: 1 << 17)
    public static let dpadRight = Buttons(rawValue: 1 << 18)
    public static let fnLeft = Buttons(rawValue: 1 << 19)
    public static let fnRight = Buttons(rawValue: 1 << 20)
    public static let paddleLeft = Buttons(rawValue: 1 << 21)
    public static let paddleRight = Buttons(rawValue: 1 << 22)

    /// 与上游 ButtonName 同名，页面按名字取。
    public static let named: [(String, Buttons)] = [
        ("cross", .cross), ("circle", .circle), ("square", .square), ("triangle", .triangle),
        ("l1", .l1), ("r1", .r1), ("l2", .l2), ("r2", .r2), ("l3", .l3), ("r3", .r3),
        ("create", .create), ("options", .options), ("ps", .ps), ("touchpad", .touchpad), ("mute", .mute),
        ("dpadUp", .dpadUp), ("dpadDown", .dpadDown), ("dpadLeft", .dpadLeft), ("dpadRight", .dpadRight),
        ("fnLeft", .fnLeft), ("fnRight", .fnRight), ("paddleLeft", .paddleLeft), ("paddleRight", .paddleRight),
    ]

    public var names: [String] { Self.named.filter { contains($0.1) }.map(\.0) }
}

public struct TouchPoint: Equatable, Sendable {
    public var active = false
    public var id = 0
    public var x = 0     // 0..1919
    public var y = 0     // 0..1079
    public init(active: Bool = false, id: Int = 0, x: Int = 0, y: Int = 0) { self.active = active; self.id = id; self.x = x; self.y = y }
}

public struct InputState: Equatable, Sendable {
    public var leftX = 0.0, leftY = 0.0, rightX = 0.0, rightY = 0.0   // -1..1
    public var l2 = 0.0, r2 = 0.0                                     // 0..1
    public var buttons: Buttons = []
    /// 陀螺 deg/s：[pitch(x), yaw(y), roll(z)]
    public var gyro: SIMD3<Double> = .zero
    /// 加速度 g：[x, y, z]
    public var accel: SIMD3<Double> = [0, 1, 0]
    /// 3 MHz 计数，会回绕
    public var timestamp: UInt32 = 0
    public var touch = [TouchPoint(), TouchPoint()]
    public var battery = 0                                            // 0..100
    public var charging = false
    public init() {}
}

/// 一个轴的校准：值 = (raw − bias) × numer / denom，单位见 InputReport 的分辨率常量。
public struct AxisCalibration: Equatable, Sendable {
    public var bias: Double, numer: Double, denom: Double
    public init(bias: Double, numer: Double, denom: Double) { self.bias = bias; self.numer = numer; self.denom = denom }
}

public struct ImuCalibration: Equatable, Sendable {
    public var gyro: [AxisCalibration]
    public var accel: [AxisCalibration]
    /// 没读到或读到无效数据时用：陀螺按 16.384 LSB/(deg/s)，加速度按 8192 LSB/g。
    public static let identity = ImuCalibration(
        gyro: Array(repeating: AxisCalibration(bias: 0, numer: InputReport.gyroResPerDegS, denom: 16.384), count: 3),
        accel: Array(repeating: AxisCalibration(bias: 0, numer: 1, denom: 1), count: 3))
}

public enum InputReport {
    public static let reportID: UInt8 = 0x01
    public static let length = 64
    public static let calibrationReportID: UInt8 = 0x05
    public static let calibrationLength = 41
    /// 校准后数值的分辨率，与 hid-playstation 一致。
    public static let gyroResPerDegS = 1024.0
    public static let accResPerG = 8192.0
    /// 传感器时间戳频率。
    public static let timestampHz = 3_000_000.0

    /// 解析 USB 输入报告（带报告 ID）。不是 0x01 或长度不足返回 nil。
    public static func parse(_ r: [UInt8], calibration cal: ImuCalibration = .identity) -> InputState? {
        guard r.count >= length, r[0] == reportID else { return nil }
        func s16(_ o: Int) -> Double { Double(Int16(bitPattern: UInt16(r[o]) | UInt16(r[o + 1]) << 8)) }
        func axis(_ v: UInt8) -> Double { max(-1, min(1, (Double(v) - 128) / 127)) }
        func apply(_ c: AxisCalibration, _ raw: Double) -> Double { c.denom == 0 ? raw : (raw - c.bias) * c.numer / c.denom }

        var s = InputState()
        s.leftX = axis(r[1]); s.leftY = axis(r[2]); s.rightX = axis(r[3]); s.rightY = axis(r[4])
        s.l2 = Double(r[5]) / 255; s.r2 = Double(r[6]) / 255
        s.buttons = buttons(r[8], r[9], r[10])
        for i in 0..<3 {
            s.gyro[i] = apply(cal.gyro[i], s16(16 + 2 * i)) / gyroResPerDegS
            s.accel[i] = apply(cal.accel[i], s16(22 + 2 * i)) / accResPerG
        }
        s.timestamp = UInt32(r[28]) | UInt32(r[29]) << 8 | UInt32(r[30]) << 16 | UInt32(r[31]) << 24
        for i in 0..<2 {
            let p = 33 + 4 * i
            s.touch[i] = TouchPoint(active: r[p] & 0x80 == 0, id: Int(r[p] & 0x7F),
                                    x: Int(r[p + 1]) | Int(r[p + 2] & 0x0F) << 8,
                                    y: Int(r[p + 2] >> 4) | Int(r[p + 3]) << 4)
        }
        let cap = Int(r[53] & 0x0F), chg = r[53] >> 4
        s.charging = chg == 1
        s.battery = chg == 2 ? 100 : min(cap * 10 + 5, 100)
        return s
    }

    static func buttons(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8) -> Buttons {
        var b: Buttons = []
        let hat = b0 & 0x0F                      // 0 北 1 东北 … 7 西北，8 松开
        if [0, 1, 7].contains(hat) { b.insert(.dpadUp) }
        if [1, 2, 3].contains(hat) { b.insert(.dpadRight) }
        if [3, 4, 5].contains(hat) { b.insert(.dpadDown) }
        if [5, 6, 7].contains(hat) { b.insert(.dpadLeft) }
        let bits: [(UInt8, UInt8, Buttons)] = [
            (b0, 0x10, .square), (b0, 0x20, .cross), (b0, 0x40, .circle), (b0, 0x80, .triangle),
            (b1, 0x01, .l1), (b1, 0x02, .r1), (b1, 0x04, .l2), (b1, 0x08, .r2),
            (b1, 0x10, .create), (b1, 0x20, .options), (b1, 0x40, .l3), (b1, 0x80, .r3),
            (b2, 0x01, .ps), (b2, 0x02, .touchpad), (b2, 0x04, .mute),
            (b2, 0x10, .fnLeft), (b2, 0x20, .fnRight), (b2, 0x40, .paddleLeft), (b2, 0x80, .paddleRight),
        ]
        for (byte, mask, button) in bits where byte & mask != 0 { b.insert(button) }
        return b
    }

    /// 解析校准特征报告 0x05（带报告 ID，41 字节），算法同 hid-playstation `dualsense_get_calibration_data`。
    /// 数据明显不对（有些仿制手柄）时返回 identity。
    public static func parseCalibration(_ r: [UInt8]) -> ImuCalibration {
        guard r.count >= calibrationLength, r[0] == calibrationReportID else { return .identity }
        func s16(_ o: Int) -> Double { Double(Int16(bitPattern: UInt16(r[o]) | UInt16(r[o + 1]) << 8)) }
        let speed2x = s16(19) + s16(21)
        let gyro = [(1, 7, 9), (3, 11, 13), (5, 15, 17)].map { bias, plus, minus in
            AxisCalibration(bias: s16(bias), numer: speed2x * gyroResPerDegS, denom: s16(plus) - s16(minus))
        }
        let accel = [(23, 25), (27, 29), (31, 33)].map { plus, minus in
            let range2g = s16(plus) - s16(minus)
            return AxisCalibration(bias: s16(plus) - range2g / 2, numer: 2 * accResPerG, denom: range2g)
        }
        let sane = (gyro + accel).allSatisfy { $0.denom != 0 && abs($0.numer / $0.denom) < 1e4 }
        return sane ? ImuCalibration(gyro: gyro, accel: accel) : .identity
    }
}
