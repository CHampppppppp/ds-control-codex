import DSBase
import DSConfig
@testable import WindowsDesk
import XCTest

final class DoubaoKeysTests: XCTestCase {
    private func read(_ voice: String) -> DoubaoKeys { DoubaoKeys(Data(#"{"voice":{\#(voice)}}"#.utf8)) }
    private func names(_ keys: [Key]) -> [String] { keys.map(\.name) }

    func testItsKeysAreReadAndWhatCannotBeReadIsAsANewOneHasIt() {
        let changed = read(#""enableVoiceShortcut":false,"enableGlobalVoiceShortcut":false,"voiceLongPressShortcut":{"keyCode":0,"modifierFlags":1025},"voiceShortcut":{"keyCode":32,"modifierFlags":16650}"#)
        XCTAssertEqual(names(changed.hold), ["AltLeft"]); XCTAssertEqual(names(changed.toggle), ["ControlLeft", "SystemLeft", "Space"])
        XCTAssertFalse(changed.enabled); XCTAssertEqual(changed.everywhere, false)
        XCTAssertEqual(read(#""voiceLongPressShortcut":{"keyCode":0,"modifierFlags":0}"#).hold, [])
        XCTAssertEqual(names(read(#""voiceShortcut":null,"voiceShortcutMode":"left_ctrl_win""#).toggle), ["ControlLeft", "SystemLeft"])
        for unread in [DoubaoKeys(Data("no".utf8)), DoubaoKeys(Data("{}".utf8)), read(#""voiceLongPressShortcut":{"keyCode":0,"modifierFlags":1},"voiceShortcut":7"#)] {
            XCTAssertEqual(names(unread.hold), ["AltRight"]); XCTAssertEqual(names(unread.toggle), ["AltRight", "Space"]); XCTAssertTrue(unread.enabled)
        }
    }

    func testWhatStopsItIsSaidAndKeysForAnotherProgramGoOut() {
        let theirs = DoubaoKeys().hold
        func before(_ own: [Key]?, _ doubao: [Key]? = nil, enabled: Bool = true, driver: Bool = true, keyboard: Bool = true) -> DoubaoHelp? {
            .before(own: own, doubao: doubao ?? theirs, enabled: enabled, driver: driver, keyboard: keyboard)
        }
        XCTAssertNil(before(nil))
        XCTAssertEqual(before(nil, enabled: false), .off); XCTAssertEqual(before(nil, []), .off)
        XCTAssertEqual(before(nil, driver: false, keyboard: false), .noDriver); XCTAssertEqual(before(nil, keyboard: false), .noKeyboard)
        XCTAssertEqual(before(theirs, driver: false, keyboard: false), .noDriver, "chosen here, and still Doubao's")
        XCTAssertNil(before([.shiftLeft], enabled: false, driver: false, keyboard: false))
        L10n.using("zh-Hans") { XCTAssertTrue(DoubaoHelp.noDriver.text(DoubaoKeys().toggle).text.contains("右 Alt+空格")) }
    }
}
