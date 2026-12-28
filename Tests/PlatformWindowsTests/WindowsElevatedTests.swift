import CElevated
import Foundation
@testable import PlatformWindows
import WinSDK
import XCTest

/// XP-314: the helper for administrators' windows, and what DS Control sends it. The helper here is the real program,
/// started from a folder of the test's own without administrator rights: it answers, and no administrator's window is
/// in front, so it sends nothing.
final class WindowsElevatedTests: XCTestCase {
    func testEveryEventIsCheckedBeforeAnythingIsSent() {
        XCTAssertEqual(MemoryLayout<dse_event>.size, 12)
        let good: [RawInput] = [.key(scan: 0x1D, down: true), .key(scan: 0xE05B, down: false), .unit(0x4E2D, down: true),
                                .move(x: 0, y: 65535), .button(.middle, down: true), .wheel(-120, horizontal: true)]
        XCTAssertEqual(dse_valid(good.map(ElevatedLink.event), Int32(good.count)), 1)
        for bad in [dse_event(kind: 1, down: 1, code: 0xE100, a: 0, b: 0), dse_event(kind: 1, down: 2, code: 0x1D, a: 0, b: 0),
                    dse_event(kind: 3, down: 0, code: 0, a: 65536, b: 0), dse_event(kind: 4, down: 1, code: 3, a: 0, b: 0),
                    dse_event(kind: 5, down: 0, code: 0, a: 0, b: 0), dse_event(kind: 6, down: 0, code: 1, a: 0, b: 0)] {
            XCTAssertEqual(dse_valid([bad], 1), 0, "\(bad)")
        }
        let many = [dse_event](repeating: ElevatedLink.event(.key(scan: 0x1E, down: false)), count: Int(DSE_MAX_EVENTS) + 1)
        XCTAssertEqual(dse_valid(many, Int32(many.count)), 0)
    }

    func testTheHelperServesOnlyItsAppAndOnlyAnAdministratorsWindow() throws {
        var name = [UInt16](repeating: 0, count: 256)
        XCTAssertEqual(dse_pipe_name(&name, 256), 0)
        let pipeName = name
        if WaitNamedPipeW(pipeName, 1) || GetLastError() != DWORD(ERROR_FILE_NOT_FOUND) { throw XCTSkip("the helper is running here") }
        let built = Bundle(for: Self.self).bundleURL
        let program = [built.deletingLastPathComponent(), built].map { $0.appendingPathComponent("ds-control-elevated.exe") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        let helper = try XCTUnwrap(program, "swift build first")
        var own = [UInt16](repeating: 0, count: Int(MAX_PATH))
        let length = GetModuleFileNameW(nil, &own, DWORD(own.count))
        let me = String(decoding: own.prefix(Int(length)), as: UTF16.self)

        func run(allowing allowed: String, _ body: (HANDLE) throws -> Void) throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dse-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.copyItem(at: helper, to: folder.appendingPathComponent("ds-control-elevated.exe"))
            try Data(allowed.utf8).write(to: folder.appendingPathComponent("allowed.txt"))
            let process = Process()
            process.executableURL = folder.appendingPathComponent("ds-control-elevated.exe")
            try process.run()
            defer { process.terminate(); process.waitUntilExit() }
            let deadline = Date().addingTimeInterval(5)
            while !WaitNamedPipeW(pipeName, 50), Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            let pipe = CreateFileW(pipeName, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING), 0, nil)
            XCTAssertNotEqual(pipe, INVALID_HANDLE_VALUE, "the helper's pipe")
            guard let pipe, pipe != INVALID_HANDLE_VALUE else { return }
            defer { CloseHandle(pipe) }
            // A program the helper does not serve may already be cut off here.
            var mode = DWORD(PIPE_READMODE_MESSAGE)
            let set = SetNamedPipeHandleState(pipe, &mode, nil, nil)
            if allowed == me { XCTAssertTrue(set) }
            try body(pipe)
        }
        func ask(_ pipe: HANDLE, _ events: [dse_event]) -> Int? {
            var answer: UInt8 = 0, read: DWORD = 0, events = events
            let sent = TransactNamedPipe(pipe, &events, DWORD(events.count * 12), &answer, 1, &read, nil)
            return sent && read == 1 ? Int(answer) : nil
        }
        // F24 let go, which nobody holds: nothing happens even if it were sent.
        let still = ElevatedLink.event(.key(scan: 0x76, down: false))

        try run(allowing: me) { pipe in
            if let window = GetForegroundWindow() {
                var process: DWORD = 0
                GetWindowThreadProcessId(window, &process)
                if dse_integrity(process) >= 0x3000 { throw XCTSkip("an administrator's window is in front") }
            }
            XCTAssertEqual(ask(pipe, [still]), Int(DSE_NOT_IN_FRONT), "no administrator's window in front: nothing is sent")
            XCTAssertEqual(ask(pipe, [dse_event(kind: 9, down: 0, code: 0, a: 0, b: 0)]), Int(DSE_REFUSED))
        }
        try run(allowing: #"C:\Somewhere\Else\DS Control.exe"#) { pipe in
            XCTAssertNil(ask(pipe, [still]), "another program is not served")
        }
    }
}
