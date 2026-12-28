// FeedbackCatalog：DS Control 现有马达反馈的音圈版本（R3）。
//
// 来源：DS Control `Sources/ds-pad/HapticPresets.swift`（main 4fa5ecf）里 `pulses` 非空的 11 个预设（导航纹理已随 AX 路线删除，现为 10 个），
// 时间线与强度原样拷贝。DS Control 是可执行目标，不能被别的目标导入，所以只能拷贝；接回 DS Control 时改成共用。
// 带扳机效果的预设（保险墙、录音轻脉动、18 个试听）属于扳机，放在扳机页（R6）。
//
// 换算方法：旧兼容震动是两个马达值 0–255。左边是大马达（strong，偏低频、厚重），
// 右边是小马达（weak，偏高频、清脆）。音圈版本把每段脉冲换成两种载波叠加：
//   strong / 255 → 低频载波振幅，weak / 255 → 高频载波振幅。
// 两个音圈送同一信号（旧马达的震感也是整只手柄一起震）。载波频率、起落时间可调，默认值按手感定，见 `Voicing`。

import Foundation

public struct MotorPulse: Equatable, Sendable, Codable {
    public let atMS: Double, durationMS: Double
    public let strong: UInt8, weak: UInt8
    public init(atMS: Double, durationMS: Double, strong: UInt8, weak: UInt8) {
        self.atMS = atMS; self.durationMS = durationMS; self.strong = strong; self.weak = weak
    }
}

public struct Feedback: Equatable, Sendable {
    public let name: String
    public let feel: String       // DS Control 里的中文描述
    public let purpose: String
    public let pulses: [MotorPulse]

    public init(name: String, feel: String, purpose: String, pulses: [MotorPulse]) {
        self.name = name; self.feel = feel; self.purpose = purpose; self.pulses = pulses
    }

    /// 时间线结束（毫秒）。
    public var endMS: Double { pulses.map { $0.atMS + $0.durationMS }.max() ?? 0 }
}

public enum FeedbackCatalog {
    /// 声音化参数。
    public struct Voicing: Equatable, Sendable, Codable {
        public var lowHz: Double = 80        // strong（大马达）对应的载波
        public var highHz: Double = 220      // weak（小马达）对应的载波
        public var attackMS: Double = 3      // 每段脉冲的起音
        public var releaseMS: Double = 8     // 每段脉冲的释放（落在脉冲结束之后）
        public var gain: Double = 1
        public init() {}
    }

    /// 渲染成立体声缓冲（两路相同）。长度 = 时间线结束 + releaseMS。软限幅，峰值 ≤ 1。
    public static func render(_ f: Feedback, voicing v: Voicing = .init(), sampleRate sr: Double = defaultSampleRate) -> (L: [Float], R: [Float]) {
        let n = max(1, Int(((f.endMS + v.releaseMS) / 1000 * sr).rounded(.up)))
        var out = [Float](repeating: 0, count: n)
        // 载波相位贯穿整段，相邻脉冲之间不跳相位
        let wLow = 2 * Double.pi * v.lowHz / sr, wHigh = 2 * Double.pi * v.highHz / sr
        let attack = max(1, v.attackMS / 1000 * sr), release = max(1, v.releaseMS / 1000 * sr)
        for p in f.pulses {
            let start = Int((p.atMS / 1000 * sr).rounded())
            let len = Int((p.durationMS / 1000 * sr).rounded())
            let aLow = Double(p.strong) / 255 * v.gain, aHigh = Double(p.weak) / 255 * v.gain
            for i in 0..<min(len + Int(release), n - start) {
                let x = Double(i)
                let env = i < len ? min(1, x / attack) : max(0, 1 - (x - Double(len)) / release)
                let t = Double(start + i)
                out[start + i] += Float(env * (aLow * sin(wLow * t) + aHigh * sin(wHigh * t)))
            }
        }
        for i in 0..<n { out[i] = softClip(out[i]) }
        return (out, out)
    }

    public static let all: [Feedback] = [
        Feedback(name: "click", feel: "咔哒", purpose: "后续边界提示预留", pulses: [
            MotorPulse(atMS: 0, durationMS: 35, strong: 80, weak: 130)]),
        Feedback(name: "speech-enter", feel: "语音开始", purpose: "独立语音流程开始", pulses: [
            MotorPulse(atMS: 0, durationMS: 150, strong: 255, weak: 180)]),
        Feedback(name: "speech-release", feel: "松开双短", purpose: "正常停止听写", pulses: [
            MotorPulse(atMS: 0, durationMS: 40, strong: 210, weak: 140), MotorPulse(atMS: 100, durationMS: 40, strong: 210, weak: 140)]),
        Feedback(name: "speech-estimated", feel: "预计完成", purpose: "输入预算后提示，不判断识别结果", pulses: [
            MotorPulse(atMS: 0, durationMS: 20, strong: 70, weak: 90), MotorPulse(atMS: 90, durationMS: 35, strong: 110, weak: 130),
            MotorPulse(atMS: 180, durationMS: 60, strong: 150, weak: 160)]),
        Feedback(name: "macro-texture", feel: "宏层纹理", purpose: "现有宏层进入", pulses: [
            MotorPulse(atMS: 0, durationMS: 45, strong: 130, weak: 35), MotorPulse(atMS: 110, durationMS: 45, strong: 35, weak: 110)]),
        Feedback(name: "toggle-on", feel: "开启确认", purpose: "总开/摇杆保险开启", pulses: [
            MotorPulse(atMS: 0, durationMS: 260, strong: 255, weak: 200)]),
        Feedback(name: "toggle-off", feel: "关闭确认", purpose: "总关/摇杆保险关闭", pulses: [
            MotorPulse(atMS: 0, durationMS: 120, strong: 230, weak: 150), MotorPulse(atMS: 210, durationMS: 120, strong: 230, weak: 150),
            MotorPulse(atMS: 420, durationMS: 120, strong: 230, weak: 150)]),
        Feedback(name: "agent-done", feel: "完成双轻震", purpose: "外部脚本完成通知", pulses: (0..<3).flatMap { k -> [MotorPulse] in
            let o = Double(k) * 1000
            return [MotorPulse(atMS: o, durationMS: 13, strong: 204, weak: 51), MotorPulse(atMS: o + 13, durationMS: 17, strong: 204, weak: 77),
                    MotorPulse(atMS: o + 30, durationMS: 13, strong: 179, weak: 77), MotorPulse(atMS: o + 220, durationMS: 30, strong: 230, weak: 26),
                    MotorPulse(atMS: o + 255, durationMS: 30, strong: 255, weak: 0)]
        }),
        Feedback(name: "agent-approval", feel: "等待渐强", purpose: "外部脚本等待批准通知，最多三秒", pulses: [
            (35, 82, 173), (430, 128, 128), (720, 145, 110), (930, 176, 79), (1085, 204, 51),
            (1242, 211, 34), (1385, 210, 31), (1544, 210, 31), (1670, 255, 0),
        ].map { MotorPulse(atMS: $0.0, durationMS: 30, strong: $0.1, weak: $0.2) }),
        Feedback(name: "agent-error", feel: "错误急促锯齿", purpose: "外部脚本错误通知", pulses: [
            (20, 75, 2), (40, 147, 6), (60, 216, 14), (80, 235, 20), (200, 204, 51), (220, 199, 56), (240, 194, 61),
            (260, 189, 66), (280, 165, 64), (300, 134, 57), (320, 104, 49), (340, 76, 39), (360, 49, 28), (380, 24, 15),
        ].map { MotorPulse(atMS: $0.0, durationMS: 20, strong: $0.1, weak: $0.2) }),
    ]

    public static func named(_ name: String) -> Feedback? { all.first { $0.name == name } }
}
