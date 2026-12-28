// 片段（Clip）：一段可离线渲染的触感，例如心跳、雨点、引擎隆隆、爆炸。
//
// 移植自 Jellybit/DualSense-Haptic-Designer `src/renderer/src/designer/clips/model.ts` 的音源种类与渲染
// （提交 e4653e82cd7320263b88eaaaf3a9a8036524c6a1，MIT）。上游的多轨时间线编辑器不移植，
// 这里只保留「单个片段 → 立体声缓冲」，由 HapticSynth 播放。导入音频文件（sample）不移植。

import Foundation

public enum Waveform: String, CaseIterable, Sendable, Codable { case sine, square, triangle, saw }
public enum PulseGrain: String, CaseIterable, Sendable, Codable { case tap, thump, impact }

public enum ClipSource: Equatable, Sendable, Codable {
    /// 连续振荡器，可滑音、可幅度调制
    case tone(wave: Waveform, freqStart: Double, freqEnd: Double, amRate: Double, amDepth: Double)
    /// 带通噪声质感（隆隆、碎石、雨声底）
    case noise(freqStart: Double, freqEnd: Double, q: Double, amRate: Double, amDepth: Double)
    /// 颗粒串：脚步、心跳、雨点、咔哒。rate 为每秒个数；jitter 0...1 时间抖动；spread 0...1 声像散布；
    /// doublet 成对（「扑通-扑通」）；pitch 移调。
    case pulses(grain: PulseGrain, material: Material, rateStart: Double, rateEnd: Double,
                jitter: Double, spread: Double, doublet: Bool, pitch: Double)
}

public struct Clip: Equatable, Sendable, Codable {
    public var name: String
    public var duration: Double
    public var gain: Double             // 0...3，大于 1 会被软限幅「推饱和」
    public var attack: Double
    public var release: Double
    public var releaseCurve: Double     // 1 = 直线；越大越「先快后拖尾」
    public var panStart: Double
    public var panEnd: Double
    public var source: ClipSource

    public init(name: String, duration: Double, gain: Double, attack: Double = 0, release: Double = 0, releaseCurve: Double = 1,
                panStart: Double = 0, panEnd: Double = 0, source: ClipSource) {
        self.name = name; self.duration = duration; self.gain = gain; self.attack = attack; self.release = release
        self.releaseCurve = releaseCurve; self.panStart = panStart; self.panEnd = panEnd; self.source = source
    }

    /// 上游的 9 个预设。
    public static let presets: [Clip] = [
        Clip(name: "Heartbeat", duration: 2, gain: 0.9,
             source: .pulses(grain: .thump, material: .soft, rateStart: 1.2, rateEnd: 1.2, jitter: 0, spread: 0, doublet: true, pitch: 1)),
        Clip(name: "Footsteps L→R", duration: 1.5, gain: 0.7, panStart: -1, panEnd: 1,
             source: .pulses(grain: .tap, material: .wood, rateStart: 7, rateEnd: 7, jitter: 0.1, spread: 0.1, doublet: false, pitch: 1)),
        Clip(name: "Rain", duration: 3, gain: 0.5, attack: 0.3, release: 0.5,
             source: .pulses(grain: .tap, material: .glass, rateStart: 40, rateEnd: 40, jitter: 1, spread: 1, doublet: false, pitch: 1.3)),
        Clip(name: "Engine rumble", duration: 2, gain: 0.6, attack: 0.2, release: 0.3,
             source: .tone(wave: .saw, freqStart: 40, freqEnd: 90, amRate: 12, amDepth: 0.5)),
        Clip(name: "Gravel roll", duration: 1.5, gain: 0.7, attack: 0.1, release: 0.2, panStart: -0.8, panEnd: 0.8,
             source: .noise(freqStart: 120, freqEnd: 220, q: 1.5, amRate: 25, amDepth: 0.6)),
        Clip(name: "Laser charge", duration: 1, gain: 0.6, attack: 0.05, release: 0.05,
             source: .tone(wave: .sine, freqStart: 60, freqEnd: 400, amRate: 30, amDepth: 0.3)),
        Clip(name: "Metal clang", duration: 0.4, gain: 1, panStart: 0.6, panEnd: 0.6,
             source: .pulses(grain: .impact, material: .metal, rateStart: 0.5, rateEnd: 0.5, jitter: 0, spread: 0, doublet: false, pitch: 1)),
        // 一声低沉的爆响，落入长长的粗糙隆隆
        Clip(name: "Explosion", duration: 1.8, gain: 3, release: 1.75, releaseCurve: 3,
             source: .noise(freqStart: 110, freqEnd: 28, q: 0.7, amRate: 7, amDepth: 0.45)),
        Clip(name: "Buzz", duration: 0.5, gain: 0.5, attack: 0.01, release: 0.05,
             source: .tone(wave: .square, freqStart: 150, freqEnd: 150, amRate: 0, amDepth: 0)),
    ]

    /// 渲染成立体声缓冲。软限幅、末尾 5 ms 淡出；normalize 时把峰值拉到 0.99。
    public func render(sampleRate sr: Double = defaultSampleRate, seed: UInt32 = 1, normalize: Bool = true) -> (L: [Float], R: [Float]) {
        let n = max(1, Int((duration * sr).rounded()))
        var L = [Float](repeating: 0, count: n), R = [Float](repeating: 0, count: n)
        L.withUnsafeMutableBufferPointer { l in
            R.withUnsafeMutableBufferPointer { r in mix(into: l.baseAddress!, r.baseAddress!, count: n, sampleRate: sr, seed: seed) }
        }
        var peak: Float = 0
        for i in 0..<n {
            L[i] = softClip(L[i]); R[i] = softClip(R[i])
            peak = max(peak, abs(L[i]), abs(R[i]))
        }
        let fade = min(n, Int((0.005 * sr).rounded()))
        for i in 0..<fade {
            let k = n - 1 - i
            L[k] *= Float(i) / Float(fade); R[k] *= Float(i) / Float(fade)
        }
        if normalize && peak > 1e-4 {
            let g = 0.99 / peak
            for i in 0..<n { L[i] *= g; R[i] *= g }
        }
        return (L, R)
    }

    private static func wave(_ kind: Waveform, _ ph: Double) -> Double {
        let x = ph / (2 * .pi), f = x - floor(x)
        switch kind {
        case .sine: return sin(ph)
        case .square: return f < 0.5 ? 0.7 : -0.7
        case .triangle: return 1 - 4 * abs(f - 0.5)
        case .saw: return (2 * f - 1) * 0.8
        }
    }

    /// 叠加到 L/R（长度 count），从 0 开始。
    func mix(into L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, count: Int, sampleRate sr: Double, seed: UInt32) {
        let n = Int((duration * sr).rounded())
        var rng = Rng(seed: seed)
        func env(_ i: Int) -> Double {
            let t = Double(i) / sr
            let a = attack > 0 ? min(1, t / attack) : 1
            let r = release > 0 ? pow(max(0, min(1, (duration - t) / release)), releaseCurve) : 1
            let edge = min(1, Double(i) / (0.0015 * sr), Double(n - i) / (0.0015 * sr))   // 1.5 ms 防咔哒
            return max(0, a * r * edge) * gain
        }
        func panAt(_ i: Int) -> Double { panStart + (panEnd - panStart) * Double(i) / Double(max(1, n)) }

        switch source {
        case let .tone(_, freqStart, freqEnd, amRate, amDepth), let .noise(freqStart, freqEnd, _, amRate, amDepth):
            var ph = 0.0, am = 0.0
            var bp1 = Biquad(), bp2 = Biquad()
            for i in 0..<min(n, count) {
                let t = Double(i) / Double(max(1, n))
                let f = freqStart * pow(freqEnd / max(1, freqStart), t)
                var v: Double
                switch source {
                case let .tone(w, _, _, _, _):
                    ph += 2 * .pi * f / sr
                    v = Self.wave(w, ph)
                case let .noise(_, _, q, _, _):
                    if i & 63 == 0 {
                        bp1.setBandpass(f, q: q, sampleRate: sr)
                        bp2.setBandpass(f, q: q, sampleRate: sr)
                    }
                    v = bp2.process(bp1.process(rng.next() * 2 - 1)) * 3.5
                case .pulses:
                    v = 0
                }
                if amRate > 0 && amDepth > 0 {
                    am += 2 * .pi * amRate / sr
                    v *= 1 - amDepth * (0.5 + 0.5 * sin(am))
                }
                let (gl, gr) = panGains(panAt(i))
                let e = env(i)
                L[i] += Float(v * e * gl)
                R[i] += Float(v * e * gr)
            }

        case let .pulses(grain, material, rateStart, rateEnd, jitter, spread, doublet, pitch):
            // 对（可能滑动的）速率积分来放置脉冲
            var placed: [(at: Int, g: Grain)] = []
            var t = 0.0, phase = 0.999   // 0.999：立刻触发第一个
            let dt = 1 / sr
            var i = 0
            while i < n {
                let rate = rateStart + (rateEnd - rateStart) * Double(i) / Double(max(1, n))
                phase += rate * dt * 32
                i += 32
                t += 32 * dt
                guard phase >= 1 else { continue }
                phase -= 1
                let jit = (rng.next() - 0.5) * jitter * (1 / max(0.1, rate))
                let at = max(0, Int(((t + jit) * sr).rounded()))
                if at >= n { continue }
                let pan = max(-1, min(1, panAt(at) + (rng.next() * 2 - 1) * spread))
                let amp = 0.85 + rng.next() * 0.15
                func make(_ a: Double) -> Grain {
                    switch grain {
                    case .tap: return .tap(amp: a, pan: pan, freq: 230 * pitch)
                    case .thump: return .thump(amp: a, pan: pan, freq: 110 * pitch)
                    case .impact: return .impact(material, amp: a, pan: pan, pitchScale: pitch)
                    }
                }
                placed.append((at, make(amp)))
                let second = at + Int((0.18 * sr).rounded())   // 第二拍只在仍落在片段内时才加
                if doublet && second < n { placed.append((second, make(amp * 0.7))) }
            }
            let tmpLen = n + Int(sr)   // 留出尾音
            var tl = [Float](repeating: 0, count: tmpLen), tr = [Float](repeating: 0, count: tmpLen)
            tl.withUnsafeMutableBufferPointer { lp in
                tr.withUnsafeMutableBufferPointer { rp in
                    for (at, g) in placed {
                        let v = GrainVoice(g, sampleRate: sr)
                        let len = Int((g.duration * sr).rounded()) + 1
                        v.render(lp.baseAddress!, rp.baseAddress!, offset: min(at, tmpLen - len),
                                 count: min(len, tmpLen - at), rng: &rng)
                    }
                }
            }
            for k in 0..<min(tmpLen, count) {
                let e = k < n ? env(k) : 0
                if e == 0 && k < n { continue }
                let g = k < n ? e : gain   // 超出片段的尾音自然消失
                L[k] += Float(Double(tl[k]) * g)
                R[k] += Float(Double(tr[k]) * g)
            }
        }
    }
}
