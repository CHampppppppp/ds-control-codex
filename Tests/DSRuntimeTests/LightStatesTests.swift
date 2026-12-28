import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-CORE · 灯: the light-bar state table gives exactly the colors `LightFeedback.rgb` computed before (024e81a).
final class LightStatesTests: XCTestCase {
    typealias RGB = LightFeedback.RGB
    /// `LightFeedback.rgb` as it was, with the agent colors as they were.
    private func before(_ i: LightBarState.Input, at now: Double) -> RGB {
        if i.enabled, !i.listening, !i.hinted, let agent = i.agent {
            switch agent { case .done: return RGB(0, 1, 0); case .approval: return RGB(1, 1, 0); case .error: return RGB(1, 0, 0) }
        }
        let color: RGB
        if !i.enabled { color = RGB(1, 0.45, 0) }
        else if i.hinted { color = RGB(0, 1, 1) }
        else { color = i.sticksEnabled ? RGB(0, 0.3, 1) : RGB(0.55, 0, 1) }
        let scale: Float
        if !i.enabled { scale = 1 }
        else if i.listening, i.reactive, let level = i.level { scale = 0.2 + 0.8 * Float(pow(Double(min(1, max(0, level))), 1.4)) }
        else if !i.breathe || i.hinted { scale = 1 }
        else {
            let period = i.listening ? 1.2 : 4.0
            scale = Float(0.2 + 0.8 * (0.5 + 0.5 * sin(2 * .pi * now / period)))
        }
        return RGB(color.r * scale, color.g * scale, color.b * scale)
    }

    func testEveryStateCombinationGivesTheOldColor() {
        let agents: [AgentKind?] = [nil] + AgentKind.allCases
        let levels: [Float?] = [nil, -0.5, 0, 0.37, 1, 2]
        var checked = 0
        for enabled in [false, true] { for sticks in [false, true] { for hinted in [false, true] {
            // `hinted` is only ever true while enabled (`LightFeedback.hasHint`).
            if hinted && !enabled { continue }
            for listening in [false, true] { for level in levels { for reactive in [false, true] { for breathe in [false, true] {
                for agent in agents { for now in [0.0, 0.3, 1.1, 2.9, 7.25] {
                    let input = LightBarState.Input(enabled: enabled, sticksEnabled: sticks, hinted: hinted, listening: listening,
                                                    level: level, reactive: reactive, breathe: breathe, agent: agent)
                    let got = Names.table.light(input, at: now), want = before(input, at: now)
                    XCTAssertEqual(got.r, want.r, accuracy: 1e-6, "\(input) at \(now)")
                    XCTAssertEqual(got.g, want.g, accuracy: 1e-6, "\(input) at \(now)")
                    XCTAssertEqual(got.b, want.b, accuracy: 1e-6, "\(input) at \(now)")
                    checked += 1
                } }
            } } } }
        } } }
        XCTAssertGreaterThan(checked, 5000)
    }
    func testFeedbackGoesThroughTheTable() {
        var feedback = LightFeedback()
        var state = DesktopInput.State(); state.enabled = true
        feedback.update(state, transition: .macro, at: 10)
        XCTAssertEqual(feedback.rgb(at: 10.1), RGB(0, 1, 1))
        XCTAssertEqual(feedback.rgb(at: 10.5, agent: .error), RGB(1, 0, 0))
    }
    func testNoDuplicateAndEveryPrioritizedStateExists() {
        XCTAssertEqual(Set(Names.table.lightPriority).count, Names.table.lightPriority.count)
        for name in Names.table.lightPriority { XCTAssertNotNil(Names.table.lightStates[name], name) }
    }
    /// Acceptance 5: a new state is an entry in a part plus its place in the order.
    func testANewStateInADomainPart() {
        let part = Names(lightStates: [.init(name: "test-white", color: .init(1, 1, 1), effect: .solid) { $0.agent == .done && $0.listening }],
                         lightPriority: ["test-white"])
        let table = Names.Table([part] + Names.contributions)
        XCTAssertEqual(table.duplicates, [])
        let input = LightBarState.Input(enabled: true, sticksEnabled: true, hinted: false, listening: true, level: nil,
                                        reactive: true, breathe: true, agent: .done)
        XCTAssertEqual(table.light(input, at: 0), RGB(1, 1, 1))
        XCTAssertNotEqual(Names.table.light(input, at: 0), RGB(1, 1, 1))
    }
}
