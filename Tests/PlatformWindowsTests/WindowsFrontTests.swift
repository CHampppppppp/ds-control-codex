@testable import PlatformWindows
import WinSDK
import XCTest

/// The loadout was under a program that filled the screen (2026-12-27). On a desktop of its own, which nobody sees.
final class WindowsFrontTests: XCTestCase {
    func testAWindowGoesBackOverWhatFillsTheScreen() throws {
        var said: [String] = []
        let done = DispatchSemaphore(value: 0)
        Thread { said = Self.measure(); done.signal() }.start()
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        if said == ["no desktop"] { throw XCTSkip("no desktop of its own here") }
        XCTAssertEqual(said, ["alone no", "ordinary full screen no", "topmost full screen yes", "raised no", "again yes", "raised no",
                              "a menu no", "another overlay no", "our own no", "hidden no"])
    }

    private static func measure() -> [String] {
        let access = DWORD(DESKTOP_CREATEWINDOW | DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS | DESKTOP_ENUMERATE)
        guard let desktop = CreateDesktopW(wide("ds-control-test-\(GetCurrentProcessId())"), nil, nil, 0, access, nil) else { return ["no desktop"] }
        defer { CloseDesktop(desktop) }
        guard SetThreadDesktop(desktop), let ours = WindowsOverlay.window(300, 300) else { return ["no desktop"] }
        let width = GetSystemMetrics(SM_CXSCREEN), height = GetSystemMetrics(SM_CYSCREEN)
        var made: [HWND] = [ours], said: [String] = []
        func other(_ style: Int32, _ width: Int32, _ height: Int32) -> HWND? {
            let window = CreateWindowExW(DWORD(style), wide("STATIC"), wide(""), DWORD(bitPattern: Int32(bitPattern: 0x9000_0000)), 0, 0, width, height, nil, nil, nil, nil)
            if let window { made.append(window) }
            return window
        }
        func top(_ window: HWND?) { SetWindowPos(window, HWND(bitPattern: -1), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)) }
        // 0: every window counts as another program's.
        func say(_ what: String, own: DWORD = 0) { said.append(what + (WindowsFront.covered(ours, own: own) ? " yes" : " no")) }
        WindowsFront.lift(ours, showing: true); say("alone")
        _ = other(0, width, height); say("ordinary full screen")
        let full = other(WS_EX_TOPMOST, width, height); say("topmost full screen")
        WindowsFront.lift(ours, showing: false); say("raised")
        top(full); say("again")
        WindowsFront.lift(ours, showing: false); say("raised")
        _ = other(WS_EX_TOPMOST, 200, 200); say("a menu")
        _ = other(WS_EX_TOPMOST | WS_EX_LAYERED | WS_EX_TRANSPARENT, width, height); say("another overlay")
        top(full); say("our own", own: GetCurrentProcessId())
        ShowWindow(ours, SW_HIDE); say("hidden")
        made.forEach { DestroyWindow($0) }
        return said
    }
}
