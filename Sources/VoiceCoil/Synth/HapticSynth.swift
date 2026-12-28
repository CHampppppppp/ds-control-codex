// HapticSynth：音频线程上的混音器，实现 VoiceCoilSource。
//
// 移植自 Jellybit/DualSense-Haptic-Designer `src/renderer/src/haptics/mixer.ts`
// （提交 e4653e82cd7320263b88eaaaf3a9a8036524c6a1，MIT），在此基础上：
//   - 分两条总线：`.haptic` → 声道 3/4（音圈），`.audio` → 声道 1/2（耳机口或手柄扬声器）。
//     小游戏把同一批事件用「可听版」参数再发到 `.audio`，手柄扬声器就会出声。
//   - 指令从任意线程 `send`，放进加锁的小队列；音频线程每个回调块开头一次取完。
//
// 实时安全说明（原型阶段的取舍，记入 Backlog）：
//   - 队列用 DSBase 的 Lock（macOS 上就是原来 OSAllocatedUnfairLock 包着的不公平锁，XP-103），持锁只做一次数组交换，时间极短；接回 DS Control 前宜改成无锁环形队列。
//   - 新建颗粒 / 连续音色会在音频线程分配对象。颗粒数组预留 256 容量；上限 256，超出丢最旧的。

import DSBase
import Foundation

public enum Bus: Sendable { case haptic, audio }

public enum SynthCommand: Sendable {
    case grain(Grain, Bus)
    case voice(id: String, ContinuousParams?, Bus)        // nil = 释放（淡出）
    case voicesOff                                         // 释放全部连续音色
    case play(id: String, L: [Float], R: [Float], loop: Bool, Bus)
    case stop(id: String?)                                 // nil = 全停（颗粒、音色、播放）
    case gain(Float, Bus)                                  // 总强度
    case mute(Bool, Bus)                                   // 静音：该总线输出置零（仍在渲染，解除后无缝继续）
}

public final class HapticSynth: VoiceCoilSource {
    public static let maxGrains = 256

    private let pending = Lock<[SynthCommand]>(initialState: [])
    private var inbox: [SynthCommand] = []
    private let haptic: Mixer
    private let audio: Mixer

    /// 采样率在构造时确定；设备采样率变了就新建一个。
    public init(sampleRate: Double = defaultSampleRate) {
        haptic = Mixer(sampleRate: sampleRate, seed: 1234)
        audio = Mixer(sampleRate: sampleRate, seed: 5678)
        inbox.reserveCapacity(64)
    }

    /// 任意线程调用。下一个回调块开头生效。
    public func send(_ command: SynthCommand) {
        pending.withLock { $0.append(command) }
    }

    public func send(_ commands: [SynthCommand]) {
        pending.withLock { $0.append(contentsOf: commands) }
    }

    public func render(frames: Int, coilLeft: UnsafeMutablePointer<Float>, coilRight: UnsafeMutablePointer<Float>,
                       audioLeft: UnsafeMutablePointer<Float>, audioRight: UnsafeMutablePointer<Float>) {
        pending.withLock { swap(&$0, &inbox) }
        for c in inbox { apply(c) }
        inbox.removeAll(keepingCapacity: true)
        haptic.process(coilLeft, coilRight, count: frames)
        audio.process(audioLeft, audioRight, count: frames)
    }

    private func mixer(_ bus: Bus) -> Mixer { bus == .haptic ? haptic : audio }

    private func apply(_ c: SynthCommand) {
        switch c {
        case let .grain(g, bus): mixer(bus).addGrain(g)
        case let .voice(id, p, bus): mixer(bus).voice(id, p)
        case .voicesOff: haptic.voicesOff(); audio.voicesOff()
        case let .play(id, L, R, loop, bus): mixer(bus).play(id, L, R, loop)
        case let .stop(id): haptic.stop(id); audio.stop(id)
        case let .gain(v, bus): mixer(bus).gain = max(0, v)
        case let .mute(on, bus): mixer(bus).muted = on
        }
    }
}

/// 单条总线的混音器。只在音频线程使用。
final class Mixer {
    var gain: Float = 1
    var muted = false
    var peakL: Float = 0, peakR: Float = 0
    private let sr: Double
    private var rng: Rng
    private var grains: [GrainVoice] = []
    private var voices: [String: ContinuousVoice] = [:]
    private var playbacks: [String: (L: [Float], R: [Float], pos: Int, loop: Bool)] = [:]

    init(sampleRate: Double, seed: UInt32) {
        sr = sampleRate
        rng = Rng(seed: seed)
        grains.reserveCapacity(HapticSynth.maxGrains + 1)
    }

    func addGrain(_ g: Grain) {
        if grains.count >= HapticSynth.maxGrains { grains.removeFirst() }   // 复音上限
        grains.append(GrainVoice(g, sampleRate: sr))
    }

    func voice(_ id: String, _ p: ContinuousParams?) {
        let v = voices[id]
        if let p {
            if let v, !v.released { v.set(p) } else { voices[id] = ContinuousVoice(p, sampleRate: sr) }
        } else {
            v?.release()
        }
    }

    func voicesOff() { voices.values.forEach { $0.release() } }

    func play(_ id: String, _ L: [Float], _ R: [Float], _ loop: Bool) {
        playbacks[id] = (L, R, 0, loop)
    }

    func stop(_ id: String?) {
        if let id { playbacks[id] = nil; return }
        playbacks.removeAll()
        grains.removeAll(keepingCapacity: true)
        voices.removeAll()
    }

    func process(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, count n: Int) {
        L.update(repeating: 0, count: n)
        R.update(repeating: 0, count: n)
        for g in grains { g.render(L, R, offset: 0, count: n, rng: &rng) }
        grains.removeAll { $0.done }
        for (id, v) in voices {
            v.render(L, R, offset: 0, count: n, rng: &rng)
            if v.done { voices[id] = nil }
        }
        for (id, var p) in playbacks {
            let len = min(p.L.count, p.R.count)
            for i in 0..<n {
                if p.pos >= len {
                    if p.loop && len > 0 { p.pos = 0 } else { break }
                }
                L[i] += p.L[p.pos]
                R[i] += p.R[p.pos]
                p.pos += 1
            }
            playbacks[id] = (!p.loop && p.pos >= len) ? nil : p
        }
        var pl = peakL * 0.97, pr = peakR * 0.97
        let g = muted ? 0 : gain
        for i in 0..<n {
            L[i] = softClip(L[i] * g)
            R[i] = softClip(R[i] * g)
            pl = max(pl, abs(L[i])); pr = max(pr, abs(R[i]))
        }
        peakL = pl; peakR = pr
    }
}
