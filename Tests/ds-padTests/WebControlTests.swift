import Darwin
import XCTest
import WebWire
@testable import DSTesting
@testable import ds_pad

/// TSK-VIMIUM R5/R6/R8: the app's side end to end — the real native messaging host between a fake extension and
/// `WebLink`, and `WebControl` turning the layer's commands into requests and answers into cues.
final class WebControlTests: XCTestCase {
    private var dir: String!
    private var link: WebLink!
    private var control: WebControl!
    private var cues: [WebCue] = []
    private var clicks: [CGPoint] = []
    private var front: (pid_t, String?)? = (777, "com.google.Chrome")
    private var coordinator: Desktop.InputCoordinator!
    private var pickSource: PickFakeSource!

    override func setUpWithError() throws {
        dir = "/tmp/dswc-\(getpid())-\(Int.random(in: 0..<1_000_000))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        link = WebLink(path: dir + "/s.sock", timeout: 0.5, resolveApp: { _ in 777 })
        control = WebControl(link: link)
        control.log = { _ in }
        control.realClick = { [weak self] in self?.clicks.append($0) }
        control.cue = { [weak self] cue, _ in self?.cues.append(cue) }
        control.frontmost = { [weak self] in self?.front.map { (pid: $0.0, bundle: $0.1) } }
        // PICK-PAD: a fake AX side, so no panels, AX thread or workspace observer start here.
        pickSource = PickFakeSource()
        control.pick.source = pickSource
        control.pick.onMain = { $0() }
        control.pick.after = { _, work in work() }
        control.pick.screens = { [CGRect(x: 0, y: 0, width: 1000, height: 800)] }
        coordinator = Desktop.InputCoordinator(notifications: false)
        coordinator.begin(.init(), at: 0)
        control.connect(haptics: true, coordinator: coordinator)
    }
    override func tearDown() { link.stop(); try? FileManager.default.removeItem(atPath: dir) }

    private func spin(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// The real `ds-control-web-host`, started the way Chrome starts it: frames on stdin and stdout.
    private final class Browser {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        var decoder = WebWire.Decoder(), inbox: [[String: Any]] = []
        let lock = NSLock()
        init(socket: String) throws {
            let products = Bundle(for: WebControlTests.self).bundleURL.deletingLastPathComponent()
            process.executableURL = products.appendingPathComponent("ds-control-web-host")
            process.environment = ["DS_CONTROL_WEB_SOCKET": socket]
            process.standardInput = stdin; process.standardOutput = stdout
            stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard let self else { return }
                lock.lock(); defer { lock.unlock() }
                for payload in (try? decoder.append(data)) ?? [] { if let o = try? WebWire.object(payload) { inbox.append(o) } }
            }
            try process.run()
        }
        func send(_ object: [String: Any]) { stdin.fileHandleForWriting.write(try! WebWire.frame(object)) }
        func take() -> [[String: Any]] { lock.lock(); defer { lock.unlock() }; let all = inbox; inbox = []; return all }
        func stop() { try? stdin.fileHandleForWriting.close(); process.waitUntilExit(); stdout.fileHandleForReading.readabilityHandler = nil }
    }

    /// Every request the browser got, whole (command and args).
    private var asked: [[String: Any]] = []
    /// Answers every request like the extension would, with a fixed result per command.
    private func serve(_ browser: Browser, _ results: [String: [String: Any]], until condition: () -> Bool) -> [String] {
        var commands: [String] = []
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            for message in browser.take() where message["type"] as? String == "request" {
                let command = message["command"] as! String
                commands.append(command)
                asked.append(message)
                browser.send(["type": "reply", "id": message["id"]!, "ok": true, "result": results[command] ?? [:]])
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return commands
    }

    func testThroughTheRealHostTheLayerOpensMovesAndClicks() throws {
        let browser = try Browser(socket: dir + "/s.sock")
        defer { browser.stop() }
        var said: [String] = []
        spin { said = browser.take().compactMap { $0["type"] as? String }; return said.contains("host.connected") }
        XCTAssertTrue(said.contains("host.connected"))
        XCTAssertEqual(control.refusal(), .notConnected, "Chrome in front but the extension has not said hello")
        browser.send(["type": "hello", "v": 1, "extension": "2.4.2.1"])
        spin { control.refusal() == nil }
        XCTAssertNil(control.refusal())

        control.perform([.open], refused: nil)
        var commands = serve(browser, ["hints.open": ["count": 3]]) { cues.contains(.open) }
        control.perform([.move(.down)], refused: nil)
        commands += serve(browser, ["hints.move": ["moved": false]]) { cues.contains(.wall) }
        control.perform([.activate(newTab: false), .close], refused: nil)
        commands += serve(browser, ["hints.activate": ["focused": true]]) { cues.contains(.focus) }
        XCTAssertEqual(commands, ["hints.open", "hints.move", "hints.activate"], "a click closes the markers itself: no hints.close")
        XCTAssertEqual(cues, [.open, .wall, .focus])
        XCTAssertNil(control.peer)
    }

    /// D1: the page only checks the element; the person's own selection clicks its `realClick` point for real.
    func testActivateClicksTheRealClickPoint() throws {
        let browser = try Browser(socket: dir + "/s.sock")
        defer { browser.stop() }
        spin { browser.take().contains { $0["type"] as? String == "host.connected" } }
        browser.send(["type": "hello", "v": 1, "extension": "2.4.2.1"])
        spin { control.refusal() == nil }
        control.perform([.open], refused: nil)
        _ = serve(browser, ["hints.open": ["count": 3]]) { cues.contains(.open) }
        control.perform([.activate(newTab: false)], refused: nil)
        _ = serve(browser, ["hints.activate": ["focused": false, "realClick": ["x": 320, "y": 140]]]) { cues.contains(.activate) }
        XCTAssertEqual(clicks, [CGPoint(x: 320, y: 140)])
    }

    /// UNIFY: the selection's colour (`appearance.web`) goes with every command that draws the markers.
    func testTheSelectionColourGoesWithOpenAndTabSwitch() throws {
        let browser = try Browser(socket: dir + "/s.sock")
        defer { browser.stop() }
        spin { browser.take().contains { $0["type"] as? String == "host.connected" } }
        browser.send(["type": "hello", "v": 1, "extension": "2.4.2.1"])
        spin { control.refusal() == nil }
        XCTAssertNil(control.refusal())
        control.highlight = { "#ffd166" }
        asked = []
        control.perform([.open], refused: nil)
        _ = serve(browser, ["hints.open": ["count": 3]]) { asked.contains { $0["command"] as? String == "hints.open" } && cues.contains(.open) }
        control.perform([.tab(-1)], refused: nil)
        _ = serve(browser, ["tab.select": ["count": 2]]) { asked.contains { $0["command"] as? String == "tab.select" } }
        let args = { (command: String) in self.asked.first { $0["command"] as? String == command }?["args"] as? [String: Any] }
        XCTAssertEqual(args("hints.open")?["color"] as? String, "#ffd166")
        XCTAssertEqual(args("tab.select")?["color"] as? String, "#ffd166")
        XCTAssertEqual(args("tab.select")?["offset"] as? Int, -1)
    }

    /// VIMIUM-FIX root cause: the hook `attach` hands the coordinator turned "may open" (nil) into `.notPickable`, so
    /// with Chrome in front and the extension connected a lone L1 was never held back and double L1 never opened.
    func testDoubleL1ThroughTheWiredHookOpensTheLayer() throws {
        let browser = try Browser(socket: dir + "/s.sock")
        defer { browser.stop() }
        spin { browser.take().contains { $0["type"] as? String == "host.connected" } }
        XCTAssertEqual(coordinator.webRefusal(), .notConnected, "the hook says why it cannot open yet")
        browser.send(["type": "hello", "v": 1, "extension": "2.4.2.1"])
        spin { control.refusal() == nil }
        XCTAssertNil(coordinator.webRefusal(), "Chrome in front, extension connected: the hook must let the layer open")

        coordinator.receive(.init(buttons: [.l1]), cause: .input, at: 1)
        coordinator.receive(.init(), cause: .input, at: 1.08)
        coordinator.receive(.init(buttons: [.l1]), cause: .input, at: 1.16)
        XCTAssertTrue(coordinator.webOpen)
        let commands = serve(browser, ["hints.open": ["count": 3]]) { cues.contains(.open) }
        XCTAssertEqual(commands, ["hints.open"])
        XCTAssertEqual(cues, [.open])
    }

    func testRefusalsAndAnEmptyPageAreDenied() throws {
        front = (1, "com.apple.Safari")
        XCTAssertEqual(control.refusal(), .notPickable)
        control.perform([], refused: .notConnected)
        XCTAssertEqual(cues, [.deny])
    }

    func testTheHostTellsTheExtensionWhenTheAppIsAway() throws {
        link.stop()
        let browser = try Browser(socket: dir + "/s.sock")
        defer { browser.stop() }
        var said: [String] = []
        spin { said += browser.take().compactMap { $0["type"] as? String }; return said.contains("host.disconnected") }
        XCTAssertEqual(said, ["host.disconnected"])
        try link.start()
        spin { said += browser.take().compactMap { $0["type"] as? String }; return said.contains("host.connected") }
        XCTAssertEqual(said, ["host.disconnected", "host.connected"], "it retries every second until the app is back")
    }

    /// The page's own shape (`rect.left`, see ds_gamepad.js). The pan follows where the element sits on the whole
    /// screen: the window's place on it and the element's place across the page.
    // MARK: PICK-PAD

    /// 证据: browser behaviour unchanged — Chrome without its extension is refused as before, with no AX fallback.
    func testABrowserWithoutItsExtensionIsRefusedWithNoAXFallback() {
        control.pick.frontChanged(pid: 777, bundle: "com.google.Chrome")
        XCTAssertEqual(control.refusal(), .notConnected)
        XCTAssertFalse(pickSource.checked.contains(777), "a browser is never read through AX")
        var missing = 0
        control.onMissingExtension = { missing += 1 }
        control.perform([], refused: .notConnected); XCTAssertEqual(missing, 1)
        XCTAssertEqual(cues, [.deny])
        XCTAssertTrue(pickSource.opened.isEmpty)
        XCTAssertEqual(coordinator.webSurface(), .web)
    }

    func testAnotherAppInFrontIsPickedThroughAX() {
        holdDesktopEvents()
        front = (42, "com.example.app")
        XCTAssertEqual(control.refusal(), .notPickable, "nothing known about it yet")
        pickSource.pickable[42] = true
        control.pick.frontChanged(pid: 42, bundle: "com.example.app")
        XCTAssertNil(control.refusal())
        pickSource.openAnswer = pickSnapshot([CGRect(x: 100, y: 100, width: 80, height: 30), CGRect(x: 300, y: 100, width: 80, height: 30)])
        control.perform([.open], refused: nil)
        XCTAssertEqual(pickSource.opened, [42])
        XCTAssertEqual(control.route, .app)
        XCTAssertEqual(coordinator.webSurface(), .app)
        XCTAssertEqual(cues, [.open])
        pickSource.menuAnswer = (.init(done: .menu), pickSnapshot([CGRect(x: 10, y: 10, width: 100, height: 20)], identities: [9], menu: true))
        control.perform([.menu], refused: nil)
        XCTAssertEqual(coordinator.webSurface(), .menu, "the layer maps ○ / △ to closing the menu now")
        control.perform([.close], refused: nil)
        XCTAssertNil(control.route)
        XCTAssertEqual(coordinator.webSurface(), .web)
        XCTAssertEqual(cues, [.open, .menu, .close])
        XCTAssertNil(control.peer, "nothing was sent to a browser")
    }

    func testABrowserComingToTheFrontWhilePickingInAnAppEndsIt() {
        front = (42, "com.example.app")
        pickSource.pickable[42] = true
        control.pick.frontChanged(pid: 42, bundle: "com.example.app")
        pickSource.openAnswer = pickSnapshot([CGRect(x: 100, y: 100, width: 80, height: 30)])
        control.perform([.open], refused: nil)
        front = (777, "com.google.Chrome")
        XCTAssertEqual(control.refusal(), .notPickable, "so the coordinator closes the layer")
    }

    /// 证据: DS Control in front, or an app without an AX window: no L1 is held back; everything goes through as
    /// without the layer.
    func testDSControlOrAWindowlessAppInFrontHoldsNoL1Back() {
        for app in [(getpid(), Bundle.main.bundleIdentifier), (pid_t(55), "com.example.windowless")] {
            front = (app.0, app.1)
            control.pick.frontChanged(pid: app.0, bundle: app.1)
            XCTAssertEqual(control.refusal(), .notPickable)
            let wired = OptionsCoordinatorFixture(), plain = OptionsCoordinatorFixture()
            control.attach(wired.coordinator)
            for f in [wired, plain] {
                f.receive(.init(buttons: [.l1]), at: 1); f.receive(.init(), at: 1.08); f.receive(.init(buttons: [.l1]), at: 1.16)
                f.receive(.init(), at: 1.5); f.receive(.init(buttons: [.l1, .down]), at: 2); f.receive(.init(), at: 2.1)
            }
            XCTAssertEqual(wired.codes, plain.codes)
            XCTAssertFalse(wired.coordinator.webOpen)
        }
        XCTAssertFalse(pickSource.checked.contains(getpid()), "DS Control is never read")
    }

    func testPanFollowsWhereTheElementSitsOnScreen() {
        func at(_ left: Double, window: (Double, Double)?, screen: (Double, Double) = (0, 2000)) -> Double {
            var viewport: [String: Any] = ["width": 1000.0, "height": 800.0]
            if let window { viewport["window"] = ["left": window.0, "width": window.1]; viewport["screen"] = ["left": screen.0, "width": screen.1] }
            return WebControl.pan(["selected": ["rect": ["left": left, "top": 10.0, "width": 100.0, "height": 20.0]], "viewport": viewport])
        }
        // Without window and screen (an older extension): across the page.
        XCTAssertEqual(at(0, window: nil), -0.9, accuracy: 0.001); XCTAssertEqual(at(450, window: nil), 0, accuracy: 0.001)
        XCTAssertEqual(at(900, window: nil), 0.9, accuracy: 0.001)
        // The window fills the screen: the same.
        XCTAssertEqual(at(0, window: (0, 2000)), -0.9, accuracy: 0.001); XCTAssertEqual(at(900, window: (0, 2000)), 0.9, accuracy: 0.001)
        // The window on the right half of the screen: the page's left edge is the screen's middle.
        XCTAssertEqual(at(0, window: (1000, 1000)), 0.05, accuracy: 0.001); XCTAssertEqual(at(900, window: (1000, 1000)), 0.95, accuracy: 0.001)
        // Page zoom: the page is 1000 CSS px wide in a 1250 px window; the element keeps its fraction across it.
        XCTAssertEqual(at(450, window: (0, 1250), screen: (0, 1250)), 0, accuracy: 0.001)
        // A second screen to the right of the main one.
        XCTAssertEqual(at(450, window: (2000, 1000), screen: (2000, 1000)), 0, accuracy: 0.001)
        XCTAssertEqual(WebControl.pan([:]), 0)
    }
}
