import XCTest
import AHAPConversion

/// A6：AHAP → 音圈波形。
final class AHAPWaveformTests: XCTestCase {
    let sr = 48_000.0

    func ahap(_ pattern: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["Version": 1, "Pattern": pattern])
    }

    func event(_ type: String, time: Double, duration: Double? = nil, intensity: Double = 1, sharpness: Double = 0.5) -> [String: Any] {
        var e: [String: Any] = ["EventType": type, "Time": time, "EventParameters": [
            ["ParameterID": "HapticIntensity", "ParameterValue": intensity],
            ["ParameterID": "HapticSharpness", "ParameterValue": sharpness]]]
        if let duration { e["EventDuration"] = duration }
        return ["Event": e]
    }

    func peak(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { max($0, abs($1)) } }
    func crossings(_ x: ArraySlice<Float>) -> Double {
        var n = 0, prev = x.first ?? 0
        for v in x.dropFirst() { if prev <= 0 && v > 0 { n += 1 }; prev = v }
        return Double(n) / (Double(x.count) / sr)
    }

    func testTransientStartsAtItsTimeAndSharpnessRaisesPitch() throws {
        for (time, sharpness) in [(0.0, 0.0), (0.25, 0.5), (0.5, 1.0)] {
            let (L, R) = try AHAPWaveform.render(try ahap([event("HapticTransient", time: time, sharpness: sharpness)]))
            XCTAssertEqual(L, R)
            let onset = L.firstIndex { abs($0) > 1e-4 } ?? -1
            XCTAssertEqual(Double(onset) / sr, time, accuracy: 0.001)
            let expectedLength = time + 6 * AHAPWaveform.transientDecay(sharpness: sharpness)
            XCTAssertEqual(Double(L.count) / sr, expectedLength, accuracy: 0.001)
        }
        XCTAssertEqual(AHAPWaveform.frequency(sharpness: 0), 60, accuracy: 1e-9)
        XCTAssertEqual(AHAPWaveform.frequency(sharpness: 1), 400, accuracy: 1e-9)
        XCTAssertGreaterThan(AHAPWaveform.transientDecay(sharpness: 0), AHAPWaveform.transientDecay(sharpness: 1))
    }

    func testContinuousFollowsDurationIntensityAndSharpness() throws {
        let data = try ahap([event("HapticContinuous", time: 0.1, duration: 0.5, intensity: 0.4, sharpness: 0.5)])
        let (L, _) = try AHAPWaveform.render(data)
        XCTAssertEqual(Double(L.count) / sr, 0.6, accuracy: 0.001)
        XCTAssertEqual(peak(L[0..<Int(0.099 * sr)]), 0)
        let body = L[Int(0.15 * sr)..<Int(0.55 * sr)]
        XCTAssertEqual(Double(peak(body)), tanh(0.4), accuracy: 0.01)
        XCTAssertEqual(crossings(body), AHAPWaveform.frequency(sharpness: 0.5), accuracy: 5)
    }

    func testIntensityControlScalesAndSharpnessControlShiftsContinuous() throws {
        let curve: [String: Any] = ["ParameterCurve": ["ParameterID": "HapticIntensityControl", "Time": 0,
            "ParameterCurveControlPoints": [["Time": 0, "ParameterValue": 1], ["Time": 0.5, "ParameterValue": 0.25]]]]
        let (L, _) = try AHAPWaveform.render(try ahap([event("HapticContinuous", time: 0, duration: 0.6, intensity: 1, sharpness: 0.2), curve]))
        let early = peak(L[Int(0.02 * sr)..<Int(0.05 * sr)]), late = peak(L[Int(0.52 * sr)..<Int(0.58 * sr)])
        XCTAssertEqual(Double(late), tanh(0.25), accuracy: 0.02)
        XCTAssertGreaterThan(early, late * 2.5)

        let sharpen: [String: Any] = ["Parameter": ["ParameterID": "HapticSharpnessControl", "Time": 0, "ParameterValue": 0.5]]
        let (S, _) = try AHAPWaveform.render(try ahap([event("HapticContinuous", time: 0, duration: 0.4, intensity: 0.5, sharpness: 0.2), sharpen]))
        XCTAssertEqual(crossings(S[Int(0.05 * sr)..<Int(0.35 * sr)]), AHAPWaveform.frequency(sharpness: 0.7), accuracy: 6)
    }

    func testGainAndBounds() throws {
        let data = try ahap((0..<8).map { _ in event("HapticTransient", time: 0, intensity: 1, sharpness: 0.3) })
        let (L, _) = try AHAPWaveform.render(data, options: WaveformOptions(gain: 2))
        XCTAssertLessThanOrEqual(peak(L[...]), 1)
        let (Q, _) = try AHAPWaveform.render(try ahap([event("HapticTransient", time: 0, intensity: 0.1, sharpness: 0.3)]),
                                             options: WaveformOptions(gain: 0.5))
        let (F, _) = try AHAPWaveform.render(try ahap([event("HapticTransient", time: 0, intensity: 0.1, sharpness: 0.3)]))
        XCTAssertEqual(Double(peak(Q[...])) / Double(peak(F[...])), 0.5, accuracy: 0.02)
    }

    func testInvalidAHAPThrows() {
        XCTAssertThrowsError(try AHAPWaveform.render(Data("{}".utf8)))
        XCTAssertThrowsError(try AHAPWaveform.render(Data("not json".utf8)))
    }

    func testEverySampleFileRenders() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("samples/haptics/ahap")
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "ahap" }
        XCTAssertEqual(files.count, 21)
        for url in files {
            let (L, _) = try AHAPWaveform.render(try Data(contentsOf: url))
            XCTAssertFalse(L.isEmpty, url.lastPathComponent)
            XCTAssertGreaterThan(peak(L[...]), 0.05, url.lastPathComponent)
            XCTAssertLessThanOrEqual(peak(L[...]), 1, url.lastPathComponent)
            XCTAssertTrue(L.allSatisfy(\.isFinite), url.lastPathComponent)
        }
    }
}
