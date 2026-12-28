import AppKit
import CoreGraphics
import DSConfig
import XCTest
@testable import DSTesting
@testable import ds_pad

/// This system's clipboard and the CGEvents of an Agent's keys. The rest is in PickCoreTests.
final class PickKeysTests: XCTestCase {
    func testTheClipboardAdapterGivesTextNamesOtherKindsAndKeepsSecrets() {
        let board = NSPasteboard(name: NSPasteboard.Name("ds-control-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertTrue(PickClipboard.write("a\r\nb", to: board))
        XCTAssertEqual(PickClipboard.read(board), CLIPickClipboard(text: "a\nb"))
        board.clearContents()
        board.setString("s3cret", forType: .string)
        board.setData(Data(), forType: PickClipboard.concealed)
        let secret = PickClipboard.read(board)
        XCTAssertTrue(secret.concealed)
        XCTAssertNil(secret.text, "a password manager's secret is never given")
        board.clearContents()
        board.setData(Data([0]), forType: .png)
        XCTAssertEqual(PickClipboard.read(board).kinds, ["image"])
        board.clearContents()
        XCTAssertEqual(PickClipboard.read(board), CLIPickClipboard(text: nil))
        board.setString(String(repeating: "x", count: PickRegistry.maxClipboardChars + 5), forType: .string)
        let long = PickClipboard.read(board)
        XCTAssertEqual(long.text?.count, PickRegistry.maxClipboardChars)
        XCTAssertTrue(long.truncated)
    }
    func testAChordIsOneKeyWithItsModifiersAsFlagsAndTextIsTypedInChunks() {
        var posted: [CGEvent] = []
        let post = Desktop.postEvent
        let lookup = PickInput.keyCodeForCharacter
        Desktop.postEvent = { posted.append($0) }
        PickInput.keyCodeForCharacter = { $0 == "c" ? 8 : nil }
        defer { Desktop.postEvent = post; PickInput.keyCodeForCharacter = lookup }

        PickInput.chord([55, 56, 8])
        XCTAssertEqual(posted.map(\.type), [.keyDown, .keyUp])
        XCTAssertEqual(posted[0].getIntegerValueField(.keyboardEventKeycode), 8)
        XCTAssertTrue(posted[0].flags.contains([.maskCommand, .maskShift]))
        XCTAssertTrue(posted.allSatisfy { Desktop.sender(of: $0) == .agent }, "told apart from the person's keys")

        posted = []
        PickInput.chord([36])
        XCTAssertEqual(posted.first?.getIntegerValueField(.keyboardEventKeycode), 36)
        XCTAssertFalse(posted[0].flags.contains(.maskCommand))

        posted = []
        PickInput.type(String(repeating: "好", count: 45))
        XCTAssertEqual(posted.count, 6, "three chunks of at most 20 UTF-16 units, down and up")
    }
}
