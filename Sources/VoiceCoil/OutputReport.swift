// DualSense USB 输出报告 0x02 的构造。纯函数，不碰设备，便于测试。
//
// 报告布局（USB，共 63 字节，含报告 ID）：
//   [0]      报告 ID 0x02
//   [1...]   公共块（Linux hid-playstation `dualsense_output_report_common`），公共块第 i 字节 = report[1 + i]
//
// 本文件用到的字节：
//   report[1]  valid_flag0   0x01 兼容震动  0x02 震动选择（**关闭音圈**，见下）  0x04 右扳机  0x08 左扳机
//                            0x20 扬声器音量  0x80 音频控制（路由）
//   report[2]  valid_flag1   0x80 audio_control2
//   report[3]  右马达（小，偏高频）   report[4] 左马达（大，偏低频）
//   report[6]  扬声器音量（0x64 实测可用）
//   report[8]  音频控制：高 4 位为输出路由，0x30 = 扬声器，0x00 = 耳机口
//   report[11] 右扳机模式，report[12...21] 右扳机参数
//   report[22] 左扳机模式，report[23...32] 左扳机参数
//   report[38] audio_control2（扬声器路由时置 0x02，实测必需）
//   report[39] valid_flag2   0x04 新固件兼容震动
//
// 实测结论（2026-11，macOS，USB）：
//   - 0x02「震动选择」会让手柄改用模拟马达、关掉音圈，而且发送方退出后手柄仍记住这个状态，直到拔插。
//   - 只发 valid_flag0 = 0x01、两个马达值为 0 的报告，可以不拔插把音圈切回来（= unlock()）。
//   - 所以：**除 unlock() 外，本库生成的任何报告都不置 0x01 / 0x02，也不置 valid_flag2 0x04。**

/// 扳机效果的 11 个字节：模式 + 10 个参数。编码（Nielk1 方案）由页面层负责，这里只管放到正确的位置。
public struct TriggerBytes: Equatable, Sendable {
    public let bytes: [UInt8]

    /// 长度不是 11 返回 nil。
    public init?(_ bytes: [UInt8]) {
        guard bytes.count == 11 else { return nil }
        self.bytes = bytes
    }

    /// 关闭扳机效果（模式 0x05，参数全 0）。
    public static let off = TriggerBytes([0x05] + [UInt8](repeating: 0, count: 10))!
}

/// 声道 1/2 送到哪里。
public enum SpeakerRoute: Equatable, Sendable {
    case speaker      // 手柄内置扬声器（只放右声道）
    case headphones   // 耳机口（默认）
}

/// 试验程序对手柄输出状态的完整描述。每次整份发送：分开发会互相盖掉（DS Control 的教训）。
/// 字段为 nil 表示不碰该功能（对应 valid 标志不置位）。
public struct OutputState: Equatable, Sendable {
    public var rightTrigger: TriggerBytes?
    public var leftTrigger: TriggerBytes?
    public var route: SpeakerRoute?

    public init(rightTrigger: TriggerBytes? = nil, leftTrigger: TriggerBytes? = nil, route: SpeakerRoute? = nil) {
        self.rightTrigger = rightTrigger
        self.leftTrigger = leftTrigger
        self.route = route
    }
}

public enum OutputReport {
    public static let length = 63
    public static let reportID: UInt8 = 0x02

    static func blank() -> [UInt8] {
        var r = [UInt8](repeating: 0, count: length)
        r[0] = reportID
        return r
    }

    /// 常规报告。永不置 0x01 / 0x02 / valid_flag2 0x04（见文件头）。
    public static func make(_ state: OutputState) -> [UInt8] {
        var r = blank()
        if let t = state.rightTrigger {
            r[1] |= 0x04
            r.replaceSubrange(11...21, with: t.bytes)
        }
        if let t = state.leftTrigger {
            r[1] |= 0x08
            r.replaceSubrange(22...32, with: t.bytes)
        }
        switch state.route {
        case .speaker?:
            r[1] |= 0x80 | 0x20
            r[2] |= 0x80
            r[6] = 0x64
            r[8] = 0x30
            r[38] = 0x02
        case .headphones?:
            r[1] |= 0x80
            r[8] = 0x00
        case nil:
            break
        }
        return r
    }

    /// 音圈解锁：只置兼容震动 0x01、两个马达为 0。连接建立时发一次。
    public static func unlock() -> [UInt8] {
        var r = blank()
        r[1] = 0x01
        return r
    }

    /// 退出时的复位：两个扳机关闭，声音改回耳机口。音圈保持开启（不发 0x02）。
    public static func reset() -> [UInt8] {
        make(OutputState(rightTrigger: .off, leftTrigger: .off, route: .headphones))
    }
}
