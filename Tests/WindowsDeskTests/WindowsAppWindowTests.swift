// The main window's real window and page, without the application: the Windows half of ds-padTests' AppWindowLiveTests.
import DSAudio
import DSBase
import DSConfig
@testable import DSRuntime
import Foundation
import PlatformWindows
@testable import WindowsDesk
import WinSDK
import XCTest

final class WindowsAppWindowTests: XCTestCase {
    /// It comes to the front for some seconds (`DS_APP_WINDOW=1`): opened, closed and opened again, in another language, loaded
    /// again, F5, and after its page's process, then the whole browser's, has ended. Its browser keeps its files in a folder of
    /// its own, and only the processes that name this folder are ended.
    func testTheRealPageStartsAndStartsAgain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_APP_WINDOW"] == "1", "DS_APP_WINDOW=1")
        continueAfterFailure = false
        let mark = "ds-app-window-" + UUID().uuidString, folder = FileManager.default.temporaryDirectory.appendingPathComponent(mark)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = WindowsEngineLoop(); AppEngine.loop = engine; AppEngine.clock = WindowsEngineClock()
        XCTAssertTrue(engine.start())
        defer { engine.stop() }
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        func onEngine<T>(_ work: @escaping () -> T) -> T {
            var value: T?
            let done = DispatchSemaphore(value: 0)
            engine.post { value = work(); done.signal() }
            done.wait()
            return value!
        }
        func wait(_ what: String, _ until: @escaping () -> Bool) {
            let end = Date().addingTimeInterval(20)
            while !onEngine(until), Date() < end { Thread.sleep(forTimeInterval: 0.03) }
            XCTAssertTrue(onEngine(until), what)
        }
        // On the engine.
        var heard = 0, said: [String] = [], seen: [Bool] = [], generation = 0, active = false, again: () -> Void = {}
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let (frame, page) = onEngine {
            let frame = WindowsAppWindow(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")), name: mark)
            let page = AppWindowPage(frame, name: "DS Control Wireless", callbacks: .init(message: { _, _, _ in heard += 1 }, visibility: { seen.append($0) },
                failed: { said.append("failed") }, terminated: { said.append("terminated"); again() }, retry: { said.append("retry"); again() }, stale: {}))
            again = { generation += 1; active = false; page.load(); page.messaging(true); page.activity(true, generation: generation) { active = $0 } }
            return (frame, page)
        }
        defer { onEngine { frame.close() } }
        func told(_ name: String) -> [String: Any] {
            var answer: [String: Any]?
            onEngine {
                frame.run("({number: window.__dsControlPageID, lock: window.__dsControlLanguage.lock, at: window.__dsControlLanguage.at, name: window.__dsControlName, low: typeof window.__dsControlPower.low, lights: document.documentElement.style.getPropertyValue('--buttons-start'), drawn: document.body.innerText.length > 0})", []) {
                    answer = $0.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
                }
            }
            wait("an answer: " + name) { answer != nil }
            print("APP_WINDOW", name, answer ?? [:], onEngine { said })
            XCTAssertEqual(answer?["drawn"] as? Bool, true, name)
            return answer ?? [:]
        }
        func end(_ type: String) throws {
            let shell = Process(), out = Pipe()
            shell.executableURL = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
            shell.arguments = ["-NoProfile", "-Command", "Get-CimInstance Win32_Process -Filter \"Name='msedgewebview2.exe'\" | Where-Object { $_.CommandLine -like '*\(mark)*' -and \(type) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; $_.ProcessId }"]
            shell.standardOutput = out
            try shell.run()
            let ended = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            shell.waitUntilExit()
            XCTAssertFalse(ended.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "no process of this window: " + type)
        }

        onEngine { page.show(); again() }
        wait("the first page") { active && heard > 0 }
        let first = told("first")
        XCTAssertEqual(first["name"] as? String, "DS Control Wireless"); XCTAssertEqual(first["low"] as? String, "boolean"); XCTAssertEqual(first["lights"] as? String, "\(WindowsPageWindow.buttons)px")

        var window: HWND?
        let asked = DispatchSemaphore(value: 0)
        desk.post { window = frame.handle; asked.signal() }
        asked.wait()

        // Battery saver: the page is told a wrong state, and Windows' notice, sent to this window alone, puts it right.
        func power(_ expression: String) -> Bool {
            var answer: Bool?
            onEngine { frame.run("({low: \(expression)})", []) { answer = $0.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Bool] }?["low"] ?? false } }
            wait("an answer: " + expression) { answer != nil }
            return answer!
        }
        let saves = onEngine { frame.savesPower }, asWindowsSays = "(document.documentElement.dataset.degrade?.split(' ').includes('lowPower') ?? false) === \(saves)"
        XCTAssertTrue(power(asWindowsSays), "as it started")
        XCTAssertFalse(power("(window.__dsControlPower.set(\(!saves)), \(asWindowsSays))"))
        SendMessageW(try XCTUnwrap(window), UINT(WM_POWERBROADCAST), WPARAM(PBT_POWERSETTINGCHANGE), 0)
        XCTAssertTrue(power(asWindowsSays), "after the notice")

        // Closed is hidden: the same page is there when it opens again.
        PostMessageW(try XCTUnwrap(window), UINT(WM_CLOSE), 0, 0)
        wait("closed") { seen.last == false && !IsWindowVisible(window) }
        onEngine { page.show() }
        wait("open again") { seen.last == true && IsWindowVisible(window) }
        XCTAssertEqual(told("closed and opened")["number"] as? String, first["number"] as? String)

        onEngine { heard = 0; frame.run("location.assign('dscontrol://app/index.html?language=en&at=settings/general')", []) { _ in } }
        wait("the page in another language") { said == ["retry"] && active && heard > 0 }
        let second = told("language")
        XCTAssertEqual(second["lock"] as? String, "en"); XCTAssertEqual(second["at"] as? String, "settings/general"); XCTAssertNotEqual(second["number"] as? String, first["number"] as? String)

        onEngine { frame.run("location.reload()", []) { _ in } }
        wait("the page again") { said == ["retry", "retry"] && active }
        let third = told("reload")
        XCTAssertEqual(third["lock"] as? String, "en"); XCTAssertNil(third["at"] as? String)

        // The browser's own keys are off, so F5 leaves the page as it is. Only pressed into this window.
        if onEngine({ page.inFront }) {
            for flags in [DWORD(0), DWORD(KEYEVENTF_KEYUP)] {
                var key = INPUT()
                key.type = DWORD(INPUT_KEYBOARD); key.ki.wVk = WORD(VK_F5); key.ki.dwFlags = flags
                SendInput(1, &key, Int32(MemoryLayout<INPUT>.size))
            }
            Thread.sleep(forTimeInterval: 1)
            wait("active after F5") { active }
            _ = told("F5")
        } else { print("APP_WINDOW F5 not pressed: another window is in front") }

        let before = onEngine { said.count }
        try end("$_.CommandLine -like '*--type=renderer*'")
        wait("the page after its process ended") { said.count == before + 1 && said.last == "terminated" && active }
        _ = told("renderer ended")
        try end("$_.CommandLine -notlike '*--type=*'")
        wait("the page after the browser ended") { said.count > before + 1 && active }
        _ = told("browser ended")

        onEngine { page.fail(); page.messaging(false) }
        Thread.sleep(forTimeInterval: 1)
    }

    /// The menu says when the log cannot be kept: from the start, and when it stops on the way.
    func testTheMenuSaysWhenTheLogCannotBeWritten() throws {
        AppEngine.clock = WindowsEngineClock()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-log-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A file stands where the folder should be.
        let taken = folder.appendingPathComponent("Logs")
        try Data([1]).write(to: taken)
        let run = WindowsRun(logs: taken)
        XCTAssertEqual(run.notices, [])
        run.begin(changed: {})                       // it cannot begin: what is printed stays where it goes
        XCTAssertEqual(run.notices, [AppLogRecorder.unwritable])
        // Another program holds the full log's older part, so that no new one can be begun.
        let root = folder.appendingPathComponent("Other"), told = expectation(description: "changed")
        let recorder = try AppLogRecorder(root: root, limit: 60, copies: 2, changed: { told.fulfill() })
        let older = root.appendingPathComponent("runtime.log.1")
        try Data([1]).write(to: older)
        let held = older.path.withCString(encodedAs: UTF16.self) { CreateFileW($0, DWORD(GENERIC_READ), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
        XCTAssertNotEqual(held, INVALID_HANDLE_VALUE)
        defer { CloseHandle(held) }
        XCTAssertNil(recorder.problem)
        for _ in 0..<3 { recorder.record(try XCTUnwrap(AppLogEvent.allCases.first)) }
        wait(for: [told], timeout: 5)
        XCTAssertEqual(recorder.problem, AppLogRecorder.unwritable)
    }
}
