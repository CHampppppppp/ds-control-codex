// AHAP → 音圈波形（TSK-PROTO，R3）。
//
// 复用本库已有的解析器（AHAPParser）与时间线类型（HapticPattern / DynamicControl），只新增这个文件；
// 既有的 AHAP → 马达脉冲转换（AHAPConverter）行为不变。
//
// 映射（Core Haptics 语义 → 音圈）：
//   - 锐度 s ∈ [0,1] → 载波频率，指数映射 60 Hz（s=0，钝、厚）… 400 Hz（s=1，尖、脆），落在音圈最灵敏的频段。
//   - HapticTransient：一个颗粒。1 ms 起音，指数衰减；衰减时间常数随锐度从 30 ms（钝）缩到 8 ms（尖），
//     总长 6 个时间常数。transientMS 选项只影响马达转换，这里不用。
//   - HapticContinuous：正弦，振幅 = 强度 × 强度控制，频率 = 锐度 + 锐度控制（相位连续，不跳变），首尾 2 ms 淡入淡出。
//   - HapticIntensityControl 乘到所有事件上（瞬态取其开始时刻的值）；HapticSharpnessControl 只加到连续事件上，
//     与 AHAPConverter 的处理一致。同类控制后开始的覆盖先开始的。
//   - AHAP 没有左右信息，两路输出相同。最后整体乘 gain 并软限幅（tanh），峰值 ≤ 1。

import Foundation

public struct WaveformOptions: Sendable {
    public var sampleRate: Double
    public var gain: Double
    public var minHz: Double
    public var maxHz: Double
    public init(sampleRate: Double = 48_000, gain: Double = 1, minHz: Double = 60, maxHz: Double = 400) {
        self.sampleRate = sampleRate; self.gain = gain; self.minHz = minHz; self.maxHz = maxHz
    }
}

public enum AHAPWaveform {
    /// 锐度 → 载波频率。
    public static func frequency(sharpness: Double, options: WaveformOptions = .init()) -> Double {
        let s = min(1, max(0, sharpness))
        return options.minHz * pow(options.maxHz / options.minHz, s)
    }

    /// 瞬态的衰减时间常数（秒）。
    public static func transientDecay(sharpness: Double) -> Double {
        0.030 - 0.022 * min(1, max(0, sharpness))
    }

    /// 解析 AHAP 并渲染。解析错误按 AHAPConverter 的规则抛出 ConversionError。
    public static func render(_ data: Data, options: WaveformOptions = .init()) throws -> (L: [Float], R: [Float]) {
        var syntax = JSONSyntax(data)
        let node = try syntax.parse()
        var parser = AHAPParser(options: ConversionOptions())
        let pattern = try parser.parse(node)
        let mono = render(pattern, options: options)
        return (mono, mono)
    }

    static func render(_ pattern: HapticPattern, options o: WaveformOptions) -> [Float] {
        let sr = o.sampleRate
        let controls = pattern.controls.sorted { $0.start == $1.start ? $0.order < $1.order : $0.start < $1.start }
        func control(_ id: String, at ms: Int) -> DynamicControl? {
            controls.last { $0.id == id && $0.start <= ms }
        }
        func intensityControl(_ ms: Int) -> Double { control("HapticIntensityControl", at: ms)?.value(at: ms) ?? 1 }
        func sharpnessControl(_ ms: Int) -> Double { control("HapticSharpnessControl", at: ms)?.value(at: ms) ?? 0 }

        var endSeconds = 0.0
        for e in pattern.events {
            let tail = e.continuous ? 0 : 6 * transientDecay(sharpness: e.sharpness)
            endSeconds = max(endSeconds, e.continuous ? Double(e.end) / 1000 : Double(e.start) / 1000 + tail)
        }
        let n = Int((endSeconds * sr).rounded(.up))
        guard n > 0 else { return [] }
        var out = [Double](repeating: 0, count: n)

        for e in pattern.events {
            let start = Int((Double(e.start) / 1000 * sr).rounded())
            guard start < n else { continue }
            if e.continuous {
                let len = min(n - start, Int((Double(e.end - e.start) / 1000 * sr).rounded()))
                let fade = 0.002 * sr
                var phase = 0.0
                for i in 0..<len {
                    let ms = e.start + Int(Double(i) / sr * 1000)
                    let amp = min(1, max(0, e.intensity * intensityControl(ms)))
                    let f = frequency(sharpness: e.sharpness + sharpnessControl(ms), options: o)
                    phase += 2 * .pi * f / sr
                    let edge = min(1, Double(i) / fade, Double(len - i) / fade)
                    out[start + i] += amp * edge * sin(phase)
                }
            } else {
                let amp = min(1, max(0, e.intensity * intensityControl(e.start)))
                let f = frequency(sharpness: e.sharpness, options: o)
                let tau = transientDecay(sharpness: e.sharpness) * sr
                let len = min(n - start, Int(6 * tau))
                let attack = 0.001 * sr
                for i in 0..<len {
                    let x = Double(i)
                    out[start + i] += amp * min(1, x / attack) * exp(-x / tau) * sin(2 * .pi * f * x / sr)
                }
            }
        }
        return out.map { Float(tanh($0 * o.gain)) }
    }
}
