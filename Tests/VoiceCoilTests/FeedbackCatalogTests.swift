import XCTest
import VoiceCoil

/// 某频率上的能量（Goertzel）。
func power(_ x: ArraySlice<Float>, hz: Double, sr: Double = 48_000) -> Double {
    let w = 2 * Double.pi * hz / sr, c = 2 * cos(w)
    var s1 = 0.0, s2 = 0.0
    for v in x { let s0 = Double(v) + c * s1 - s2; s2 = s1; s1 = s0 }
    return s1 * s1 + s2 * s2 - c * s1 * s2
}

/// A5：现有反馈的音圈版本。
final class FeedbackCatalogTests: XCTestCase {
    let expected = ["click", "speech-enter", "speech-release", "speech-estimated", "macro-texture",
                    "toggle-on", "toggle-off", "agent-done", "agent-approval", "agent-error"]

    func testAllTenMotorPresetsArePresent() {
        XCTAssertEqual(FeedbackCatalog.all.map(\.name), expected)
        for f in FeedbackCatalog.all {
            XCTAssertFalse(f.pulses.isEmpty, f.name)
            XCTAssertNotNil(FeedbackCatalog.named(f.name))
        }
        XCTAssertNil(FeedbackCatalog.named("confirm-wall"), "扳机预设不在 R3 里")
    }

    func testLengthMatchesTheOriginalTimeline() {
        let v = FeedbackCatalog.Voicing()
        for f in FeedbackCatalog.all {
            let (L, R) = FeedbackCatalog.render(f, voicing: v)
            XCTAssertEqual(L, R, "两路相同")
            let expectedSamples = (f.endMS + v.releaseMS) / 1000 * 48_000
            XCTAssertEqual(Double(L.count), expectedSamples, accuracy: 1, f.name)
            // 最后一个声音样本落在时间线结束之后、释放结束之前
            let last = L.lastIndex { abs($0) > 1e-4 } ?? 0
            XCTAssertEqual(Double(last) / 48, f.endMS, accuracy: v.releaseMS + 0.5, f.name)
            XCTAssertLessThanOrEqual(peak(L), 1, f.name)
            XCTAssertGreaterThan(peak(L), 0.1, f.name)
        }
    }

    func testPulsesStartAndStopWhereTheTimelineSays() {
        let f = FeedbackCatalog.named("toggle-off")!   // 0–120、210–330、420–540 ms
        let (L, _) = FeedbackCatalog.render(f)
        func r(_ a: Double, _ b: Double) -> ArraySlice<Float> { L[Int(a * 48)..<Int(b * 48)] }
        XCTAssertGreaterThan(rms(r(20, 100)), 0.2)
        XCTAssertLessThan(rms(r(140, 200)), 1e-3, "两段之间安静")
        XCTAssertGreaterThan(rms(r(230, 310)), 0.2)
        XCTAssertLessThan(rms(r(350, 410)), 1e-3)
    }

    /// strong（大马达）→ 低频载波，weak（小马达）→ 高频载波。
    func testStrongMapsToLowCarrierAndWeakToHigh() {
        let v = FeedbackCatalog.Voicing()
        func energies(strong: UInt8, weak: UInt8) -> (low: Double, high: Double) {
            let f = Feedback(name: "t", feel: "t", purpose: "t", pulses: [MotorPulse(atMS: 0, durationMS: 200, strong: strong, weak: weak)])
            let s = FeedbackCatalog.render(f, voicing: v).L[480..<9120]
            return (power(s, hz: v.lowHz), power(s, hz: v.highHz))
        }
        let strongOnly = energies(strong: 200, weak: 0)
        XCTAssertGreaterThan(strongOnly.low, strongOnly.high * 100)
        let weakOnly = energies(strong: 0, weak: 200)
        XCTAssertGreaterThan(weakOnly.high, weakOnly.low * 100)

        // macro-texture：第一段 strong 130 / weak 35，第二段 strong 35 / weak 110 → 低频比重先高后低
        let (L, _) = FeedbackCatalog.render(FeedbackCatalog.named("macro-texture")!, voicing: v)
        let a = L[Int(5 * 48)..<Int(40 * 48)], b = L[Int(115 * 48)..<Int(150 * 48)]
        XCTAssertGreaterThan(power(a, hz: v.lowHz) / power(a, hz: v.highHz), power(b, hz: v.lowHz) / power(b, hz: v.highHz) * 4)
    }

    func testVoicingParametersTakeEffect() {
        var v = FeedbackCatalog.Voicing()
        v.lowHz = 50
        v.gain = 0.5
        let f = Feedback(name: "t", feel: "t", purpose: "t", pulses: [MotorPulse(atMS: 0, durationMS: 200, strong: 100, weak: 0)])
        let quiet = FeedbackCatalog.render(f, voicing: v).L
        XCTAssertEqual(zeroCrossingFrequency(quiet[480..<9120]), 50, accuracy: 6)
        let loud = FeedbackCatalog.render(f, voicing: { var w = v; w.gain = 1; return w }()).L
        XCTAssertEqual(Double(peak(quiet)) / Double(peak(loud)), 0.5, accuracy: 0.05)
    }
}
