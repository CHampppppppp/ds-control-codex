// CFG-HAPTIC 改版（工作台）：包络层——校验整份拒收、写出再读回逐样本一致、振幅曲线与弯曲、频率滑音、谐波、3 秒上限。
import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class HapticEnvelopeTests: XCTestCase {
    static let thud = #"{"amp":[{"t":0,"v":0},{"t":0.005,"v":1},{"t":0.2,"v":0,"bend":3}],"freq":[{"t":0,"hz":160},{"t":0.2,"hz":80}],"harmonics":[1,0.5,0,0.25],"noise":0.2,"pan":0.5}"#
    func cue(_ envelope: String) -> String { #"{"cues":{"a":{"layers":[{"envelope":"# + envelope + "}]}}}" }
    func rejected(_ envelope: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
        do { _ = try HapticCueLibraryTests.config(cue(envelope)); XCTFail("应该拒收：\(envelope)", file: file, line: line); return nil }
        catch { return "\(error)" }
    }

    func testBadCurvesAreRefusedWhole() {
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":1}],"freq":[{"t":0,"hz":100}]}"#))                                      // 一个点
        XCTAssert(rejected(#"{"amp":[{"t":0.1,"v":1},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":100}]}"#)?.contains(L10n.t("app.hapticEnvelope.order.error")) == true)
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":2},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":100}]}"#))                     // 振幅越界
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":1},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":5}]}"#))                       // 频率越界
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":1},{"t":3.5,"v":0}],"freq":[{"t":0,"hz":100}]}"#))                     // 超过 3 秒
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":1},{"t":0.1,"v":0}],"freq":[]}"#))
        XCTAssert(rejected(#"{"amp":[{"t":0,"v":1},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":100}],"harmonics":[0,0]}"#)?.contains("至少一个谐波") == true)
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":1},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":100}],"harmonics":[1,1,1,1,1,1,1,1,1]}"#))
        XCTAssertNotNil(rejected(#"{"amp":[{"t":0,"v":1,"curve":2},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":100}]}"#))            // 未知字段
        let late = #"{"cues":{"a":{"layers":[{"at":2.9,"envelope":{"amp":[{"t":0,"v":1},{"t":0.2,"v":0}],"freq":[{"t":0,"hz":100}]}}]}}}"#
        XCTAssertThrowsError(try HapticCueLibraryTests.config(late))
    }

    func testEnvelopeSurvivesWritingAndReading() throws {
        let config = try HapticCueLibraryTests.config(cue(Self.thud))
        let again = try Configuration.validated(config.encoded(differencesOnly: true))
        XCTAssertEqual(again.haptics.cues, config.haptics.cues)
        let render = { (h: Configuration.Haptics) in try HapticCueRouting.render(cue: "a", feel: "rubber", strength: 1, pan: 0, haptics: h) }
        XCTAssertEqual(try render(config.haptics).L, try render(again.haptics).L)
        // Defaults are left out when written.
        let plain = try HapticCueLibraryTests.config(cue(#"{"amp":[{"t":0,"v":1},{"t":0.1,"v":0}],"freq":[{"t":0,"hz":100}]}"#))
        let json = HapticCueJSON.cue(plain.haptics.cues["a"]!)
        let layer = (json["layers"] as! [[String: Any]])[0]["envelope"] as! [String: Any]
        XCTAssertEqual(Set(layer.keys), ["amp", "freq"])
    }

    func testTheSoundFollowsTheCurves() {
        let e = HapticEnvelope(amp: [.init(t: 0, v: 0), .init(t: 0.01, v: 1), .init(t: 0.1, v: 0.5), .init(t: 0.2, v: 0, bend: 3)],
                               freq: [.init(t: 0, hz: 100), .init(t: 0.2, hz: 400)])
        XCTAssertEqual(e.ampAt(0.01), 1, accuracy: 1e-9)
        XCTAssertEqual(e.ampAt(0.055), 0.75, accuracy: 1e-9)                               // straight segment
        XCTAssertGreaterThan(0.5 - e.ampAt(0.15), 0.5 * 0.5)                               // bend 3: most of the fall early
        XCTAssertEqual(e.freqAt(0.1), 200, accuracy: 1e-6)                                 // log glide: 100 → 400 passes 200 halfway
        let sound = e.render(strength: 1, pan: 0, seed: 1)
        XCTAssertEqual(sound.L.count, Int(0.2 * 48_000) + 1)
        let peak = { (from: Double, to: Double) in sound.L[Int(from * 48_000)..<Int(to * 48_000)].map { abs($0) }.max()! }
        XCTAssertGreaterThan(peak(0.005, 0.02), peak(0.17, 0.2) * 3)
        XCTAssertEqual(sound.L, sound.R)                                                   // centred
        let right = e.render(strength: 1, pan: 1, seed: 1)
        XCTAssertLessThan(right.L.map { abs($0) }.max()!, 1e-6)
        XCTAssertEqual(e.render(strength: 0.5, pan: 0, seed: 1).L.map { abs($0) }.max()!, sound.L.map { abs($0) }.max()! * 0.5, accuracy: 0.05)
    }

    func testHarmonicsChangeTheTimbreNotTheLength() {
        let base = HapticEnvelope(amp: [.init(t: 0, v: 0.5), .init(t: 0.1, v: 0.5)], freq: [.init(t: 0, hz: 100)])
        var bright = base; bright.harmonics = [0, 0, 1]
        let a = base.render(strength: 1, pan: 0, seed: 1), b = bright.render(strength: 1, pan: 0, seed: 1)
        XCTAssertEqual(a.L.count, b.L.count)
        let crossings = { (x: [Float]) in zip(x, x.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count }
        XCTAssertEqual(Double(crossings(b.L)) / Double(crossings(a.L)), 3, accuracy: 0.2)   // third harmonic only: 300 Hz
    }

    func testCatalogTellsThePageTheLimits() {
        let limits = HapticLimits.json
        XCTAssertEqual(limits["harmonics"] as? Int, 8)
        XCTAssertEqual(limits["envelopePoints"] as? Int, 16)
    }
}
