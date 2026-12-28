// Where a real scroll bar is, read through UI Automation (the stick's "scrolled to the end"). DS_SCROLL_WINDOW=1: shows a
// small window of its own for a moment, on a session that is not locked; it takes neither the keyboard nor the pointer.
import Foundation
import PlatformWindows
import WinSDK
import XCTest

final class WindowsScrolledTests: XCTestCase {
    func testAScrollBarSaysWhereItIs() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_SCROLL_WINDOW"] == "1", "shows a window")
        let style = DWORD(WS_POPUP) | DWORD(WS_VISIBLE) | DWORD(WS_VSCROLL) | DWORD(ES_MULTILINE) | DWORD(ES_AUTOVSCROLL)
        let window = "EDIT".withCString(encodedAs: UTF16.self) {
            CreateWindowExW(DWORD(WS_EX_TOPMOST) | DWORD(WS_EX_NOACTIVATE) | DWORD(WS_EX_TOOLWINDOW), $0, nil, style, 200, 200, 240, 120, nil, nil, nil, nil)
        }
        let edit = try XCTUnwrap(window); defer { DestroyWindow(edit) }
        func scroll(to position: Int32) {
            var info = SCROLLINFO()
            info.cbSize = UINT(MemoryLayout<SCROLLINFO>.size); info.fMask = 0x7           // range, page and position
            info.nMax = 199; info.nPage = 10; info.nPos = position
            SetScrollInfo(edit, SB_VERT, &info, true)
        }
        scroll(to: 0)
        let thread = WindowsTreeThread(name: "test.scroll"), tree = WindowsTree(thread: thread)
        thread.async { tree.setDefaultTimeout(0.25) }
        /// The window answers from this thread, so it goes on taking messages meanwhile.
        func read() -> Double? {
            nonisolated(unsafe) var answer: Double?, done = false, began = Date()
            thread.async { began = Date(); answer = tree.scrolled(at: CGPoint(x: 260, y: 250), vertical: true); done = true }
            var message = MSG()
            let end = Date().addingTimeInterval(3)
            while !done, Date() < end { while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) { TranslateMessage(&message); DispatchMessageW(&message) }; Sleep(1) }
            print("scrolled: \(answer.map { "\($0)" } ?? "nil") in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return answer
        }
        XCTAssertEqual(try XCTUnwrap(read()), 0, accuracy: 0.01)
        scroll(to: 190)
        XCTAssertEqual(try XCTUnwrap(read()), 1, accuracy: 0.01)
        scroll(to: 95)
        XCTAssertEqual(try XCTUnwrap(read()), 0.5, accuracy: 0.01)
    }
}
