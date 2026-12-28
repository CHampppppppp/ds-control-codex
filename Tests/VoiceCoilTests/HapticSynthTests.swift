import XCTest
import VoiceCoil

/// 经 HapticSynth.render（VoiceCoilSource 公开入口）离线取样本。
struct Rendered {
    var coilL: [Float] = [], coilR: [Float] = [], audioL: [Float] = [], audioR: [Float] = []

    static func run(_ synth: HapticSynth, seconds: Double, block: Int = 512, sr: Double = 48_000) -> Rendered {
        var out = Rendered()
        let blocks = Int((seconds * sr / Double(block)).rounded(.up))
        // 一块连续内存切成 4 段：声道 1、2、3、4
        var buf = [Float](repeating: 0, count: block * 4)
        for _ in 0..<blocks {
            buf.withUnsafeMutableBufferPointer { p in
                let base = p.baseAddress!
                base.update(repeating: 0, count: block * 4)
                synth.render(frames: block, coilLeft: base + 2 * block, coilRight: base + 3 * block,
                             audioLeft: base, audioRight: base + block)
            }
            out.audioL += buf[0..<block]; out.audioR += buf[block..<(2 * block)]
            out.coilL += buf[(2 * block)..<(3 * block)]; out.coilR += buf[(3 * block)...]
        }
        return out
    }
}

func peak(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { max($0, abs($1)) } }
func peak(_ x: [Float]) -> Float { peak(x[...]) }
func rms(_ x: ArraySlice<Float>) -> Double {
    x.isEmpty ? 0 : sqrt(x.reduce(0) { $0 + Double($1) * Double($1) } / Double(x.count))
}
/// 正向过零次数 / 时长 ≈ 频率。
func zeroCrossingFrequency(_ x: ArraySlice<Float>, sr: Double = 48_000) -> Double {
    var n = 0
    var prev = x.first ?? 0
    for v in x.dropFirst() { if prev <= 0 && v > 0 { n += 1 }; prev = v }
    return Double(n) / (Double(x.count) / sr)
}

/// A3 / A4：合成器。
final class HapticSynthTests: XCTestCase {
    // MARK: 声像（上游 equal-power pan）

    func testPanIsEqualPower() {
        for p in stride(from: -1.0, through: 1.0, by: 0.25) {
            let (l, r) = panGains(p)
            XCTAssertEqual(l * l + r * r, 1, accuracy: 1e-9)
        }
        XCTAssertEqual(panGains(-1).1, 0, accuracy: 1e-9)
        XCTAssertEqual(panGains(1).0, 0, accuracy: 1e-9)
        XCTAssertEqual(panGains(-5).1, 0, accuracy: 1e-9, "超出范围按 -1 处理")
    }

    // MARK: 颗粒

    func testGrainRendersPansAndFinishes() {
        let synth = HapticSynth()
        synth.send(.grain(Grain(freq: 200, duration: 0.05, decay: 0.02, amp: 1, pan: -1), .haptic))
        let r = Rendered.run(synth, seconds: 0.2)
        XCTAssertGreaterThan(peak(r.coilL), 0.3)
        XCTAssertLessThan(peak(r.coilR), 1e-6, "全左声像时右音圈为 0")
        XCTAssertEqual(peak(r.coilL[Int(0.06 * 48_000)...]), 0, "颗粒结束后无输出")
        XCTAssertEqual(peak(r.audioL), 0, "触感总线不漏到声道 1/2")
    }

    func testGrainOnsetFollowsDelayAndDecays() {
        let cases: [(delay: Double, decay: Double)] = [(0, 0.01), (0.02, 0.01), (0.05, 0.03)]
        for c in cases {
            let synth = HapticSynth()
            synth.send(.grain(Grain(freq: 200, duration: 0.3, attack: 0.001, decay: c.decay, amp: 0.5, pan: 0, delay: c.delay), .haptic))
            let r = Rendered.run(synth, seconds: 0.4).coilL
            let onset = r.firstIndex { abs($0) > 1e-6 } ?? -1
            XCTAssertEqual(Double(onset) / 48_000, c.delay, accuracy: 0.0005, "起音时刻 \(c)")
            // 起音后 1 个 decay 内的峰值 vs 4 个 decay 之后的峰值：至少相差 e^3
            let start = Int(c.delay * 48_000)
            let early = peak(r[start..<(start + Int(c.decay * 48_000))])
            let late = peak(r[(start + Int(4 * c.decay * 48_000))..<(start + Int(5 * c.decay * 48_000))])
            XCTAssertLessThan(Double(late), Double(early) * exp(-3), "衰减 \(c)")
        }
    }

    func testMaterialsAndPresetsAreAudibleAndBounded() {
        var grains = Material.allCases.map { Grain.impact($0, amp: 1, pan: 0) }
        grains += [.tap(amp: 1, pan: 0), .thump(amp: 1, pan: 0)]
        for g in grains {
            let synth = HapticSynth()
            synth.send(.grain(g, .haptic))
            let r = Rendered.run(synth, seconds: 0.4)
            XCTAssertGreaterThan(peak(r.coilL), 0.05, "\(g)")
            XCTAssertLessThanOrEqual(peak(r.coilL), 1)
        }
    }

    // MARK: 混音器

    func testOutputIsSoftClipped() {
        let synth = HapticSynth()
        synth.send((0..<20).map { _ in .grain(Grain(freq: 100, duration: 0.05, decay: 1, amp: 1, pan: 0), .haptic) })
        let r = Rendered.run(synth, seconds: 0.05)
        XCTAssertLessThanOrEqual(peak(r.coilL), 1)
        XCTAssertGreaterThan(peak(r.coilL), 0.9)
    }

    func testMasterGainScalesAndMuteSilences() {
        func level(_ setup: [SynthCommand]) -> Float {
            let synth = HapticSynth()
            synth.send(setup + [.grain(Grain(freq: 150, duration: 0.1, decay: 1, amp: 0.05, pan: 0), .haptic)])
            return peak(Rendered.run(synth, seconds: 0.1).coilL)
        }
        let full = level([])
        XCTAssertEqual(level([.gain(0.5, .haptic)]) / full, 0.5, accuracy: 0.01)
        XCTAssertEqual(level([.gain(0.5, .audio)]) / full, 1, accuracy: 0.001, "只改另一条总线不影响")
        XCTAssertEqual(level([.mute(true, .haptic)]), 0)
    }

    func testCommandsTakeEffectAtTheNextBlock() {
        let synth = HapticSynth()
        let first = Rendered.run(synth, seconds: 0.01, block: 480)
        XCTAssertEqual(peak(first.coilL), 0)
        synth.send(.grain(Grain(freq: 200, duration: 0.05, attack: 0.0001, decay: 0.02, amp: 1, pan: 0), .haptic))
        let next = Rendered.run(synth, seconds: 0.01, block: 480)
        XCTAssertGreaterThan(peak(next.coilL[0..<48]), 0, "下一块的开头就生效")
    }

    func testAudioBusGoesToChannelsOneAndTwoOnly() {
        let synth = HapticSynth()
        synth.send(.grain(Grain(freq: 440, duration: 0.05, decay: 0.02, amp: 1, pan: 1), .audio))
        let r = Rendered.run(synth, seconds: 0.1)
        XCTAssertGreaterThan(peak(r.audioR), 0.3)
        XCTAssertEqual(peak(r.coilL), 0)
        XCTAssertEqual(peak(r.coilR), 0)
    }

    func testGrainPolyphonyIsCapped() {
        let synth = HapticSynth()
        synth.send((0..<(HapticSynth.maxGrains + 50)).map { _ in .grain(.tap(amp: 0.01, pan: 0), .haptic) })
        let r = Rendered.run(synth, seconds: 0.05)
        XCTAssertLessThanOrEqual(peak(r.coilL), 1)
    }

    // MARK: 连续音色

    func testToneGlidesToItsNewFrequencyAndReleases() {
        let synth = HapticSynth()
        synth.send(.voice(id: "a", ContinuousParams(kind: .tone, freq: 100, amp: 0.3, pan: 0), .haptic))
        let a = Rendered.run(synth, seconds: 0.3)
        XCTAssertEqual(zeroCrossingFrequency(a.coilL[Int(0.1 * 48_000)...]), 100, accuracy: 8)

        synth.send(.voice(id: "a", ContinuousParams(kind: .tone, freq: 250, amp: 0.3, pan: 0), .haptic))
        let b = Rendered.run(synth, seconds: 0.3)
        XCTAssertEqual(zeroCrossingFrequency(b.coilL[Int(0.1 * 48_000)...]), 250, accuracy: 8, "约 10 ms 平滑后到新频率")

        synth.send(.voice(id: "a", nil, .haptic))
        let c = Rendered.run(synth, seconds: 0.3)
        XCTAssertLessThan(peak(c.coilL[Int(0.2 * 48_000)...]), 1e-3, "释放后淡出")
    }

    func testNoiseVoiceAndAmplitudeModulation() {
        let synth = HapticSynth()
        synth.send(.voice(id: "n", ContinuousParams(kind: .noise, freq: 150, amp: 0.5, pan: 0, q: 2, amRate: 10, amDepth: 1), .haptic))
        let r = Rendered.run(synth, seconds: 0.5).coilL
        XCTAssertGreaterThan(rms(r[Int(0.1 * 48_000)...]), 0.01)
        // 10 Hz、深度 1 的调制：每 100 ms 有一段接近静音（sin 的谷底附近）
        let windows = stride(from: Int(0.1 * 48_000), to: r.count - 480, by: 480).map { rms(r[$0..<($0 + 480)]) }
        XCTAssertLessThan(windows.min()!, windows.max()! * 0.25)
    }

    func testVoicesOffAndStopAll() {
        let synth = HapticSynth()
        synth.send(.voice(id: "a", ContinuousParams(kind: .tone, freq: 100, amp: 0.3, pan: 0), .haptic))
        synth.send(.voice(id: "b", ContinuousParams(kind: .tone, freq: 100, amp: 0.3, pan: 0), .audio))
        _ = Rendered.run(synth, seconds: 0.1)
        synth.send(.voicesOff)
        let r = Rendered.run(synth, seconds: 0.3)
        XCTAssertLessThan(peak(r.coilL[Int(0.2 * 48_000)...]), 1e-3)
        XCTAssertLessThan(peak(r.audioL[Int(0.2 * 48_000)...]), 1e-3)

        synth.send(.voice(id: "a", ContinuousParams(kind: .tone, freq: 100, amp: 0.3, pan: 0), .haptic))
        synth.send(.play(id: "p", L: [Float](repeating: 0.2, count: 48_000), R: [], loop: false, .haptic))
        _ = Rendered.run(synth, seconds: 0.05)
        synth.send(.stop(id: nil))
        XCTAssertEqual(peak(Rendered.run(synth, seconds: 0.05).coilL), 0, "全停立即无声")
    }

    // MARK: 缓冲播放

    func testPlaybackPlaysOnceOrLoops() {
        let clip = [Float](repeating: 0.25, count: 1000)
        let once = HapticSynth()
        once.send(.play(id: "x", L: clip, R: clip, loop: false, .haptic))
        let a = Rendered.run(once, seconds: 0.1, block: 500).coilR
        XCTAssertGreaterThan(a[999], 0.2)
        XCTAssertEqual(peak(a[1000...]), 0)

        let looped = HapticSynth()
        looped.send(.play(id: "x", L: clip, R: clip, loop: true, .haptic))
        let b = Rendered.run(looped, seconds: 0.1, block: 500).coilR
        XCTAssertGreaterThan(b[4000], 0.2)
        looped.send(.stop(id: "x"))
        XCTAssertEqual(peak(Rendered.run(looped, seconds: 0.02).coilR), 0)
    }

    // MARK: 片段预设（上游 every clip preset renders audible, bounded output）

    func testEveryClipPresetRendersAudibleBoundedOutput() {
        XCTAssertEqual(Clip.presets.count, 9)
        for clip in Clip.presets {
            let (L, R) = clip.render()
            XCTAssertEqual(L.count, Int(clip.duration * 48_000), clip.name)
            let p = max(peak(L), peak(R))
            XCTAssertGreaterThan(p, 0.05, clip.name)
            XCTAssertLessThanOrEqual(p, 1, clip.name)
            XCTAssertTrue(L.allSatisfy(\.isFinite) && R.allSatisfy(\.isFinite), clip.name)
        }
    }

    func testClipPanAutomationMovesLeftToRight() {
        let steps = Clip.presets.first { $0.name.hasPrefix("Footsteps") }!
        let (L, R) = steps.render(normalize: false)
        let q = L.count / 4
        XCTAssertGreaterThan(rms(L[0..<q]), rms(R[0..<q]) * 2, "开头偏左")
        XCTAssertGreaterThan(rms(R[(3 * q)...]), rms(L[(3 * q)...]) * 2, "结尾偏右")
    }

    func testHeartbeatIsDoublets() {
        let beat = Clip.presets.first { $0.name == "Heartbeat" }!
        let (L, _) = beat.render()
        // 第一拍在 0 附近，第二拍在 0.18 s 附近
        XCTAssertGreaterThan(peak(L[0..<2400]), 0.3)
        XCTAssertGreaterThan(peak(L[Int(0.18 * 48_000)..<Int(0.23 * 48_000)]), 0.2)
        XCTAssertLessThan(peak(L[Int(0.32 * 48_000)..<Int(0.5 * 48_000)]), 0.05, "两拍之后有空隙")
    }
}
