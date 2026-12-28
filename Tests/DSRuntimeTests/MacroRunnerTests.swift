import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// R5–R7: macros with steps, the Enter guard's selectable output, media and screenshot actions.
final class MacroRunnerTests: XCTestCase {
    private var pending: [() -> Void] = [], done: [MacroStep] = [], allowed = true
    private lazy var runner: MacroRunner = {
        let scheduler = ConnectionScheduler(now: { 0 }, schedule: { [unowned self] _, _, job in
            pending.append(job); let index = pending.count - 1
            return { [unowned self] in pending[index] = {} }
        })
        let runner = MacroRunner(scheduler: scheduler) { [unowned self] in done.append($0); return true }
        runner.allowed = { [unowned self] in allowed }
        return runner
    }()
    private func elapse() { let jobs = pending; pending = []; jobs.forEach { $0() } }
    private let steps: [MacroStep] = [.key(.init(key: Key(macCode: 8)!, modifiers: .primary)), .delay(200), .text("hello"), .open("https://example.com")]

    func testFourStepKindsRunInOrderAcrossTheDelay() {
        runner.trigger("user:看板", steps)
        XCTAssertEqual(done, [steps[0]]); XCTAssertEqual(runner.running, "user:看板")
        elapse()
        XCTAssertEqual(done, [steps[0], steps[2], steps[3]]); XCTAssertNil(runner.running)
    }

    func testPressingAgainStopsTheRestAndLockStopsAtTheNextStep() {
        runner.trigger("user:看板", steps); runner.trigger("user:看板", steps)
        elapse()
        XCTAssertEqual(done, [steps[0]]); XCTAssertNil(runner.running)
        done = []; runner.trigger("user:看板", steps); allowed = false; elapse()
        XCTAssertEqual(done, [steps[0]]); XCTAssertNil(runner.running)
    }

    func testStepsAndGuardOutputRoundTripAndAreChecked() throws {
        let body = #""macros":{"user:看板":{"steps":[{"key":{"keyCode":8,"modifiers":["command"]}},{"delay":200},{"text":"hello"},{"open":"com.apple.Safari"}]}},"returnGuard":"user:看板","base":{"home":"media_play","l2":"screenshot_area"}"#
        let value = ConfigFixture.value(body)
        XCTAssertEqual(value.sequences["user:看板"]?.count, 4); XCTAssertEqual(value.returnGuard, .user("看板"))
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly: true)), value)
        XCTAssertEqual(try Configuration.validated(value.encoded(), complete: true), value)
        XCTAssertEqual(Configuration.builtIn.returnGuard, .return)
        XCTAssertNotNil(value.keyPlan(.screenshot_area)); XCTAssertEqual(Configuration.Action.media_play.media, .media_play)
        for bad in [#""macros":{"user:x":{"steps":[{"delay":9}]}}"#,                                   // delay too short
                    #""macros":{"user:x":{"steps":[{"text":"a","delay":10}]}}"#,                       // two kinds in one step
                    #""returnGuard":"mouse_left""#, #""returnGuard":"user:none""#] {
            XCTAssertThrowsError(try Configuration.validated(Data(("{\"schemaVersion\":1," + bad + "}").utf8)), bad)
        }
        let long = Array(repeating: #"{"delay":10000}"#, count: 7).joined(separator: ",")
        XCTAssertThrowsError(try Configuration.validated(Data(#"{"schemaVersion":1,"macros":{"user:x":{"steps":[\#(long)]}}}"#.utf8)))
    }

    /// Design 14: the test button learns which step failed, or that all ran.
    func testATestRunReportsTheFailedStep() {
        var result: [Int?] = []
        runner.trigger("test", steps) { result.append($0) }; elapse()
        XCTAssertEqual(result, [nil])
        allowed = false; runner.trigger("test", steps) { result.append($0) }
        XCTAssertEqual(result, [nil, 0])
    }

    /// Design 14: a deleted macro waits in the trash with its steps; a page macro becomes the steps its test runs.
    func testTrashedMacrosRoundTripAndTestStepsComeFromThePagesMacro() throws {
        let value = ConfigFixture.value(#""trash":{"macros.user:a":{"macro":{"steps":[{"text":"hi"}]}},"macros.user:b":{"macro":{"keyCodes":[49],"mode":"hold"}}}"#)
        XCTAssertEqual(value.trash["macros.user:a"]?.steps, [.text("hi")])
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly: true)), value)
        XCTAssertEqual(try Configuration.testSteps(["keyCodes": [49], "mode": "hold"]), [.key(.init(chord: [Key(macCode: 49)!], mode: .tap))])
        XCTAssertEqual(try Configuration.testSteps(["steps": [["open": "www.example.com"]]]), [.open("www.example.com")])
        XCTAssertThrowsError(try Configuration.testSteps(["steps": [["delay": 9]]]))
    }
}
