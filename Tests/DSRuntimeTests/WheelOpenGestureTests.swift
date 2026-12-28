import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// CFG-CORE · 输入: the wheel's opening gesture is its own part; anything else may open a wheel by name.
final class WheelOpenGestureTests: XCTestCase {
    private let cells: [SkillWheel.Slot: SkillWheel.Cell] = [.up: .init(symbol: "clipboard", name: "复制", content: .action(.copy))]
    private func snapshot(l2: Float, r2: Float, rightY: Float = 0) -> DesktopInput.Snapshot {
        DesktopInput.Snapshot(buttons: [], l2: l2, r2: r2, leftX: 0, rightX: 0, rightY: rightY, l2IsVoice: false, actualR3: false)
    }

    func testOpenByNameWithoutTheGesture() {
        var wheel = SkillWheel()
        XCTAssertEqual(wheel.open("main", wheels: Configuration.Wheels(), at: 0), [.opened])
        XCTAssertTrue(wheel.isOpen); XCTAssertEqual(wheel.wheel, "main"); XCTAssertTrue(wheel.stickHidden)
        // Opened by name, steering and the pick are the wheel's as usual.
        _ = wheel.receive(snapshot(l2: 1, r2: 1, rightY: 1), cells: cells, at: 0.1)
        XCTAssertEqual(wheel.release(cells: cells), [.fired(.copy), .closed])
        XCTAssertFalse(wheel.isOpen)
    }
    func testGestureThresholdsAreTheOldOnes() {
        XCTAssertEqual(SkillWheel.openAt, 0.92); XCTAssertEqual(SkillWheel.letGoAt, 0.5); XCTAssertEqual(SkillWheel.rearmAt, 0.2)
        var gesture = WheelOpenGesture()
        XCTAssertFalse(gesture.shouldOpen(snapshot(l2: 0.91, r2: 1), isOpen: false, hasCells: true))
        XCTAssertTrue(gesture.shouldOpen(snapshot(l2: 0.92, r2: 0.92), isOpen: false, hasCells: true))
        var held = snapshot(l2: 1, r2: 1); gesture.hide(&held)
        XCTAssertEqual(held.l2, 0); XCTAssertEqual(held.r2, 0)
        XCTAssertTrue(gesture.letGo(snapshot(l2: 0.49, r2: 1)))
        XCTAssertFalse(gesture.letGo(snapshot(l2: 0.5, r2: 0.5)))
        // Not again until both come back under 0.2.
        XCTAssertFalse(gesture.shouldOpen(snapshot(l2: 1, r2: 1), isOpen: false, hasCells: true))
        _ = gesture.shouldOpen(snapshot(l2: 0.1, r2: 0.1), isOpen: false, hasCells: true)
        XCTAssertTrue(gesture.shouldOpen(snapshot(l2: 1, r2: 1), isOpen: false, hasCells: true))
    }
}
