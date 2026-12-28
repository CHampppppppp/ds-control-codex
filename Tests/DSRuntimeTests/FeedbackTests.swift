import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class FeedbackTests: XCTestCase {
    func testAgentLightNeverOverridesCurrentLockListeningOrLayerHint() {
        var f = LightFeedback()
        f.update(state(), at: 0)
        XCTAssertEqual(f.rgb(at: 0, breathe: false, agent: .done), .init(0,1,0))
        XCTAssertEqual(f.rgb(at: 0, breathe: false, agent: .approval), .init(1,1,0))
        XCTAssertEqual(f.rgb(at: 0, breathe: false, agent: .error), .init(1,0,0))
        f.update(state(true, false), at: 0.1)
        XCTAssertEqual(f.rgb(at: 0.1, breathe: false), .init(0.55,0,1))
        f.update(state(true, false), transition: .macro, at: 0.2)
        XCTAssertTrue(f.hasHint(at: 0.499))
        XCTAssertEqual(f.rgb(at: 0.3, breathe: false, agent: .error), .init(0,1,1))
        XCTAssertFalse(f.hasHint(at: 0.5))
        XCTAssertEqual(f.rgb(at: 0.5, breathe: false, agent: .error), .init(1,0,0))
        f.update(state(false), at: 0.6)
        XCTAssertEqual(f.rgb(at: 0.6, listening: true, level: 1, agent: .error), .init(1,0.45,0))
        f.update(state(), at: 0.7)
        XCTAssertEqual(f.rgb(at: 0.7, listening: true, level: 1, agent: .error), .init(0,0.3,1))
    }

    private func state(_ enabled: Bool = true, _ sticks: Bool = true, _ layer: DesktopInput.Layer = .base) -> DesktopInput.State {
        DesktopInput.State(enabled: enabled, sticksEnabled: sticks, layer: layer)
    }

    func testThreeColorsAndBreatheOption() {
        for (enabled, sticks, expected): (Bool, Bool, LightFeedback.RGB) in [
            (false, false, .init(1, 0.45, 0)), (false, true, .init(1, 0.45, 0)),
            (true, false, .init(0.55, 0, 1)), (true, true, .init(0, 0.3, 1))
        ] {
            var f = LightFeedback()
            f.update(state(enabled, sticks), at: 0)
            XCTAssertEqual(f.rgb(at: 0, breathe: false), expected)
            XCTAssertEqual(f.rgb(at: 1, breathe: false), expected)
            if enabled { XCTAssertNotEqual(f.rgb(at: 0), f.rgb(at: 1)) }
            else { XCTAssertEqual(f.rgb(at: 0), f.rgb(at: 1)) }
        }
    }

    func testHintExpiresToCurrentSafetyAndOffCancelsOldHint() {
        var f = LightFeedback()
        f.update(state(true, true, .macro), transition: .macro, at: 0)
        XCTAssertEqual(f.rgb(at: 0.299), .init(0, 1, 1))
        f.update(state(true, false, .macro), at: 0.2)
        XCTAssertEqual(f.rgb(at: 0.3, breathe: false), .init(0.55, 0, 1))
        f.update(state(true, true, .macro), transition: .macro, at: 1)
        XCTAssertEqual(f.rgb(at: 1.1), .init(0, 1, 1))
        f.update(state(false, true, .disabled), at: 1.15)
        XCTAssertEqual(f.rgb(at: 1.15), .init(1, 0.45, 0))
        f.update(state(), at: 1.2)
        XCTAssertEqual(f.rgb(at: 1.21, breathe: false), .init(0, 0.3, 1))
        XCTAssertEqual(f.rgb(at: 3, breathe: false), .init(0, 0.3, 1))
    }

    func testTotalOffNeverUsesPeriodicListeningFallback() {
        for reactive in [true, false] {
            for breathe in [true, false] {
                var f = LightFeedback()
                f.update(state(false), at: 0)
                for t in [0.0, 0.1, 0.3, 0.6, 1.2, 4.0, 10.0] {
                    XCTAssertEqual(f.rgb(at: t, listening: true, level: nil, breathe: breathe, reactive: reactive), .init(1, 0.45, 0))
                }
            }
        }
    }

    func testListeningPreservesHueAndMinimumAndOnlyEnabledCanFallback() {
        var f = LightFeedback()
        for enabled in [false, true] {
            f.update(state(enabled), at: 0)
            for level: Float in [0, 0.5, 1] {
                let rgb = f.rgb(at: 0.2, listening: true, level: level)
                if enabled {
                    XCTAssertEqual(rgb.r, 0)
                    XCTAssertEqual(rgb.g, rgb.b * 0.3, accuracy: 0.00001)
                    XCTAssertGreaterThanOrEqual(rgb.b, 0.2)
                } else {
                    XCTAssertEqual(rgb, .init(1, 0.45, 0), "总关必须覆盖迟到音量并保持琥珀常亮")
                }
                XCTAssertEqual(rgb, f.rgb(at: 9, listening: true, level: level))
            }
        }
        f.update(state(), at: 0)
        XCTAssertNotEqual(f.rgb(at: 0, listening: true), f.rgb(at: 0.3, listening: true))
        XCTAssertEqual(f.rgb(at: 0, listening: true, breathe: false), f.rgb(at: 0.3, listening: true, breathe: false))
    }
}
