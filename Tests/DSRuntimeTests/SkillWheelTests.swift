import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// TSK-WHEEL R1–R5: both triggers pulled to the end open the wheel, the right stick picks, letting go runs it.
final class SkillWheelTests: XCTestCase {
    private var wheel = SkillWheel()
    private let cells: [SkillWheel.Slot: SkillWheel.Cell] = [
        .up: .init(symbol: "clipboard", name: "复制", content: .action(.copy)),
        .downLeft: .init(symbol: "folder", name: "常用", content: .folder([.upRight: .init(symbol: "circle-check", name: "粘贴", content: .action(.paste))])),
    ]
    @discardableResult
    private func feed(l2: Float = 1, r2: Float = 1, stick degrees: Double? = nil, length: Float = 1, buttons: Set<DesktopInput.Button> = [],
                      r3: Bool = false, l2Voice: Bool = false, leftX: Float = 0.2, at t: Double, _ cells: [SkillWheel.Slot: SkillWheel.Cell]? = nil) -> SkillWheel.Result {
        let x = degrees.map { Float(cos($0 * .pi / 180)) * length } ?? 0, y = degrees.map { Float(sin($0 * .pi / 180)) * length } ?? 0
        let input = DesktopInput.Snapshot(buttons: buttons, l2: l2, r2: r2, leftX: leftX, rightX: x, rightY: y, l2IsVoice: l2Voice, actualR3: r3)
        return wheel.receive(input, cells: cells ?? self.cells, at: t)
    }

    func testOpensOnlyWhenBothTriggersReachTheEndWithNothingElseHeld() {
        let refused: [(String, () -> SkillWheel.Result)] = [
            ("one trigger short", { self.feed(l2: 0.91, at: 0) }),
            ("a button held (L1 layer)", { self.feed(buttons: [.l1], at: 0) }),
            ("R3 held (wake gesture)", { self.feed(r3: true, at: 0) }),
            ("a trigger is the dictation key", { self.feed(l2Voice: true, at: 0) }),
            ("nothing in the wheel", { self.feed(at: 0, [:]) }),
        ]
        for (why, attempt) in refused {
            wheel = SkillWheel()
            XCTAssertFalse(attempt().events.contains(.opened), why); XCTAssertFalse(wheel.isOpen, why)
        }
        wheel = SkillWheel()
        XCTAssertEqual(feed(at: 0).events, [.opened]); XCTAssertTrue(wheel.isOpen)
    }

    func testTheStickPicksTheNearestFilledSlotWithHysteresis() {
        feed(at: 0)
        XCTAssertEqual(feed(stick: 80, at: 0.1).events, [.picked(.up)])
        XCTAssertEqual(feed(stick: 30, length: 0.4, at: 0.15).events, [])                // between the thresholds: keeps up
        XCTAssertEqual(feed(stick: 30, at: 0.2).events, [.picked(nil)])                   // upRight is empty
        XCTAssertEqual(feed(stick: 90, at: 0.25).events, [.picked(.up)])
        XCTAssertEqual(feed(stick: 90, length: 0.2, at: 0.3).events, [.picked(nil)])      // back to the centre
    }

    func testLettingGoOfEitherTriggerRunsThePickedActionOrNothing() {
        feed(at: 0); feed(stick: 90, at: 0.1)
        XCTAssertEqual(feed(l2: 0.4, stick: 90, at: 0.2).events, [.fired(.copy), .closed]); XCTAssertFalse(wheel.isOpen)
        wheel = SkillWheel()
        feed(at: 1); feed(stick: 90, at: 1.1); feed(stick: 90, length: 0.1, at: 1.2)
        XCTAssertEqual(feed(r2: 0.3, at: 1.3).events, [.closed])                           // back in the centre: cancelled
    }

    func testAFolderOpensAfterAPauseAndTheCentreGoesBackAfterAnother() {
        feed(at: 0)
        XCTAssertEqual(feed(stick: -150, at: 0.1).events, [.picked(.downLeft)])
        XCTAssertEqual(feed(stick: -150, at: 0.39).events, [])
        XCTAssertEqual(feed(stick: -150, at: 0.41).events, [.entered(.downLeft)]); XCTAssertEqual(wheel.folder, .downLeft)
        XCTAssertEqual(feed(stick: 30, at: 0.5).events, [.picked(.upRight)])
        // Sweeping through the centre does not leave the folder.
        feed(stick: 30, length: 0.1, at: 0.55); feed(stick: 30, at: 0.6)
        XCTAssertEqual(wheel.folder, .downLeft)
        feed(stick: 30, length: 0.1, at: 0.7)
        XCTAssertEqual(feed(stick: 30, length: 0.1, at: 0.91).events, [.left]); XCTAssertNil(wheel.folder)
        // A folder itself never runs: letting go on it is a cancel.
        feed(stick: -150, at: 1.0)
        XCTAssertEqual(feed(l2: 0, stick: -150, at: 1.1).events, [.closed])
        // Inside the folder, letting go runs its macro.
        wheel = SkillWheel(); feed(at: 2); feed(stick: -150, at: 2.1); feed(stick: -150, at: 2.5); feed(stick: 30, at: 2.6)
        XCTAssertEqual(feed(l2: 0, stick: 30, at: 2.7).events, [.fired(.paste), .closed])
    }

    func testTheTriggersAndBothSticksAreHiddenWhileOpenAndUntilReleased() {
        XCTAssertEqual(feed(l2: 0, r2: 0, stick: 90, length: 0.2, leftX: 0.4, at: -1).input.leftX, 0.4)  // closed: the cursor moves
        let open = feed(stick: 90, leftX: 0.4, at: 0)
        XCTAssertEqual(open.input.l2, 0); XCTAssertEqual(open.input.r2, 0); XCTAssertEqual(open.input.rightY, 0)
        XCTAssertEqual(open.input.leftX, 0)                                               // CFG-WHEEL: neither stick moves anything
        XCTAssertEqual(feed(l2: 0.4, stick: 90, leftX: 0.6, at: 0.05).input.leftX, 0)    // closed, left not yet centred: still hidden
        XCTAssertEqual(feed(l2: 0.1, r2: 0.1, stick: 90, leftX: 0.1, at: 0.06).input.leftX, 0.1, accuracy: 0.001)  // centred: passes
        wheel = SkillWheel(); feed(at: 0); feed(stick: 90, at: 0.01)
        let closing = feed(l2: 0.4, r2: 1, stick: 90, at: 0.1)
        XCTAssertEqual(closing.input.r2, 0); XCTAssertEqual(closing.input.l2, 0); XCTAssertEqual(closing.input.rightY, 0)
        let after = feed(l2: 0.1, r2: 0.6, stick: 90, length: 0.6, at: 0.2)
        XCTAssertEqual(after.input.r2, 0); XCTAssertEqual(after.input.rightY, 0)          // R2 above 0.2, stick not centred: still hidden
        XCTAssertEqual(feed(l2: 0.1, r2: 0.6, stick: 90, length: 0.2, at: 0.25).input.rightY, 0.2, accuracy: 0.001)  // centred once: passes
        XCTAssertEqual(feed(l2: 0.3, r2: 0.1, at: 0.3).input.l2, 0.3)                     // L2 went under 0.2 once: passes again
        // Both have to come back under 0.2 before the wheel opens again.
        wheel = SkillWheel(); feed(at: 1); feed(l2: 0.4, at: 1.1)
        XCTAssertFalse(feed(at: 1.2).events.contains(.opened))
        feed(l2: 0, r2: 0, at: 1.3)
        XCTAssertEqual(feed(at: 1.4).events, [.opened])
    }

    func testCancelClosesWithoutRunning() {
        feed(at: 0); feed(stick: 90, at: 0.1)
        XCTAssertEqual(wheel.cancel(), [.closed]); XCTAssertFalse(wheel.isOpen)
        XCTAssertEqual(wheel.cancel(), [])
    }

    func testSlotsPanToTheirSide() {
        XCTAssertEqual(SkillWheel.Slot.layout(6).map(\.pan), [0, 0.87, 0.87, 0, -0.87, -0.87])
        XCTAssertEqual(SkillWheel.Slot.layout(8).map { $0.pan(in: 8) }, [0, 0.71, 1, 0.71, 0, -0.71, -1, -0.71])
        XCTAssertEqual(SkillWheel.Slot.layout(4).map { $0.pan(in: 4) }, [0, 1, 0, -1])
    }
}

/// TSK-WHEEL R6: the wheel in the configuration file.
final class SkillWheelConfigurationTests: XCTestCase {
    private let sample = #""wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"},"downLeft":{"emoji":"📁","name":"常用","folder":{"upRight":{"emoji":"✅","name":"粘贴","action":"paste"}}}}"#

    func testReadsWritesAndKeepsTheWheel() throws {
        let config = ConfigFixture.value(sample)
        XCTAssertEqual(config.wheel[.up], .init(symbol: "rocket", name: "复制", content: .action(.copy)))
        XCTAssertEqual(config.wheel[.downLeft]?.content, .folder([.upRight: .init(symbol: "circle-check", name: "粘贴", content: .action(.paste))]))
        XCTAssertEqual(try Configuration.validated(config.encoded(differencesOnly: true)), config)
        XCTAssertEqual(try config.resettingGlobal().wheel, config.wheel)                          // 恢复默认 keeps it
        let app = ConfigFixture.value(sample + #","apps":{"com.apple.Safari":{"base":{"cross":"copy"}}}"#)
        XCTAssertEqual(app.effective(for: "com.apple.Safari").wheel, config.wheel)                // every app uses Global's
        XCTAssertTrue(Configuration.builtIn.wheel.isEmpty)
    }

    func testRejectsBrokenCellsAtTheirPath() {
        let cases: [(String, String)] = [
            (#""wheel":{"up":{"symbol":"no-such-symbol","name":"x","action":"copy"}}"#, "$.wheel.up.symbol"),
            (#""wheel":{"up":{"name":"x","action":"copy"}}"#, "$.wheel.up.symbol"),
            (#""wheel":{"up":{"symbol":"star","emoji":"🚀","name":"x","action":"copy"}}"#, "$.wheel.up"),
            (#""wheel":{"up":{"emoji":"🚀","name":" ","action":"copy"}}"#, "$.wheel.up.name"),
            (#""wheel":{"up":{"emoji":"🚀","name":"x"}}"#, "$.wheel.up"),
            (#""wheel":{"up":{"emoji":"🚀","name":"x","action":"copy","folder":{}}}"#, "$.wheel.up"),
            (#""wheel":{"up":{"emoji":"🚀","name":"x","action":"dictation"}}"#, "$.wheel.up.action"),
            (#""wheel":{"up":{"emoji":"🚀","name":"x","action":"user:没有这个宏"}}"#, "$.wheel.up.action"),
            (#""wheel":{"left":{"emoji":"🚀","name":"x","action":"copy"}}"#, "$.wheel.left"),
            (#""wheel":{"up":{"emoji":"📁","name":"x","folder":{"down":{"emoji":"📁","name":"y","folder":{}}}}}"#, "$.wheel.up.folder.down"),
        ]
        for (body, path) in cases {
            XCTAssertThrowsError(try Configuration.validated(Data(("{\"schemaVersion\":1," + body + "}").utf8)), body) { error in
                XCTAssertEqual(Configuration.fieldErrors(error).first?["path"], path, body)
            }
        }
        XCTAssertThrowsError(try Configuration.validated(Data(#"{"schemaVersion":1,"apps":{"com.apple.Safari":{"wheel":{}}}}"#.utf8)))
    }

    /// R1: L2+R2 never needs a conflict check, because no combo may use either trigger at all.
    func testNoComboCanTakeBothTriggers() {
        XCTAssertThrowsError(try Configuration.validated(Data(#"{"schemaVersion":1,"triggers":{"chord:l2+r2":"copy"}}"#.utf8)))
    }

    func testAHeldKeyCannotGoInTheWheel() {
        let body = #"{"schemaVersion":1,"macros":{"binding:1":{"keyCodes":[56],"mode":"hold"}},"wheel":{"up":{"emoji":"🚀","name":"x","action":"binding:1"}}}"#
        XCTAssertThrowsError(try Configuration.validated(Data(body.utf8))) { error in
            XCTAssertEqual(Configuration.fieldErrors(error).first?["path"], "$.wheel.up.action")
        }
    }
}
