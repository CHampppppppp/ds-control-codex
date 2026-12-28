// Starting with the session and starting again (XP-208), under a key of the user's that nothing else reads.
import PAL
import WinSDK
import XCTest
@testable import PlatformWindows

final class WindowsStartTests: XCTestCase {
    func testTheLoginItemIsThisProgramsAndTheUsersNoCounts() {
        let root = "Software\\DS Control Tests\\\(GetCurrentProcessId())\\"
        defer { RegDeleteTreeW(HKEY_CURRENT_USER, wide("Software\\DS Control Tests")) }
        let item = WindowsLoginItem(program: "C:\\A b\\DS Control.exe", root: root)
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(item.set(true), .on)
        XCTAssertEqual(WindowsLoginItem(program: "D:\\old\\DS Control.exe", root: root).state, .off, "another copy's entry")
        for (first, state) in [(UInt8(3), LoginItemState.offBySystem), (2, .on)] {
            let bytes = [first] + [UInt8](repeating: 0, count: 11)
            RegSetKeyValueW(HKEY_CURRENT_USER, wide(root + WindowsLoginItem.approved), wide("DS Control"), DWORD(REG_BINARY), bytes, 12)
            XCTAssertEqual(item.state, state)
        }
        XCTAssertEqual(item.set(false), .off)
    }

    func testStartingAgainKeepsTheArgumentsAndWaitsForTheRightProcess() {
        XCTAssertEqual(WindowsRelaunch.without(["--config", "a", "--after", "12", "--ui", "b"]), ["--config", "a", "--ui", "b"])
        for argument in ["plain", "with space", "C:\\end\\", "a\"b", "\\\"", ""] {
            var count: Int32 = 0
            let read = CommandLineToArgvW(wide("x " + WindowsRelaunch.quoted(argument)), &count)!
            defer { LocalFree(read) }
            XCTAssertEqual(count, 2); XCTAssertEqual(String(decodingCString: read[1]!, as: UTF16.self), argument)
        }
        XCTAssertTrue(WindowsRelaunch.waitForPrevious(["x"]))
        XCTAssertTrue(WindowsRelaunch.waitForPrevious(["x", "--after", "3"]), "no such process: it has ended")
    }
}
