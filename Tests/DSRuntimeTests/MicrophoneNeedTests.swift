import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// MIC-GATE: the reasons DS Control itself records (Sources/DSRuntime/MicrophoneNeed.swift).
final class MicrophoneNeedTests: XCTestCase {
    func testNeededWhileAnyReasonHoldsAndSaysEachChangeOnce() {
        let need = MicrophoneNeed(); var changes: [Bool] = []
        need.onChange = { changes.append($0) }
        need.set(.hold, false); XCTAssertEqual(changes, [], "nothing held, nothing to say")
        need.set(.hold, true); need.set(.memo, true); need.set(.hold, true)
        XCTAssertEqual(changes, [true]); XCTAssertTrue(need.needed)
        need.set(.hold, false); XCTAssertEqual(changes, [true], "the note still records")
        need.set(.memo, false); XCTAssertEqual(changes, [true, false]); XCTAssertFalse(need.needed)
    }

    func testAChangeFromAnotherThreadArrivesOnTheMainThread() {
        let need = MicrophoneNeed(), said = expectation(description: "said on the main thread")
        need.onChange = { on in XCTAssertTrue(Thread.isMainThread); XCTAssertTrue(on); said.fulfill() }
        Thread.detachNewThread { need.set(.workshop, true) }
        wait(for: [said], timeout: 2)
    }
}
