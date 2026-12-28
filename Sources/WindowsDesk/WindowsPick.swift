// The Agent's picking on Windows (XP-305): this computer's side of `AgentPicking` (DSApp); PickCore decides everything.
// Reading other programs' windows is WindowsTree's, on its own thread; the rest is the engine's.
import DSApp
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore
import PlatformWindows
import WinSDK

extension WindowsTreeThread: PickExecutor {}

package final class WindowsPick {
    private let engine: any EngineLoop, injector: any InputInjector, apps: WindowsApps, screens: any Screens, clipboard: WindowsClipboard, interface: WindowsInterface, session: any SessionEvents
    private let outside = DispatchQueue(label: "ds-control.pick.apps", qos: .userInitiated)
    private let thread = WindowsTreeThread()
    /// Where the pointer goes back to, and when.
    private var home: CGPoint?, going: Cancellation?, sent: CGPoint?

    package init(engine: any EngineLoop, interface: WindowsInterface, injector: any InputInjector, apps: WindowsApps, screens: any Screens, session: any SessionEvents) {
        self.engine = engine; self.interface = interface; self.injector = injector; self.apps = apps; self.screens = screens; self.session = session
        clipboard = WindowsClipboard(interface: interface)
    }

    // MARK: Reading

    /// One reader of other programs' windows; each has its own session.
    package func source() -> AXSource<WindowsTree> {
        let tree = WindowsTree(thread: thread)
        thread.async { tree.setDefaultTimeout(0.25) }
        let source = AXSource(transport: tree, executor: thread)
        source.timing.axWriteSettleWait = 0.16
        source.timing.inputVerifyDelay = 0.20
        source.chromium = { WindowsTree.isChromium($0) }
        // `ShowContextMenu` says it worked in programs where nothing opens.
        source.menuByClick = true
        source.appIdentity = { [apps] pid in apps.running().first { $0.processID == pid }.map(Self.app) }
        source.click = { [weak self] point, right in self?.engine.post { self?.click(point, right: right) } }
        source.clickAsync = { [weak self, thread] point, right, done in
            self?.engine.post { self?.click(point, right: right); thread.async(done) }
        }
        source.enterText = { [weak self] text, mode, collapse in self?.engine.post { self?.enter(text, mode, collapse) {} } }
        source.enterTextAsync = { [weak self, thread] text, mode, collapse, done in
            self?.engine.post { self?.enter(text, mode, collapse) { thread.async(done) } }
        }
        return source
    }
    /// The processes seen under each name that are browsers.
    private static let browsers = Lock(initialState: [String: Set<Int32>]())
    /// Its name in the configuration, remembered when it is a browser.
    private static func id(_ app: RunningApp) -> String {
        let id = ConfiguredForeground.named(app).id
        if WindowsBrowser.all.contains(where: { browser in app.names.contains { $0.lowercased() == "exe:" + browser.program } }) { browsers.withLock { _ = $0[id, default: []].insert(app.processID) } }
        return id
    }
    private static func app(_ app: RunningApp) -> PickPointApp {
        let program = app.names.first { $0.hasPrefix("path:") }.map { String($0.dropFirst(5)) }
        return PickPointApp(pid: app.processID, name: app.name, bundle: id(app), bundlePath: program)
    }
    private static func ref(_ app: RunningApp) -> AgentPickService.AppRef { (app.processID, id(app), app.name) }

    // MARK: Acting

    /// The pointer goes there for it and back afterwards, unless the person took it elsewhere. Not at once: a program
    /// may ask where the pointer is only when it gets round to the click.
    private func visit(_ point: CGPoint) {
        if home == nil { home = injector.pointerLocation }
        sent = point
        going?.cancel()
        going = engine.schedule(after: 0.12) { [weak self] in
            guard let self else { return }
            let now = self.injector.pointerLocation
            if let home = self.home, let sent = self.sent, abs(now.x - sent.x) < 2, abs(now.y - sent.y) < 2 { try? self.injector.submit([.warp(to: home)]) }
            self.home = nil; self.sent = nil; self.going = nil
        }
    }
    private func click(_ point: CGPoint, right: Bool = false) {
        visit(point)
        let button: MouseButton = right ? .right : .left
        try? injector.submit([.button(button, down: true, clicks: 1, at: point), .button(button, down: false, clicks: 1, at: point)])
    }
    /// The web layer's signs: +dy shows what is further down.
    private func scroll(_ dx: Double, _ dy: Double, _ point: CGPoint) {
        visit(point)
        try? injector.submit([.warp(to: point), .scroll(pixels: Vector(dx: -dx, dy: -dy), phase: .none, momentum: .none, at: point, mode: .pixel)])
    }
    private func tap(_ key: Key, _ modifiers: InputModifiers = []) {
        guard let key = KeyOutput.systemKey(key) else { return }
        try? injector.submit([.key(key, down: true, modifiers: modifiers, report: .key), .key(key, down: false, modifiers: modifiers, report: .key)])
    }
    /// `done` when all of it has gone out: the injector sends a character every hundredth of a second.
    private func enter(_ text: String, _ mode: PickTextMode, _ collapse: Bool, _ done: @escaping () -> Void) {
        switch mode {
        case .fill: tap(Key(macCode: 0)!, .control); tap(Key(macCode: 51)!)            // Ctrl+A, Backspace
        case .insert: if collapse { tap(Key(macCode: 124)!) }                          // Right: to the end of what is selected
        }
        type(text)
        engine.schedule(after: Double(text.utf16.count) * 0.012 + 0.03, done)
    }
    /// A line's end is Shift+Enter: a new line where there can be one, and no dialog's default button.
    private func type(_ text: String) {
        for (index, line) in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { tap(Key(macCode: 36)!, .shift) }
            if !line.isEmpty { try? injector.submit([.text(String(line), down: true), .text(String(line), down: false)]) }
        }
    }
    private func paste(_ text: String, _ mode: PickTextMode, _ done: @escaping () -> Void) {
        guard let back = clipboard.lend(text) else { done(); return }
        if mode == .fill { tap(Key(macCode: 0)!, .control) }
        tap(Key(macCode: 9)!, .control)
        engine.schedule(after: 0.35) { back(); done() }
    }

    // MARK: The parts

    /// Kept by the parts for as long as they are used.
    package func parts(marks: MarksPage?, keyboard: KeyOutput) -> PickParts {
        PickParts(
            apps: .init(
                front: { [apps] in apps.current.map(Self.ref) }, running: { [apps] in apps.running().map(Self.ref) },
                // Bringing a window forward waits for its program; the answer is the change of the front application.
                activate: { [apps, outside] _, pid in
                    outside.async { if let app = apps.running().first(where: { $0.processID == pid }) { _ = apps.activate(app) } }
                    return true
                },
                activateHarder: .absent(because: "Windows has one way to bring a window forward, and it has been tried"),
                onFront: { [apps] changed in Kept(apps.onChange { changed($0.map(Self.ref)) }) },
                onQuit: { [apps] quit in Kept(apps.onExit { quit($0.processID) }) },
                owner: { [apps] point in WindowsTree.owner(at: point).map { pid in (pid, apps.running().first { $0.processID == pid }?.name) } }),
            input: .init(
                click: { self.click($0) }, scroll: { self.scroll($0, $1, $2) }, escape: { self.tap(Key(macCode: 53)!) }, drag: drag,
                chord: { keyboard.send(chord: $0.compactMap { Key(macCode: $0) }) }, type: { self.type($0) }, paste: { self.paste($0, $1, $2) }, copy: { [clipboard] in clipboard.write($0) },
                clipboard: { [clipboard] in
                    let found = clipboard.read()
                    let text = found.text?.replacingOccurrences(of: "\r\n", with: "\n")
                    return CLIPickClipboard(text: text.map { String($0.prefix(PickRegistry.maxClipboardChars)) }, chars: text?.count ?? 0, concealed: found.concealed,
                                            files: found.files, kinds: found.image ? ["image"] : found.other ? ["other"] : [])
                },
                release: { [injector] in injector.releaseAll() }, held: { Self.held() },
                onPerson: { [interface, engine] heard in [WindowsPerson(interface: interface, engine: engine, heard: heard)] }),
            source: { self.source() },
            // A browser whose extension is not connected is read as any other window.
            isBrowser: { link in
                { id in
                    guard let id, let processes = Self.browsers.withLock({ $0[id] }) else { return false }
                    return processes.contains { link.peer(forApp: $0) != nil }
                }
            },
            marks: { marks.map { PickMarks(canvas: $0, presence: $0) } },
            speech: { WindowsVoice() },
            // Chrome tells its places only once it has stopped gliding.
            scrollSettles: 0.45,
            screen: .init(frames: { [screens] in screens.all.map(\.frame) }, open: { [session] in session.isActive },
                          onLock: { [session] locked in Kept(session.subscribe { _ in locked() }) }))
    }
    /// Free Dive (`dsctl go`): the pointer a drag walks.
    private var drag: PickDragPointer {
        PickDragPointer(
            cursor: { [injector] in injector.pointerLocation },
            move: { [injector] point in try? injector.submit([.pointerMove(to: point, delta: .zero, held: [.left])]) },
            button: { [injector] down, point in try? injector.submit([.button(.left, down: down, clicks: 1, at: point)]) },
            escape: { self.tap(Key(macCode: 53)!) },
            warp: { [injector] point in try? injector.submit([.warp(to: point)]) })
    }
    /// What is held down now, the person's and anything left down, by the names `k` takes.
    static func held() -> [String] {
        let keys: [(Int32, String)] = [(VK_CONTROL, "ctrl"), (VK_SHIFT, "shift"), (VK_MENU, "alt"), (VK_LWIN, "win"), (VK_RWIN, "win"),   // l10n: data (key names)
                                       (VK_LBUTTON, "mouse-left"), (VK_RBUTTON, "mouse-right"), (VK_MBUTTON, "mouse-middle")]   // l10n: data (button names)
        var names: [String] = []
        for (key, name) in keys where UInt16(bitPattern: GetAsyncKeyState(key)) & 0x8000 != 0 && !names.contains(name) { names.append(name) }
        return names
    }
    private final class Kept: NSObject {
        let cancellation: Cancellation
        init(_ cancellation: Cancellation) { self.cancellation = cancellation }
        deinit { cancellation.cancel() }
    }
}

/// The Agent's spoken guidance (off unless `agent.speech`), with the voices Windows brings (XP-304).
extension WindowsVoice: AgentSpeechPlaying {}
