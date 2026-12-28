// 触感 DSP 积木：颗粒、连续音色、滤波器、声像、软限幅。
//
// 移植自 Jellybit/DualSense-Haptic-Designer `src/renderer/src/haptics/dsp.ts`
// （提交 e4653e82cd7320263b88eaaaf3a9a8036524c6a1，MIT，见 THIRD_PARTY_NOTICES.md）。
// 算法与参数保持一致，只改成 Swift 写法。
//
// 手感要点（上游注释 + 本任务实测）：
//   - DualSense 音圈大致响应 20 Hz – 1 kHz，80–300 Hz 最明显。
//   - 带包络的短正弦「颗粒」= 清脆的敲击、撞击；带通噪声 = 滚动、摩擦这类质感。
//   - 声像 pan：-1 = 左手柄（声道 3），+1 = 右手柄（声道 4）。

import Foundation

public let defaultSampleRate = 48_000.0

/// 撞击材质。参数见 `Material.params`。
public enum Material: String, CaseIterable, Sendable, Codable {
    case wood, glass, metal, rubber, stone, soft

    /// freq → freqEnd：起止频率（指数滑音）；decay：振幅降到 1/e 的时间；noise：噪声瞬态比例；
    /// partial：第二分音的频率倍数（金属、玻璃的「余音」）；duration：颗粒总长。
    public var params: (freq: Double, freqEnd: Double, decay: Double, noise: Double, partial: Double?, duration: Double) {
        switch self {
        case .wood: return (190, 150, 0.018, 0.35, nil, 0.07)
        case .glass: return (340, 330, 0.04, 0.15, 2.4, 0.14)
        case .metal: return (260, 255, 0.09, 0.1, 2.76, 0.3)
        case .rubber: return (85, 60, 0.03, 0.05, nil, 0.09)
        case .stone: return (150, 110, 0.012, 0.5, nil, 0.05)
        case .soft: return (60, 45, 0.05, 0, nil, 0.12)
        }
    }
}

/// 一个颗粒：带起音和指数衰减的短正弦，可滑音、可混噪声瞬态和第二分音。
public struct Grain: Equatable, Sendable, Codable {
    public var freq: Double          // 起始频率 Hz
    public var freqEnd: Double?      // 结束频率（在 duration 内指数滑音）
    public var duration: Double      // 秒
    public var attack: Double?       // 起音秒数，默认 2 ms
    public var decay: Double         // 振幅降到 1/e 的时间，秒
    public var amp: Double           // 0...1
    public var pan: Double           // -1 左 ... 1 右
    public var noise: Double?        // 0...1 噪声瞬态比例
    public var partial: Double?      // 第二分音倍数
    public var delay: Double?        // 开始前延迟，秒（用于块内精确定时）

    public init(freq: Double, freqEnd: Double? = nil, duration: Double, attack: Double? = nil, decay: Double,
                amp: Double, pan: Double, noise: Double? = nil, partial: Double? = nil, delay: Double? = nil) {
        self.freq = freq; self.freqEnd = freqEnd; self.duration = duration; self.attack = attack; self.decay = decay
        self.amp = amp; self.pan = pan; self.noise = noise; self.partial = partial; self.delay = delay
    }

    /// 材质撞击。pitchScale 整体移调。
    public static func impact(_ m: Material, amp: Double, pan: Double, pitchScale: Double = 1) -> Grain {
        let p = m.params
        return Grain(freq: p.freq * pitchScale, freqEnd: p.freqEnd * pitchScale, duration: p.duration, attack: 0.0015,
                     decay: p.decay, amp: amp, pan: pan, noise: p.noise, partial: p.partial)
    }

    /// 轻点：小动物的脚步。
    public static func tap(amp: Double, pan: Double, freq: Double = 230) -> Grain {
        Grain(freq: freq, freqEnd: freq * 0.8, duration: 0.03, attack: 0.001, decay: 0.007, amp: amp, pan: pan, noise: 0.15)
    }

    /// 闷响：落地、心跳，音高下坠。
    public static func thump(amp: Double, pan: Double, freq: Double = 110) -> Grain {
        Grain(freq: freq, freqEnd: freq * 0.45, duration: 0.12, attack: 0.003, decay: 0.035, amp: amp, pan: pan)
    }
}

/// 等功率声像：返回 (左增益, 右增益)，平方和为 1。
public func panGains(_ pan: Double) -> (Double, Double) {
    let p = max(-1, min(1, pan))
    let a = (p + 1) * .pi / 4
    return (cos(a), sin(a))
}

/// 软限幅：叠加再多颗粒也不硬削波。
@inline(__always) public func softClip(_ x: Float) -> Float { tanhf(x) }

/// 小型确定性随机数（mulberry32，与上游相同），离线渲染可复现。
public struct Rng: Sendable {
    private var a: UInt32
    public init(seed: UInt32) { a = seed }
    /// [0, 1)
    public mutating func next() -> Double {
        a = a &+ 0x6D2B_79F5
        var t = a
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }
}

/// RBJ 双二阶滤波器。
public struct Biquad {
    private var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    public init() {}

    private static func omega(_ freq: Double, _ sr: Double) -> Double { 2 * .pi * max(10, min(freq, sr * 0.45)) / sr }

    /// 带通（峰值增益 0 dB）。
    public mutating func setBandpass(_ freq: Double, q: Double, sampleRate sr: Double) {
        let w = Self.omega(freq, sr), alpha = sin(w) / (2 * max(0.1, q)), a0 = 1 + alpha
        b0 = alpha / a0; b1 = 0; b2 = -alpha / a0; a1 = -2 * cos(w) / a0; a2 = (1 - alpha) / a0
    }

    public mutating func setLowpass(_ freq: Double, q: Double = 0.707, sampleRate sr: Double) {
        let w = Self.omega(freq, sr), alpha = sin(w) / (2 * q), cw = cos(w), a0 = 1 + alpha
        b0 = (1 - cw) / 2 / a0; b1 = (1 - cw) / a0; b2 = b0; a1 = -2 * cw / a0; a2 = (1 - alpha) / a0
    }

    public mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

/// 正在渲染的颗粒。
public final class GrainVoice {
    public private(set) var done = false
    private let g: Grain
    private let sr: Double
    private var t = 0
    private var phase = 0.0, phase2 = 0.0
    private var delaySamples: Int
    private let total: Int
    private let gl: Double, gr: Double
    private let k: Double
    private var noiseLp = Biquad()

    public init(_ g: Grain, sampleRate: Double = defaultSampleRate) {
        self.g = g
        sr = sampleRate
        delaySamples = Int(((g.delay ?? 0) * sampleRate).rounded())
        total = max(1, Int((g.duration * sampleRate).rounded()))
        (gl, gr) = panGains(g.pan)
        k = log(max(1, g.freqEnd ?? g.freq) / max(1, g.freq)) / Double(total)
        noiseLp.setLowpass(max(200, g.freq * 3), q: 0.7, sampleRate: sampleRate)
    }

    /// 从 offset 起叠加 n 个样本到 L/R。
    public func render(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, offset: Int, count n: Int,
                       rng: inout Rng) {
        let attack = max(1, (g.attack ?? 0.002) * sr)
        let decayK = 1 / max(1e-4, g.decay * sr)
        let noise = g.noise ?? 0
        for i in 0..<n {
            if delaySamples > 0 { delaySamples -= 1; continue }
            if t >= total { done = true; return }
            let tt = Double(t)
            let f = g.freq * exp(k * tt)
            phase += 2 * .pi * f / sr
            var s = sin(phase)
            if let partial = g.partial {
                phase2 += 2 * .pi * f * partial / sr
                s = s * 0.75 + sin(phase2) * 0.25 * exp(-tt * decayK * 1.6)
            }
            if noise > 0 {
                // 噪声瞬态衰减比主体快 3 倍
                let nz = noiseLp.process(rng.next() * 2 - 1) * exp(-tt * decayK * 3)
                s = s * (1 - noise) + nz * noise * 2
            }
            let env = min(1, tt / attack) * exp(-tt * decayK)
            let tail = min(1, Double(total - t) / (0.002 * sr))   // 末尾 2 ms 淡出，防咔哒
            let v = s * env * tail * g.amp
            L[offset + i] += Float(v * gl)
            R[offset + i] += Float(v * gr)
            t += 1
        }
    }
}

/// 连续音色参数。改参数时约 10 ms 平滑过渡。
public struct ContinuousParams: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable { case noise, tone }
    public var kind: Kind
    public var freq: Double          // 噪声带中心 / 音调频率
    public var amp: Double           // 0...1
    public var pan: Double
    public var q: Double?            // 噪声带通 Q，默认 2
    public var amRate: Double?       // 幅度调制频率 Hz（「颗粒感」滚动）
    public var amDepth: Double?      // 0...1

    public init(kind: Kind, freq: Double, amp: Double, pan: Double, q: Double? = nil, amRate: Double? = nil, amDepth: Double? = nil) {
        self.kind = kind; self.freq = freq; self.amp = amp; self.pan = pan; self.q = q; self.amRate = amRate; self.amDepth = amDepth
    }
}

/// 连续音色：滚动、滑动、嗡鸣、晃荡。
public final class ContinuousVoice {
    public private(set) var released = false
    public private(set) var done = false
    private var cur: ContinuousParams
    private var target: ContinuousParams
    private var bp = Biquad(), bp2 = Biquad()
    private var phase = 0.0, amPhase = 0.0
    private var sinceFilter = 0
    private let sr: Double

    public init(_ p: ContinuousParams, sampleRate: Double = defaultSampleRate) {
        sr = sampleRate
        cur = p
        cur.amp = 0
        target = p
        updateFilter()
    }

    public func set(_ p: ContinuousParams) {
        target = p
        cur.kind = p.kind
    }

    public func release() {
        released = true
        target.amp = 0
    }

    private func updateFilter() {
        bp.setBandpass(cur.freq, q: cur.q ?? 2, sampleRate: sr)
        bp2.setBandpass(cur.freq, q: cur.q ?? 2, sampleRate: sr)
    }

    public func render(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, offset: Int, count n: Int,
                       rng: inout Rng) {
        let a = 1 - exp(-1 / (0.01 * sr))   // 单极点平滑，约 10 ms
        for i in 0..<n {
            cur.amp += (target.amp - cur.amp) * a
            cur.freq += (target.freq - cur.freq) * a
            cur.pan += (target.pan - cur.pan) * a
            cur.amRate = (cur.amRate ?? 0) + ((target.amRate ?? 0) - (cur.amRate ?? 0)) * a
            cur.amDepth = target.amDepth ?? 0
            cur.q = target.q
            sinceFilter += 1
            if sinceFilter >= 64 {
                sinceFilter = 0
                if cur.kind == .noise { updateFilter() }
            }
            var s: Double
            if cur.kind == .noise {
                // 两级带通串联：频带更窄、更「隆隆」；乘 3.5 补偿增益
                s = bp2.process(bp.process(rng.next() * 2 - 1)) * 3.5
            } else {
                phase += 2 * .pi * cur.freq / sr
                if phase > 1e6 { phase -= 2 * .pi * floor(phase / (2 * .pi)) }
                s = sin(phase)
            }
            if let rate = cur.amRate, let depth = cur.amDepth, rate != 0, depth != 0 {
                amPhase += 2 * .pi * rate / sr
                s *= 1 - depth * (0.5 + 0.5 * sin(amPhase))
            }
            let (gl, gr) = panGains(cur.pan)
            let v = s * cur.amp
            L[offset + i] += Float(v * gl)
            R[offset + i] += Float(v * gr)
        }
        if released && cur.amp < 1e-4 { done = true }
    }
}
