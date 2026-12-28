import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-INPUT (design 4.2): stick shape (deadzone, outer ring, axial deadzone, curve exponent) and stick roles.
final class InputCurveTests: XCTestCase {
    private typealias Shape = Configuration.Parameters.StickShape

    func testTheShippedShapeIsTheOldSquare() {
        for (x, y) in [(Float(0.3), Float(0.4)), (0.9, -0.1), (0.05, 0.05)] {
            let a = StickCurve.shaped(x, y, Shape(dead: 0.1)), mag = hypot(x, y)
            let n = max(0, (mag - 0.1) / 0.9), want = mag <= 0.1 ? 0 : Double(n * n)
            XCTAssertEqual(hypot(a.0, a.1), want, accuracy: 1e-6)
        }
    }
    func testExponentOuterRingAndAxisDeadzone() {
        XCTAssertEqual(StickCurve.shaped(0.55, 0, Shape(dead: 0.1, exponent: 1)).0, 0.5, accuracy: 1e-6)   // linear
        XCTAssertEqual(StickCurve.shaped(0.85, 0, Shape(dead: 0.1, outer: 0.15)).0, 1, accuracy: 1e-6)     // full speed in the ring
        let straight = StickCurve.shaped(0.9, 0.1, Shape(dead: 0.1, axis: 0.2))
        XCTAssertEqual(straight.1, 0)                                                                    // stays horizontal
        XCTAssertNotEqual(StickCurve.shaped(0.9, 0.1, Shape(dead: 0.1)).1, 0)
    }
    /// ST-14: the settings page's stick trial computes the same (ui/src/settings/stickShape.ts, stickShape.test.ts):
    /// centre, the dead zone's edge, the axis drop, the outer ring and the extremes, from one shared file of cases.
    func testThePageStickTrialCasesAreWhatTheAppDoes() throws {
        let root = Repository.root
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/stick-shape-cases.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 20)
        for entry in cases {
            let name = entry["name"] as! String, s = entry["shape"] as! [String: Double], out = entry["out"] as! [Double]
            let shape = Shape(dead: Float(s["dead"]!), outer: Float(s["outer"]!), axis: Float(s["axis"]!), exponent: s["exponent"]!)
            let got = StickCurve.shaped(Float(entry["x"] as! Double), Float(entry["y"] as! Double), shape)
            XCTAssertEqual(got.0, out[0], accuracy: 1e-6, name); XCTAssertEqual(got.1, out[1], accuracy: 1e-6, name)
        }
    }
    func testTheParametersReachTheShape() {
        let p = ConfigFixture.value(#""parameters":{"cursorCurve":1.5,"cursorOuterDeadzone":0.1,"scrollAxisDeadzone":0.2}"#).parameters
        XCTAssertEqual(p.cursorShape.exponent, 1.5); XCTAssertEqual(p.cursorShape.outer, 0.1, accuracy: 1e-6)
        XCTAssertEqual(p.scrollShape.axis, 0.2, accuracy: 1e-6)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"cursorCurve":3.5}}"#).diagnostics.isEmpty)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"cursorDeadzone":0.5,"cursorOuterDeadzone":0.5}}"#).diagnostics.isEmpty)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"pressThreshold":0.8,"safeThreshold":0.7}}"#).diagnostics.isEmpty)
    }
    func testStickRoles() {
        func moved(_ body: String, _ sample: DesktopInput.Snapshot) -> (move: Bool, scroll: Bool) {
            var s = DesktopSession(configuration: ConfigFixture.value(body)); _ = s.begin(.init(), at: 0)
            let out = s.receive(sample, cause: .tick, at: 0.05, generation: s.generation)
            return (out.contains { if case .move = $0 { return true }; return false }, out.contains { if case .scroll = $0 { return true }; return false })
        }
        XCTAssertEqual(moved(#""parameters":{}"#, .init(leftX: 1)).move, true)
        let swapped = moved(#""parameters":{"swapSticks":true}"#, .init(leftX: 1))
        XCTAssertEqual(swapped.move, false); XCTAssertEqual(swapped.scroll, true)
        XCTAssertEqual(moved(#""parameters":{"cursorStick":false}"#, .init(leftX: 1)).move, false)
        XCTAssertEqual(moved(#""parameters":{"scrollStick":false}"#, .init(rightY: 1)).scroll, false)
    }
}
