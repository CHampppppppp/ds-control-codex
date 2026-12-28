import CoreGraphics
import XCTest
@testable import DSTesting
@testable import ds_pad

/// PICK-PAD 证据 2: the source over a fake AX — the Electron switches once per app, a second read when the first finds
/// nothing, notifications debounced, the AX action first and a synthesized click when it fails, the menu that opened.
final class AXSourceTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var ax: AXFake!, executor: StepExecutor!, source: AXSource<AXFake>!
    var clicks: [(CGPoint, Bool)] = []

    override func setUp() {
        ax = AXFake(); executor = StepExecutor()
        ax.apps[42] = 100
        ax.add(100, "AXApplication", nil, children: []) { $0.links["AXFocusedWindow"] = 1 }
        ax.add(1, "AXWindow", CGRect(x: 100, y: 100, width: 800, height: 600), children: [2, 3])
        ax.add(2, "AXButton", CGRect(x: 120, y: 120, width: 60, height: 24), title: "A", actions: ["AXPress", "AXShowMenu"])
        ax.add(3, "AXTextField", CGRect(x: 120, y: 200, width: 300, height: 24))
        source = AXSource(transport: ax, executor: executor, reader: AXReader(transport: ax, clock: { [ax] in ax!.now }))
        source.click = { [weak self] point, right in self?.clicks.append((point, right)) }
    }

    private func open(pid: pid_t = 42) -> PickSnapshot? {
        var got: PickSnapshot??
        source.open(pid: pid, bundle: "app", screens: [screen]) { got = .some($0) }
        executor.advance(1)
        return got ?? nil
    }

    func testTheMessagingTimeoutIsSetOnceOnTheSystemWideElement() {
        PickLive.prepareThread(ax)
        XCTAssertEqual(ax.defaultTimeout, PickLive.messagingTimeout)
        XCTAssertEqual(PickLive.messagingTimeout, 0.2)
    }

    private func addMenu() {
        ax.add(50, "AXMenu", CGRect(x: 150, y: 140, width: 200, height: 66), children: [51, 52, 53])
        ax.add(51, "AXMenuItem", CGRect(x: 150, y: 144, width: 200, height: 22), title: "Copy", actions: ["AXPress"])
        ax.add(52, "AXMenuItem", CGRect(x: 150, y: 166, width: 200, height: 22), title: "Paste", actions: ["AXPress"])
        ax.add(53, "AXMenuItem", CGRect(x: 150, y: 188, width: 200, height: 8)) { $0.enabled = false }   // a separator
    }

    func testCodexGPUBundleDetectionWindowChromeRetrySinglePathFillAndStrictAgentMenu() throws {
        // 1. `PickLive.isChromium(bundle:)` detects `Codex (GPU).app` (without "Helper") and CEF, while rejecting plain native bundles
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pick-chromium-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let codexApp = tmp.appendingPathComponent("ChatGPT.app")
        let codexHelpers = codexApp.appendingPathComponent("Contents/Frameworks/Codex Framework.framework/Versions/Current/Helpers/Codex (GPU).app")
        try FileManager.default.createDirectory(at: codexHelpers, withIntermediateDirectories: true)
        XCTAssertTrue(PickLive.isChromium(bundle: codexApp), "Codex (GPU).app must be recognized as Chromium")

        let nativeApp = tmp.appendingPathComponent("Notes.app")
        try FileManager.default.createDirectory(at: nativeApp.appendingPathComponent("Contents/Frameworks/NotesShared.framework"), withIntermediateDirectories: true)
        XCTAssertFalse(PickLive.isChromium(bundle: nativeApp))

        // 2. Window with ONLY 3 macOS titlebar buttons triggers retry on `open` instead of pretending window is complete
        ax.add(80, "AXButton", CGRect(x: 112, y: 108, width: 14, height: 14), actions: ["AXPress"]) { $0.subrole = "AXCloseButton" }
        ax.add(81, "AXButton", CGRect(x: 132, y: 108, width: 14, height: 14), actions: ["AXPress"]) { $0.subrole = "AXFullScreenButton" }
        ax.add(82, "AXButton", CGRect(x: 152, y: 108, width: 14, height: 14), actions: ["AXPress"]) { $0.subrole = "AXMinimizeButton" }
        ax.items[1]!.children = [80, 81, 82]
        source.chromium = { $0 == 42 }

        var opened: PickSnapshot?
        source.open(pid: 42, bundle: "com.openai.chat", screens: [screen]) { opened = $0 }
        XCTAssertNil(opened, "titlebar-only read must wait for Chromium tree instead of returning Showing 1-3 of 3")
        // Chromium builds its AX tree 200ms after AXManualAccessibility is enabled:
        ax.items[1]!.children = [80, 81, 82, 2, 3]
        executor.advance(0.31)
        XCTAssertEqual(opened?.elements.count, 5)
        XCTAssertEqual(opened?.contentPending, false)
        XCTAssertEqual(opened?.stats.switched, true)
        XCTAssertEqual(opened?.stats.retried, true)

        // 3. Single-path `fill`: when `AXValue` commits asynchronously at 80ms, `enterText` stops without typing a second copy (`browsebrowser` impossible)
        source.timing.axWriteSettlePoll = 0.04
        source.timing.axWriteSettleWait = 0.16
        source.timing.inputVerifyPoll = 0.04
        source.timing.inputVerifyDelay = 0.20
        ax.items[3]!.value = ""
        ax.items[3]!.valueSettable = true
        var keyboardTypedCount = 0
        source.enterText = { _, _, _ in keyboardTypedCount += 1 }
        ax.setStringBehavior = { [weak self] _, _, val, _ in
            // Simulates Electron renderer committing AXValue 80ms later
            self?.executor.after(0.08) { self?.ax.items[3]?.value = val }
            return true
        }
        let fieldIdentity = try XCTUnwrap(opened?.identities.last)
        var asyncAXFill: AXSource<AXFake>.Outcome?
        source.enterText(.forAdapterTests(), "browser", mode: .fill, identity: fieldIdentity) { asyncAXFill = $0 }
        executor.advance(0.13)
        XCTAssertEqual(keyboardTypedCount, 0, "must NEVER also type on keyboard when AXValue settles to target text")
        XCTAssertEqual(asyncAXFill?.fillStatus, "exact")
        XCTAssertEqual(asyncAXFill?.valuePreview, "browser")

        // 4. Causal `enterTextAsync` + settled readback for `insert`: waits for main-thread keystrokes AND async AXValue commit
        ax.setStringBehavior = nil
        ax.items[3]!.value = ""
        source.enterTextAsync = { [weak self] text, _, _, done in
            // Main thread posts keystrokes after 20ms, and Electron updates AXValue 60ms after that
            self?.executor.after(0.02) {
                done()
                self?.executor.after(0.06) { self?.ax.items[3]?.value = text }
            }
        }
        var insertOut: AXSource<AXFake>.Outcome?
        source.enterText(.forAdapterTests(), "browser", mode: .insert, identity: fieldIdentity) { insertOut = $0 }
        executor.advance(0.15)
        XCTAssertEqual(insertOut?.fillStatus, "exact", "must not prematurely report unchanged before async keystroke commit")
        XCTAssertEqual(insertOut?.valuePreview, "browser")

        // 5. Agent `performAction(.menu)` NEVER falls back to coordinate right-click and rejects Chromium generic DOM AXShowMenu
        clicks.removeAll()
        let btnIdentity = try XCTUnwrap(opened?.identities[3]) // node 2 ("A")
        var agentMenuOut: AXSource<AXFake>.Outcome?
        source.performAction(.forAdapterTests(), .menu, identity: btnIdentity) { agentMenuOut = $0 }
        executor.advance(0.4)
        XCTAssertEqual(agentMenuOut?.done, PickOutcome.Done.none, "Agent menu on non-menu button in Chromium must refuse rather than open image context menu")
        XCTAssertEqual(agentMenuOut?.noneReason, .webContentMenu)
        XCTAssertTrue(clicks.isEmpty, "Agent menu must NEVER synthesize a coordinate right-click")

        // 6. `press` (`activate`) opening a popup `AXMenu` makes the menu items visible on the immediate post-action `refresh`
        addMenu()
        ax.items[100]!.children = [1, 50]
        var pressOut: AXSource<AXFake>.Outcome?
        source.activate(btnIdentity) { pressOut = $0 }
        XCTAssertEqual(pressOut?.done, .pressed)
        var postPressSnap: PickSnapshot?
        source.refresh { postPressSnap = $0 }
        XCTAssertEqual(postPressSnap?.menu, true)
        XCTAssertEqual(postPressSnap?.elements.map(\.label), ["Copy", "Paste"])
    }
}
