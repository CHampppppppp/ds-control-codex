import AppKit
import XCTest
@testable import DSTesting
@testable import ds_pad

/// Exercise the window coordinator with real page bridges and no running app or user files.
final class StageWindowTests: XCTestCase {
    private final class Surface: AppWindowSurface {
        var loads = 0, failures = 0, focused = true, enabled = false, inFront = false
        func minimize() {}
        var sent: [String] = []
        func show() {}
        func load() { loads += 1 }
        func messaging(_ enabled: Bool) { self.enabled = enabled }
        func activity(_ active: Bool, generation: Int, completion: @escaping (Bool) -> Void) { completion(true) }
        func fail() { failures += 1 }
        func send(_ data: Data, completion: @escaping () -> Void) {
            if let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let type = message["type"] as? String { sent.append(type) }
            completion()
        }
    }

    func testMissingResourcesFailureAndRetryReleaseInput() throws {
        let rig = try AppRig(watch: false)
        defer { rig.close() }
        let index = rig.dir.appendingPathComponent("index.html")
        let surface = Surface()
        var callbacks: AppWindowCallbacks?
        var transitions: [Bool] = []
        var reloads = 0
        let scheduler = rig.connection.clock.scheduler
        let window = AppWindow(resources: AppResources(root: rig.dir), makeBridge: {
            PageHost.bridge(store: rig.store, runtime: rig.connection.runtime,
                      refresher: ConnectionRefresher(runtime: rig.connection.runtime, store: rig.store, scheduler: scheduler),
                      logs: rig.dir)
        }, snapshot: { [:] }, liveInput: { nil }, scheduler: scheduler, create: { callbacks = $0; return surface })
        window.onFront = { transitions.append($0) }
        window.onReload = { reloads += 1 }
        window.show()
        XCTAssertFalse(window.available)
        XCTAssertNil(callbacks)
        try Data("test".utf8).write(to: index)
        window.show()
        let cb = try XCTUnwrap(callbacks)
        cb.visibility(true)
        XCTAssertEqual(transitions, [true])
        window.pad(.mode(active: true, surface: .window, swapConfirm: false))
        XCTAssertTrue(surface.sent.contains("padMode"))
        cb.failed()
        cb.failed()
        XCTAssertEqual(surface.failures, 1)
        XCTAssertFalse(surface.enabled)
        XCTAssertFalse(window.front)
        XCTAssertEqual(transitions, [true, false])
        surface.sent.removeAll()
        cb.retry()
        XCTAssertTrue(surface.enabled)
        XCTAssertEqual(transitions, [true, false, true])
        XCTAssertFalse(surface.sent.contains("padMode"), "do not replay stale input on retry")
        XCTAssertEqual(surface.loads, 2)
        window.pad(.mode(active: true, surface: .window, swapConfirm: false))
        surface.sent.removeAll()
        cb.terminated()
        XCTAssertEqual(transitions, [true, false, true, false, true])
        XCTAssertFalse(surface.sent.contains("padMode"))
        XCTAssertEqual(surface.loads, 3)
        XCTAssertEqual(reloads, 2)
        try FileManager.default.removeItem(at: index)
        cb.terminated()
        XCTAssertFalse(window.available)
        XCTAssertFalse(window.front)
        XCTAssertEqual(surface.failures, 2)
        XCTAssertEqual(surface.loads, 3)
        cb.visibility(false)
    }

    func testLightsStayAlignedAfterResizeAndNoActionDoesNotZoom() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        WindowShell.prepare(window)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.setVolatileDomain(["AppleActionOnDoubleClick": "No Action"], forName: UserDefaults.argumentDomain)
        for (width, height) in [(960,640), (1728,1080), (1180,780)] {
            window.setContentSize(NSSize(width: CGFloat(width), height: CGFloat(height)))
            let frame = window.frame
            let end = WindowShell.placeLights(window)
            let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
            let box = zoom.convert(zoom.bounds, to: nil)
            XCTAssertEqual(end, box.maxX, accuracy: 1)
            XCTAssertEqual(box.midY, frame.height - 38, accuracy: 1)
            WindowShell.doubleClick(window, defaults: defaults)
            XCTAssertEqual(frame, window.frame)
        }
    }
}

extension StageWindowTests {
    func testFileDialogsPermissionsAndFirstRunStayInsideFixture() throws {
        let rig = try AppRig(watch: false)
        defer { rig.close() }
        // XP-207: the page's memo commands are DSRuntime's and use the shared session; its notes go to the fixture.
        let memo = MemoSession.shared, keptStore = memo.store
        let folder = rig.dir.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memo.store = MemoStore(folder: folder)
        defer { memo.store = keptStore }
        var access = AppSystemAccess()
        var seen = false, accepted = false, microphoneRequests = 0
        var opened: [String] = []
        var file: Data?
        access.open = { opened.append($0.absoluteString); return accepted }
        access.requestAccessibility = {}
        access.requestInputMonitoring = {}
        access.microphone = { .notRequested }
        access.requestMicrophone = { microphoneRequests += 1 }
        access.inputMonitoring = { true }
        access.inputMonitoringAtLaunch = { false }
        access.firstRunSeen = { seen }
        access.seeFirstRun = { seen = true }
        access.relaunch = { false }
        access.saveFile = { bytes, name in
            XCTAssertEqual(name, "demo.json")
            if accepted { file = bytes }
            return accepted
        }
        access.openFile = { file }
        access.chooseFolder = { nil }
        access.copyDiagnostics = { $0 == rig.dir }
        access.revealLogs = { $0 == rig.dir }
        let bridge = PageHost.bridge(store: rig.store, runtime: rig.connection.runtime,
            refresher: ConnectionRefresher(runtime: rig.connection.runtime, store: rig.store, scheduler: rig.connection.clock.scheduler),
            access: access, logs: rig.dir)
        defer { bridge.invalidate() }
        func send(_ type: String, _ payload: [String: Any] = [:], ok: Bool = true) throws -> [String: Any] {
            let bytes = try JSONSerialization.data(withJSONObject: ["version": 1, "type": type, "id": UUID().uuidString, "payload": payload])
            var reply: Data?
            bridge.receive(bytes, mainFrame: true, origin: URL(string: "dscontrol://app/index.html")!) { reply = $0 }
            let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(reply)) as? [String: Any])
            XCTAssertEqual(envelope["ok"] as? Bool, ok, type)
            return try XCTUnwrap(envelope[ok ? "result" : "error"] as? [String: Any])
        }
        XCTAssertFalse(seen)
        XCTAssertEqual(try send("setFirstRunSeen")["seen"] as? Bool, true)
        XCTAssertTrue(seen)
        XCTAssertEqual(access.inputMonitoringState(), "needsRestart")
        XCTAssertEqual(try send("relaunchApp", ok: false)["code"] as? String, "IO_ERROR")
        for pane in ["accessibility", "inputMonitoring", "microphone", "localNetwork"] {
            XCTAssertEqual(try send("openPermissionPane", ["pane": pane])["opened"] as? Bool, false)
        }
        XCTAssertEqual(microphoneRequests, 1)
        XCTAssertEqual(opened.map { String($0.split(separator: "_").last!) }, ["Accessibility","ListenEvent","Microphone","LocalNetwork"])
        XCTAssertEqual(try send("copyDiagnostics")["copied"] as? Bool, true)
        XCTAssertEqual(try send("openLogs")["opened"] as? Bool, true)
        _ = try send("setMemoFolder")
        XCTAssertEqual(memo.store.folder, folder)
        let profile: [String: Any] = ["name": "demo.json", "file": ["title": "demo"]]
        XCTAssertEqual(try send("exportProfile", profile)["saved"] as? Bool, false)
        XCTAssertNil(file)
        XCTAssertTrue(try send("importProfile")["file"] is NSNull)
        accepted = true
        XCTAssertEqual(try send("exportProfile", profile)["saved"] as? Bool, true)
        XCTAssertEqual(try send("importProfile")["file"] as? [String: String], ["title": "demo"])
        file = Data("invalid".utf8)
        XCTAssertTrue(try send("importProfile")["file"] is NSNull)
    }
}
