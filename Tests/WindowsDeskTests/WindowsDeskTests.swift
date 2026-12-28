// The composition on Windows: the controller's reports go in at the bottom, and what comes out is what is sent.
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PALTesting
import CWinShim
import PlatformWindows
@testable import WindowsDesk
import WinSDK
import XCTest

final class WindowsDeskTests: XCTestCase {
    func testWhatIsOpened() {
        XCTAssertEqual(WindowsDesk.item("win:exe:chrome.exe"), "exe:chrome.exe")
        XCTAssertNil(WindowsDesk.item("mac:com.apple.finder")); XCTAssertNil(WindowsDesk.item("com.apple.finder"))
        XCTAssertEqual(WindowsDesk.item("https://example.com/a"), "https://example.com/a")
        XCTAssertEqual(WindowsDesk.item(#"C:\x\a.txt"#), #"C:\x\a.txt"#)
        XCTAssertNil(WindowsDesk.item("/Applications"))
        XCTAssertEqual(["chrome.exe", "explorer.exe", "github.com"].map(WindowsDesk.item), ["exe:chrome.exe", "exe:explorer.exe", "https://github.com"])
    }

    func testTheAppInFrontIsFoundUnderAnyOfItsNames() {
        var configuration = Configuration.builtIn
        configuration.handBack = ["win:exe:game.exe": true, "win:path:c:\\tool.exe": false]
        func app(_ names: [String]) -> RunningApp { RunningApp(id: names[0], processID: 4, name: "x", names: names) }
        XCTAssertEqual(ConfiguredForeground.named(app(["path:D:\\Game.exe", "exe:Game.exe"]), in: configuration).id, "win:exe:game.exe")
        XCTAssertEqual(ConfiguredForeground.named(app(["path:C:\\Tool.exe", "exe:Tool.exe"]), in: configuration).id, "win:path:c:\\tool.exe")
        XCTAssertEqual(ConfiguredForeground.named(app(["aumid:A!B"]), in: configuration).id, "win:aumid:A!B")
        let steam = ConfiguredForeground.details(app([#"path:D:\SteamLibrary\steamapps\common\X\x.exe"#, "exe:x.exe"]))
        XCTAssertTrue(HandBack.looksLikeGame(steam, rules: Configuration.builtIn.handBackRules))
        XCTAssertFalse(HandBack.looksLikeGame(ConfiguredForeground.details(app([#"path:C:\Windows\explorer.exe"#])), rules: Configuration.builtIn.handBackRules))
    }

    /// The controller, on either link, lying still: its light is written, and what the coils play is felt by its own motion
    /// sensor. DSC_CONTROLLER=1. Nothing is sent to the desktop.
    func testTheRealControllerLightsUpAndShakes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSC_CONTROLLER"] == "1", "needs the controller")
        let engine = WindowsEngineLoop(), clock = WindowsEngineClock()
        AppEngine.loop = engine; AppEngine.clock = clock
        XCTAssertTrue(engine.start())
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var interface: WindowsInterface!, desk: WindowsDesk!, samples: [Double] = [], log: [String] = []
        let injector = FakeInjector()
        Thread {
            interface = WindowsInterface()
            let apps = WindowsApps(interface: interface, engine: engine)
            engine.post {
                desk = WindowsDesk(engine: engine, clock: clock, hid: HIDConnection(system: .live()), injector: injector, screens: FakeScreens(),
                                   session: FakeSession(), apps: apps, configuration: .builtIn, notice: { log.append($0) })
                desk.connection.onFrame = { frame, _ in
                    let a = frame.state.accel
                    samples.append((Double(a.x) * Double(a.x) + Double(a.y) * Double(a.y) + Double(a.z) * Double(a.z)).squareRoot())
                }
                desk.start(); ready.signal()
            }
            interface.run()
        }.start()
        ready.wait()
        func onEngine<T>(_ work: @escaping () -> T) -> T {
            nonisolated(unsafe) var answer: T!
            let done = DispatchSemaphore(value: 0)
            engine.post { answer = work(); done.signal() }
            done.wait()
            return answer
        }
        /// How much the acceleration moves, as a share of gravity.
        func shake(_ seconds: Double) -> (Double, Int) {
            onEngine { samples = [] }
            Thread.sleep(forTimeInterval: seconds)
            let taken = onEngine { samples }
            let mean = taken.reduce(0, +) / Double(max(1, taken.count))
            return ((taken.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(1, taken.count))).squareRoot() / mean, taken.count)
        }
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(onEngine { desk.connection.connectionState }, "connected", "\(log)")
        let usb = onEngine { desk.connection.device?.transport == .usb }
        if usb { XCTAssertTrue(VoiceCoilHaptics.shared.outputRunning) }
        let still = shake(0.6)
        XCTAssertTrue(onEngine { HapticEvents.shared.emit("self-test") })
        let shaken = shake(0.6)
        XCTAssertEqual(onEngine { desk.output.setLightbar(r: 0, g: 40, b: 80) }, HIDCode.success)
        print("shake over \(usb ? "USB" : "Bluetooth"): still \(still), playing \(shaken)")
        XCTAssertGreaterThan(shaken.0, still.0 * 3)
        let began = Date()
        onEngine { desk.pad.connection.stop(); desk.stop() }
        print("stop: \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        interface.quit(); _ = engine.stop()
    }

    /// How evenly speech leaves over Bluetooth, with the controller's own reports coming in and an engine held up now and then
    /// (DSC_CONTROLLER=1). What is sent is silence.
    func testSpeechLeavesEvenlyOverBluetooth() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSC_CONTROLLER"] == "1", "needs the controller")
        let engine = WindowsEngineLoop(), clock = WindowsEngineClock()
        AppEngine.loop = engine; AppEngine.clock = clock
        XCTAssertTrue(engine.start())
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var interface: WindowsInterface!, desk: WindowsDesk!, hid: HIDConnection!, pulls: [Double] = [], reports = 0
        Thread {
            interface = WindowsInterface()
            let apps = WindowsApps(interface: interface, engine: engine)
            engine.post {
                hid = HIDConnection(system: .live())
                desk = WindowsDesk(engine: engine, clock: clock, hid: hid, injector: FakeInjector(), screens: FakeScreens(),
                                   session: FakeSession(), apps: apps, configuration: .builtIn, notice: { _ in })
                desk.connection.onFrame = { _, _ in reports += 1 }
                desk.start(); ready.signal()
            }
            interface.run()
        }.start()
        ready.wait()
        func onEngine<T>(_ work: @escaping () -> T) -> T {
            nonisolated(unsafe) var answer: T!
            let done = DispatchSemaphore(value: 0)
            engine.post { answer = work(); done.signal() }
            done.wait()
            return answer
        }
        defer { onEngine { desk.pad.connection.stop(); desk.stop() }; interface.quit(); _ = engine.stop() }
        Thread.sleep(forTimeInterval: 2)
        try XCTSkipUnless(onEngine { desk.connection.device?.transport == .bluetooth }, "on Bluetooth")
        let silence = [UInt8]([0xF8, 0xFF, 0xFE] + [UInt8](repeating: 0, count: 28))
        for held in [0.0, 0.015, 0.035] {
            onEngine { pulls = []; reports = 0; hid.streamSpeaker { pulls.append(clock.now); return silence + silence } }
            for _ in 0..<20 {
                Thread.sleep(forTimeInterval: 0.25)
                if held > 0 { engine.post { Thread.sleep(forTimeInterval: held) } }
            }
            let (times, count) = onEngine { hid.streamSpeaker(nil); return (pulls, reports) }
            let gaps = zip(times.dropFirst(), times).map { ($0 - $1) * 1000 }.sorted(), length = times.last! - times.first!
            let owed = Int((length / (2 * BluetoothReport.coilInterval)).rounded()) + 1
            // How far behind the controller gets: each report is 21.33 ms of speech.
            let behind = times.enumerated().map { ($1 - times[0] - Double($0) * 2 * BluetoothReport.coilInterval) * 1000 }
            print("SPEECH engine held \(Int(held * 1000)) ms: \(times.count) of \(owed) reports, gap p50 \(gaps[gaps.count / 2]) max \(gaps.last!), behind at most \(behind.max()!) ms, at the end \(behind.last!) ms, \(count) input reports")
        }
    }

    /// The whole program with a made-up controller: moves the real pointer, opens the real switcher and a window of its
    /// own. DSC_DESKTOP=1, on a machine nobody is using.
    func testAControllerDrivesThisDesktop() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSC_DESKTOP"] == "1", "acts on the desktop")
        let engine = WindowsEngineLoop(), clock = WindowsEngineClock(), pads = FakeHID()
        AppEngine.loop = engine; AppEngine.clock = clock
        XCTAssertTrue(engine.start())
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var interface: WindowsInterface!, desk: WindowsDesk!, apps: WindowsApps!, session: WindowsSession!, injector: WindowsInjector!
        Thread {
            interface = WindowsInterface()
            let screens = WindowsScreens(interface: interface, engine: engine)
            session = WindowsSession(interface: interface, engine: engine)
            apps = WindowsApps(interface: interface, engine: engine)
            injector = WindowsInjector(engine: engine, screens: screens, session: session, watch: nil)
            engine.post {
                desk = WindowsDesk(engine: engine, clock: clock, hid: HIDConnection(system: HIDSystem(pads)), injector: injector, screens: screens,
                                   session: session, apps: apps, configuration: .builtIn)
                desk.start(); ready.signal()
            }
            interface.run()
        }.start()
        ready.wait()
        func onEngine<T>(_ work: @escaping () -> T) -> T {
            nonisolated(unsafe) var answer: T!
            let done = DispatchSemaphore(value: 0)
            engine.post { answer = work(); done.signal() }
            done.wait()
            return answer
        }
        defer {
            onEngine { desk.pad.connection.stop(); desk.stop(); injector.releaseAll() }
            interface.quit(); _ = engine.stop()
        }
        try XCTSkipUnless(session.isActive, "locked")

        /// A USB report every 4 ms for so long. Bytes: 1-4 sticks, 5-6 triggers, 8 directions and face buttons, 9 shoulders, 10 the rest.
        func hold(_ milliseconds: Int, _ set: [Int: UInt8] = [:]) {
            for _ in 0..<max(1, milliseconds / 4) {
                onEngine {
                    var bytes = [UInt8](repeating: 0, count: 64)
                    bytes[0] = 1; for axis in 1...4 { bytes[axis] = 128 }
                    bytes[8] = 8; bytes[33] = 0x80; bytes[37] = 0x80
                    for (index, value) in set { bytes[index] = value }
                    pads.deliver(1, HIDInputReport(reportID: 1, bytes: bytes, transport: .usb))
                }
                Sleep(4)
            }
        }
        func pointer() -> CGPoint { onEngine { injector.pointerLocation } }
        _ = onEngine { pads.attach(id: 1) }
        hold(100)
        XCTAssertEqual(onEngine { desk.connection.connectionState }, "connected")

        let start = pointer(), front = apps.current
        // The stick that moves the pointer, by trying both: right for a while, then back.
        hold(400, [1: 255]); let left = pointer().x - start.x; hold(60)
        hold(400, [3: 255]); let right = pointer().x - start.x - left; hold(60)
        print("pointer: left stick \(Int(left)) px, right stick \(Int(right)) px in 0.4 s")
        XCTAssertGreaterThan(max(abs(left), abs(right)), 50)

        // A window of this test's own, which writes down what arrives.
        let window = try XCTUnwrap(ListeningWindow.open())
        defer { window.close() }
        XCTAssertTrue(apps.activate(RunningApp(id: "", processID: Int32(GetCurrentProcessId()), name: "")))
        try onEngine { Result { try injector.submit([.warp(to: window.center)]) } }.get()
        hold(100)
        window.clear()
        hold(60, [8: 0x28]); hold(60)              // cross: a click
        hold(60, [8: 0]); hold(60)                 // up
        hold(60, [8: 0x18]); hold(60)              // square
        hold(60, [8: 0x88]); hold(60)              // triangle
        hold(200, [4: 0]); hold(200)               // the right stick up: scrolls
        let heard = window.heard
        print("heard: \(heard.prefix(24))")
        XCTAssertTrue(heard.contains("left down") && heard.contains("left up"))
        XCTAssertTrue(heard.contains("key \(VK_UP) down") && heard.contains("key \(VK_UP) up"))
        XCTAssertTrue(heard.contains { $0.hasPrefix("wheel") })

        // R1 held opens the system's switcher, letting go takes the choice.
        hold(700, [9: 2])
        XCTAssertLessThan(GetAsyncKeyState(VK_MENU), 0, "Alt is held")
        XCTAssertEqual(apps.current?.processID, Int32(GetCurrentProcessId()), "the switcher is no application")
        hold(500)
        XCTAssertGreaterThanOrEqual(GetAsyncKeyState(VK_MENU), 0)
        print("switched to: \(apps.current?.name ?? "none")")
        XCTAssertNotEqual(apps.current?.processID, Int32(GetCurrentProcessId()))
        // Gone in the middle of a press: everything comes up.
        XCTAssertTrue(apps.activate(RunningApp(id: "", processID: Int32(GetCurrentProcessId()), name: "")))
        hold(100); hold(60, [8: 0x28])
        XCTAssertLessThan(GetAsyncKeyState(VK_LBUTTON), 0)
        onEngine { pads.detach(1) }
        Sleep(50)
        XCTAssertGreaterThanOrEqual(GetAsyncKeyState(VK_LBUTTON), 0)
        try onEngine { Result { try injector.submit([.warp(to: start)]) } }.get()
        if let front { _ = apps.activate(front) }
        XCTAssertTrue(onEngine { desk.desk.mouseReady })
        print("front: \(front?.id ?? "none") → \(ConfiguredForeground(apps).current?.id ?? "none")")
    }

    func testADropletGetsTheIconOfTheAppItOpensAndNoTwoAppsShareAPicture() {
        let apps = FakeDesktopApps()
        for id in ["path:C:\\A\\tool.exe", "path:D:\\B\\tool.exe", "aumid:Some.Reader_8wekyb3d8bbwe!App"] { apps.icons[id] = Data([1]) }
        let one = WindowsPage.app("C:\\A\\tool.exe", in: apps), other = WindowsPage.app("win:path:D:\\B\\tool.exe", in: apps)
        XCTAssertEqual(one?.png(), Data([1]))
        XCTAssertTrue(one?.name.hasPrefix("tool-exe-") == true); XCTAssertNotEqual(one?.name, other?.name)
        XCTAssertTrue(WindowsPage.app("win:aumid:Some.Reader_8wekyb3d8bbwe!App", in: apps)?.name.hasPrefix("some-reader") == true)
        for target in ["https://example.com", "C:\\A\\notes.txt", "win:exe:gone.exe"] { XCTAssertNil(WindowsPage.app(target, in: apps), target) }
    }

    /// What an Agent puts in a loadout, opened from a program that is not in front (`DS_OPEN_APPS=1`; `DS_OPEN_MORE`: more of
    /// them, by commas). Each comes to the front; the windows that were not there before are closed again.
    func testWhatALoadoutOpensComesToTheFront() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_OPEN_APPS"] == "1", "DS_OPEN_APPS=1")
        let engine = WindowsEngineLoop(), ready = DispatchSemaphore(value: 0)
        XCTAssertTrue(engine.start())
        defer { engine.stop() }
        nonisolated(unsafe) var made: WindowsApps?, interface: WindowsInterface?
        let thread = Thread { interface = WindowsInterface(); made = WindowsApps(interface: interface!, engine: engine); ready.signal(); interface!.run() }
        thread.start(); ready.wait()
        defer { interface?.quit() }
        let apps = try XCTUnwrap(made), before = apps.current
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds open \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("a b.cmd"), mark = folder.appendingPathComponent("ran")
        try "@echo off\r\necho x> \"%~dp0ran\"\r\n".write(to: script, atomically: true, encoding: .utf8)
        func windows() -> Set<Int> {
            nonisolated(unsafe) var all: Set<Int> = []
            withUnsafeMutablePointer(to: &all) { all in
                _ = EnumWindows({ window, all in
                    if ds5_window_listed(UnsafeMutableRawPointer(window!)) != 0 { UnsafeMutablePointer<Set<Int>>(bitPattern: Int(all))!.pointee.insert(Int(bitPattern: window)) }
                    return true
                }, LPARAM(Int(bitPattern: all)))
            }
            return all
        }
        let more = (ProcessInfo.processInfo.environment["DS_OPEN_MORE"] ?? "").split(separator: ",").map(String.init)
        for target in ["explorer.exe", "wt.exe", "charmap", folder.path] + more {
            let there = windows(), front = GetForegroundWindow(), began = Date()
            let item = try XCTUnwrap(WindowsDesk.item(target), target)
            XCTAssertTrue(apps.open(item), target)
            let answered = Int(Date().timeIntervalSince(began) * 1000), end = Date().addingTimeInterval(10)
            while GetForegroundWindow() == front || GetForegroundWindow() == nil, Date() < end { Thread.sleep(forTimeInterval: 0.02) }
            let came = Int(Date().timeIntervalSince(began) * 1000)
            Thread.sleep(forTimeInterval: 1)
            print("OPENED", target, "answered", answered, "ms, in front after", came, "ms:", apps.current?.id ?? "none")
            XCTAssertNotEqual(GetForegroundWindow(), front, target)
            for window in windows().subtracting(there) { PostMessageW(HWND(bitPattern: window), UINT(WM_CLOSE), 0, 0) }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(apps.open(try XCTUnwrap(WindowsDesk.item(script.path))))
        let end = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: mark.path), Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: mark.path), "a script in a folder with a space")
        if let before { _ = apps.activate(before) }
    }

    /// The real icons as `AppIcons` reads them, on a queue's thread where nobody has started COM: a program, an App from the
    /// Store, and nothing for a program that is not there.
    func testTheIconsOfAProgramAndAStoreAppAreReadOnAQueue() throws {
        let engine = WindowsEngineLoop(), ready = DispatchSemaphore(value: 0)
        XCTAssertTrue(engine.start())
        defer { engine.stop() }
        nonisolated(unsafe) var made: WindowsApps?, interface: WindowsInterface?
        let thread = Thread { interface = WindowsInterface(); made = WindowsApps(interface: interface!, engine: engine); ready.signal(); interface!.run() }
        thread.start(); ready.wait()
        defer { interface?.quit() }
        let apps = try XCTUnwrap(made)
        func size(_ id: String) -> Int? {
            DispatchQueue(label: "icons").sync {
                let began = Date(), png = WindowsPage.app(AppRef.winPrefix + id, in: apps)?.png()
                print("ICON", id, png?.count ?? 0, "bytes", Int(Date().timeIntervalSince(began) * 1000), "ms")
                XCTAssertTrue(png?.starts(with: [0x89, 0x50, 0x4E, 0x47]) ?? true, id)
                return png?.count
            }
        }
        XCTAssertNotNil(size("path:C:\\Windows\\System32\\charmap.exe"))
        XCTAssertNil(size("path:C:\\Windows\\System32\\no-such-program.exe"))
        XCTAssertNotNil(size("exe:explorer.exe"), "by its file name alone")
        let store = try XCTUnwrap(apps.installed().first { $0.id.hasPrefix("aumid:") && $0.id.hasSuffix("!App") }, "no App from the Store")
        XCTAssertNotNil(size(store.id))
    }
}

/// On a thread of its own, so that it answers while the test waits.
private final class ListeningWindow: @unchecked Sendable {
    nonisolated(unsafe) static var all: [String] = []
    static let lock = NSLock()
    let window: HWND
    private init(_ window: HWND) { self.window = window }
    static func open() -> ListeningWindow? {
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var made: HWND?
        Thread {
            var description = WNDCLASSW()
            description.lpfnWndProc = { window, message, wParam, lParam in
                func say(_ text: String) { ListeningWindow.lock.withLock { ListeningWindow.all.append(text) } }
                switch message {
                case UINT(WM_LBUTTONDOWN): say("left down")
                case UINT(WM_LBUTTONUP): say("left up")
                case UINT(WM_KEYDOWN): say("key \(wParam) down")
                case UINT(WM_KEYUP): say("key \(wParam) up")
                case UINT(WM_MOUSEWHEEL): say("wheel \(Int16(truncatingIfNeeded: wParam >> 16))")
                case UINT(WM_DESTROY): PostQuitMessage(0)
                default: return DefWindowProcW(window, message, wParam, lParam)
                }
                return 0
            }
            Array("DSControl.Test".utf16 + [0]).withUnsafeBufferPointer { name in
                description.lpszClassName = name.baseAddress
                RegisterClassW(&description)
                made = CreateWindowExW(0, name.baseAddress, name.baseAddress, DWORD(WS_OVERLAPPEDWINDOW) | DWORD(WS_VISIBLE), 300, 300, 600, 400, nil, nil, nil, nil)
            }
            ready.signal()
            var message = MSG()
            while GetMessageW(&message, nil, 0, 0) { TranslateMessage(&message); DispatchMessageW(&message) }
        }.start()
        ready.wait()
        return made.map(ListeningWindow.init)
    }
    var center: CGPoint {
        var rect = RECT(); GetWindowRect(window, &rect)
        return CGPoint(x: Double(rect.left + rect.right) / 2, y: Double(rect.top + rect.bottom) / 2)
    }
    var heard: [String] { Self.lock.withLock { Self.all } }
    func clear() { Self.lock.withLock { Self.all = [] } }
    func close() { PostMessageW(window, UINT(WM_CLOSE), 0, 0) }
}
