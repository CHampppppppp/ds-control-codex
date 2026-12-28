import AppKit
import Carbon
import XCTest
@testable import DSConfig
@testable import ds_pad

/// X2 on the real machine (opt-in: `DSCTRL_TEST_PAD_KEYBOARD=1`). The real panel, real key events to the app in front and
/// the real input sources; no controller (the App the person is using keeps it). The Agent's path (`type`, `lang`) is
/// the one that presses the caps, so it is the one driven here. TextEdit gets a new document; `DSCTRL_TEST_PAD_BROWSER`
/// names a browser (`Safari`, `Google Chrome`) for the field test. The text is read back through the pasteboard
/// (TextEdit's own document text for TextEdit).
final class PadKeyboardMachineTests: XCTestCase {
    private var enabled: Bool { ProcessInfo.processInfo.environment["DSCTRL_TEST_PAD_KEYBOARD"] == "1" }

    private func coordinator() -> Desktop.InputCoordinator {
        // The App's key output, posting for real: `LiveEvents` refuses under XCTest, and this opt-in run is the exception.
        let c = Desktop.InputCoordinator(keyboard: KeyboardOutput(post: { $0.post(tap: .cghidEventTap) }), notifications: false)
        c.begin(.init(), at: 0)
        return c
    }
    private func service(_ c: Desktop.InputCoordinator) -> PadKeyboardService {
        let s = PadKeyboardService()
        s.coordinator = { c }
        s.send = { c.keyboard.send(keys: $0) == .success }   // the macros' key path, as in the App
        // The real page when the UI is built (`DSCTRL_TEST_PAD_UI`, else `ui/dist`), so the run can be watched.
        let ui = ProcessInfo.processInfo.environment["DSCTRL_TEST_PAD_UI"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../ui/dist").standardized
        if FileManager.default.fileExists(atPath: ui.appendingPathComponent("keyboard.html").path) {
            // The App runs inside a launched NSApplication; a test process has none until something makes it, and a web
            // panel made before that is never drawn.
            _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory); NSApp.finishLaunching()
            let page = KeyboardPage(in: MacPageWindows(resources: AppResources(root: ui)))
            s.page = page; s.place = { [unowned page] in page.place($0, caret: KeyboardParts.thisMac.caret()) }; s.screenOf = { [unowned page] in page.screen(of: $0) }; pause(1.5)
        }
        s.switchInput = {   // as the App does, on this coordinator's key output
            if let keys = PadInputSources.previousSourceKeys() { return c.keyboard.send(keys: keys) == .success }
            return PadInputSources.toggle() != nil
        }
        s.postText = { c.keyboard.send(text: $0, checkTarget: { true }) == .success }
        s.emit = { _, _ in }
        c.onKeyboard = { s.handle($0, $1) }
        return s
    }
    private func type(_ s: PadKeyboardService, _ text: String) -> CLIPadKeyboardTyped? {
        let done = expectation(description: "typed"); var result: CLIPadKeyboardTyped?
        s.type(text) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 30)
        return result
    }
    private func lang(_ s: PadKeyboardService) -> CLIPadKeyboardSwitched? {
        let done = expectation(description: "lang"); var result: CLIPadKeyboardSwitched?
        s.lang { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }
    private func osa(_ script: String) -> String {
        var error: NSDictionary?
        return NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue ?? "ERROR \(error ?? [:])"
    }
    /// Waits as the App does: AppKit's events are handed out (the panel's web view hears it is on screen through them).
    private func pause(_ seconds: Double) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if let app = NSApp, let event = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                app.sendEvent(event)
            } else { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
    }
    private func shot(_ name: String) {
        let folder = ProcessInfo.processInfo.environment["DSCTRL_TEST_PAD_SHOTS"] ?? NSTemporaryDirectory()
        let task = Process(); task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", folder + "/" + name + ".png"]; try? task.run(); task.waitUntilExit()
    }
    /// The source the test started with comes back at the end.
    private func restore(_ id: String) {
        guard let target = PadInputSources.selectable().first(where: { $0.id == id }) else { return }
        TISSelectInputSource(target.ref)
    }

    func testTextEditEnglishAndPinyin() throws {
        try XCTSkipUnless(enabled)
        print("X2 accessibility trusted:", AXIsProcessTrusted(), "post access:", CGPreflightPostEventAccess())
        let start = PadInputSources.current?.id ?? ""
        defer { restore(start) }
        _ = osa(#"tell application "TextEdit" to activate"#)
        _ = osa(#"tell application "TextEdit" to make new document"#)
        pause(1)
        let c = coordinator(), s = service(c)
        // English first: from a layout.
        if PadInputSources.current?.method == true { restore(PadInputSources.selectable().first { !$0.method }?.id ?? "") }
        pause(0.3)
        let typed = type(s, "Hello, World! 42?")
        pause(0.3); shot("x2-textedit-english")
        XCTAssertEqual(typed?.keys, 17)
        XCTAssertEqual(typed?.state.byField, true, "placed by TextEdit's caret")
        XCTAssertEqual(osa(#"tell application "TextEdit" to get text of document 1"#), "Hello, World! 42?")
        // 中/英 → Pinyin, then pinyin through the keys and a space for the first candidate.
        let switched = lang(s)
        XCTAssertEqual(switched?.switched, true, "an input method to switch to")
        XCTAssertEqual(switched?.state.inputMethod, true, switched?.state.input ?? "")
        pause(0.5)
        _ = type(s, " nihao")
        pause(0.4); shot("x2-textedit-pinyin-composing")
        _ = type(s, " ")
        pause(0.6)
        let text = osa(#"tell application "TextEdit" to get text of document 1"#)
        print("X2 TextEdit after Pinyin:", text, "input:", switched?.state.input ?? "")
        XCTAssertTrue(text.hasPrefix("Hello, World! 42?"), text)
        XCTAssertTrue(text.contains("你好"), "Pinyin composed nihao into 你好: \(text)")
        // Back to English with the same cap.
        XCTAssertEqual(lang(s)?.state.inputMethod, false)
        _ = s.close(); pause(0.4)
        _ = osa(#"tell application "TextEdit" to close document 1 saving no"#)
    }

    func testBrowserField() throws {
        try XCTSkipUnless(enabled)
        let browser = ProcessInfo.processInfo.environment["DSCTRL_TEST_PAD_BROWSER"] ?? "Safari"
        let start = PadInputSources.current?.id ?? ""
        defer { restore(start) }
        if PadInputSources.current?.method == true { restore(PadInputSources.selectable().first { !$0.method }?.id ?? "") }
        let page = "data:text/html,<title>X2</title><input id=f autofocus style='font-size:24px;margin:200px 0 0 200px;width:400px'>"
        let open = Process(); open.executableURL = URL(fileURLWithPath: "/usr/bin/open"); open.arguments = ["-a", browser, page]
        try open.run(); open.waitUntilExit()
        pause(2.5)
        let c = coordinator(), s = service(c)
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("X2 browser anchor:", pid.flatMap(PadTextCaret.rect) as Any, "screens:", NSScreen.screens.map(\.frame))
        let typed = type(s, "Search: DualSense keyboard")
        pause(0.3); shot("x2-browser-english")
        let mine = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == ProcessInfo.processInfo.processIdentifier }
        print("X2 browser focus after typing:", s.focused, "(d is 2 when the page answered)")
        print("X2 browser panel windows:", mine.map { ($0[kCGWindowBounds as String] ?? "", $0[kCGWindowAlpha as String] ?? "", $0[kCGWindowLayer as String] ?? "") })
        XCTAssertEqual(typed?.keys, 26)
        print("X2 browser placed by field:", typed?.state.byField ?? false, "app:", typed?.state.app ?? "")
        XCTAssertEqual(lang(s)?.state.inputMethod, true)
        pause(0.5)
        _ = type(s, " shoubing ")
        pause(0.6); shot("x2-browser-pinyin")
        XCTAssertEqual(lang(s)?.state.inputMethod, false)
        _ = s.close(); pause(0.3)
        // Read the field back: select all, copy.
        NSPasteboard.general.clearContents()
        _ = c.keyboard.send(keys: [55, 0]); _ = c.keyboard.send(keys: [55, 8])
        pause(0.4)
        let value = NSPasteboard.general.string(forType: .string) ?? ""
        print("X2 browser field:", value)
        XCTAssertTrue(value.hasPrefix("Search: DualSense keyboard"), value)
        XCTAssertTrue(value.contains("手柄"), "Pinyin composed shoubing into 手柄: \(value)")
        _ = c.keyboard.send(keys: [55, 13])   // ⌘W: the test's tab goes
    }
}
