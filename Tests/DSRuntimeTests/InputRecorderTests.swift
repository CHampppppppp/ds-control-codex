import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// Design 12.3: a recording is judged only after everything has been let go for a second.
final class InputRecorderTests: XCTestCase {
    private func record(_ frames: [(Double, Set<String>)], as kind: Bindings.Gesture? = nil) -> InputRecorder.Outcome? {
        var recorder = InputRecorder(at: 0, resume: true, kind: kind)
        for (t, down) in frames { recorder.receive(down, at: t) }
        return recorder.outcome
    }

    func testEachKindIsNamedOnlyAfterAQuietSecond() {
        XCTAssertNil(record([(0.1, ["cross"]), (0.2, []), (1.1, [])]))
        XCTAssertEqual(record([(0.1, ["cross"]), (0.2, []), (1.2, [])]), .trigger("tap:cross"))
        XCTAssertEqual(record([(0.1, ["cross"]), (0.6, []), (1.6, [])]), .trigger("hold:cross"))
        XCTAssertEqual(record([(0.1, ["cross"]), (0.15, []), (0.25, ["cross"]), (0.3, []), (1.3, [])]), .trigger("double:cross"))
        XCTAssertEqual(record([(0.1, ["touchpadQ2"]), (0.2, []), (1.2, [])]), .trigger("tap:touchpadQ2"))
        XCTAssertEqual(record([(0.1, ["circle", "cross"]), (0.2, []), (1.2, [])]), .trigger("chord:cross+circle"))
        XCTAssertEqual(record([(0.1, ["l1"]), (0.2, ["l1", "l2"]), (0.4, ["l1", "l2", "up"]), (0.5, ["l1", "l2"]), (0.6, ["l1", "l2", "up"]), (0.7, []), (1.7, [])]),
                       .trigger("seq:l1+l2>up,up"))
        XCTAssertEqual(record([(0.1, ["r1"]), (0.3, ["r1", "leftStickUp"]), (0.4, []), (1.4, [])]), .trigger("seq:r1>leftStickUp"))
        XCTAssertEqual(record([(0.1, ["cross"]), (0.3, ["cross", "circle"]), (0.4, ["circle"]), (0.6, []), (1.6, [])]), .trigger("seq:cross>circle"))
    }

    func testUnclearInputFailsInsteadOfGuessing() {
        if case .failure? = record([(0.1, ["cross"]), (0.2, []), (0.3, ["circle"]), (0.4, []), (1.4, [])]) {} else { XCTFail() }
        if case .failure? = record([(0.1, ["leftStickUp"]), (0.2, []), (1.2, [])]) {} else { XCTFail() }
        if case .failure? = record([(15, [])]) {} else { XCTFail() }
    }

    /// Design 13: a chosen kind is recorded as that kind, or fails saying how to press it.
    func testAChosenKindIsRecordedAsThatKind() {
        let quick: [(Double, Set<String>)] = [(0.1, ["cross"]), (0.2, []), (1.2, [])]
        XCTAssertEqual(record(quick, as: .hold), .trigger("hold:cross"))
        XCTAssertEqual(record([(0.1, ["circle", "cross"]), (0.3, ["circle"]), (0.4, []), (1.4, [])], as: .chord), .trigger("chord:cross+circle"))
        XCTAssertEqual(record([(0.1, ["l1"]), (0.3, ["l1", "up"]), (0.4, ["l1"]), (0.5, ["l1", "up"]), (0.6, []), (1.6, [])], as: .seq), .trigger("seq:l1>up,up"))
        // Design 14 fix: R1 held before □ never fires as a chord at runtime, so it is not recorded as one.
        if case .failure? = record([(0.1, ["r1"]), (0.3, ["r1", "square"]), (0.4, []), (1.4, [])], as: .chord) {} else { XCTFail("staggered chord") }
        for kind: Bindings.Gesture in [.double, .chord, .seq, .tap] {
            if case .failure? = record(quick, as: kind) {} else { XCTFail("\(kind)") }
        }
    }
}
