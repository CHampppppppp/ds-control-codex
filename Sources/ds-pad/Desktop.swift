// Desktop.swift — 用手柄完成基础办公操作:鼠标、点击、滚动、确认/返回、退格、切标签/窗口
//
// 默认映射(DualSense):
//   左摇杆        移动光标(L2 按住 = 精确慢速,R2 按住 = 快速)
//   右摇杆        滚动页面(上下左右,沿用 L2/R2 光标倍率)
//   ✕ (Cross)     鼠标左键(按住 = 拖拽)
//   ○ (Circle)    鼠标右键
//   □ (Square)    Shift+Return(换行意图，具体解释取决于 App)
//   △ (Triangle)  Backspace(按住 0.4 秒后每 50 ms 连发)
//   L1            单独≤250ms松开 Cmd+`；组合候选暂存，>250ms宏层
//   R1            ≤250ms松开Cmd+Tab；长按持有Cmd，左右选择，松开确认，○取消
//   十字键        方向键(按住连发)
//   Options       点按Tab；长按达到阈值Esc（默认400ms）
//   Create        Shift+Tab(上一个输入框)
//   L3            合格短按松开=中键点击；按住配L2=双摇杆保险
//   总开关(保险)  按住 R3,再把 R2 扣穿(自适应扳机二段阻尼),开/关桌面控制
//   触摸板按下     点按Space / 长按达到阈值说话(语音,见 main.swift)

import AppKit
import Foundation
import IOKit
import PlatformMac

// DSRuntime's coordinator and session under the names the App has always used.
typealias RuntimeInputCoordinator = InputCoordinator
extension Desktop {
    typealias InputCoordinator = RuntimeInputCoordinator
    typealias Session = DesktopSession
}

enum Desktop {
    static let kReturn: CGKeyCode = 36

    static let source = CGEventSource(stateID: .hidSystemState)
    /// The controller on this Mac's desktop (DSRuntime): what reaches it, and what is sent. The names below are its own.
    static let control: DesktopControl = DesktopControl(
        host: .app(parts, output: DualSenseHID.output, scroll: { scroll(dx: $0, dy: $1) }, location: { CGEvent(source: nil)?.location }),
        coordinator: { InputCoordinator(configuration: Configuration.startup.configuration) }, pointer: { makePointer() })
    static var coordinator: InputCoordinator { get { control.coordinator } set { control.coordinator = newValue } }
    static var pointer: PointerOutput { get { control.pointer } set { control.pointer = newValue } }
    static var session: Session { get { control.session } set { control.session = newValue } }
    static var dryRun: Bool { get { control.dryRun } set { control.dryRun = newValue } }
    static var installed: Bool { get { control.installed } set { control.installed = newValue } }
    static var onFeedback: (([DesktopInput.Output]) -> Void)? { get { control.onFeedback } set { control.onFeedback = newValue } }
    static var touchConfiguration: TouchpadInput.Configuration { get { control.touchConfiguration } set { control.touchConfiguration = newValue } }
    static var enabled: Bool { control.enabled }
    static var controller: PadDevice? { control.controller }
    static func execute(_ events: [DesktopInput.Output]) { control.execute(events) }
    static func tick() { control.tick() }
    static func shutdown() { control.shutdown() }
    static func receiveSample(_ input: DesktopInput.Snapshot, cause: DesktopInput.Cause) { control.receiveSample(input, cause: cause) }
    /// B9: `input.desktopAtLaunch` off in the App: the session starts disabled, and says so to the page.
    static func startOff() {
        control.startOff()
    }


    // 可调参数
    static let args = Configuration.launchArguments
    static func number(_ flag: String, _ fallback: Double) -> Double {
        if let i = args.firstIndex(of: flag), i + 1 < args.count, let v = Double(args[i + 1]) { return v }
        return fallback
    }
    static var cursorSpeed:Double {coordinator.configuration.parameters.cursorSpeed}
    static var scrollSpeed:Double {coordinator.configuration.parameters.scrollSpeed}
    static var scrollSign:Double {coordinator.configuration.parameters.invertScroll ? -1:1}
    /// `parameters.safeThreshold` (or `--safe-threshold` for this launch).
    static var safetyThreshold: Float { Float(Configuration.live.parameters.safeThreshold) }

    // MARK: 事件发送

    enum SubmissionError: Error { case unavailable }
    static var outputAllowed: () -> Bool = { SessionAvailability.shared.allowed }
    /// GO-1: every event leaves signed with its sender (`Sender`), through the sender's gate: the controller's is
    /// `outputAllowed`, the Agent's `agentOutputAllowed` (see `Desktop+Sender.swift`).
    static func submit(_ event: CGEvent, as sender: Sender = .controller, permitted: (() -> Bool)? = nil) throws {
        let release: Bool
        switch event.type {
        case .keyUp, .leftMouseUp, .rightMouseUp, .otherMouseUp: release = true
        case .flagsChanged: release = event.flags.isEmpty
        default: release = false
        }
        sign(event, sender)
        guard release || (permitted ?? gate(sender))() else { throw SubmissionError.unavailable }
        try postEvent(event)
        if sender == .agent { recordAgentPost(event.type) }
    }
    static var postEvent: (CGEvent) throws -> Void = { LiveEvents.post($0) }
    static var createMouseEvent: (CGEventSource?,CGEventType,CGPoint,CGMouseButton) -> CGEvent? = {
        CGEvent(mouseEventSource:$0,mouseType:$1,mouseCursorPosition:$2,mouseButton:$3)
    }
    static func cursorLocation() -> CGPoint { cursor() }
    /// Where the cursor is; tests swap it.
    static var cursor: () -> CGPoint = { CGEvent(source: nil)?.location ?? .zero }

    /// 所有显示器合并后的范围,用来限制光标不跑出屏幕
    static func screenBounds() -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        var rect = CGRect.null
        for i in 0..<Int(count) { rect = rect.union(CGDisplayBounds(ids[i])) }
        return rect.isNull ? CGRect(x: 0, y: 0, width: 1920, height: 1080) : rect
    }

    // MARK: 指针（XP-108：发什么由 DSRuntime 的 PointerOutput 决定，MacInjector 造事件）

    /// Makes the CGEvents of what DSRuntime decided to send, and hands them to `post`.
    static func injector(post: @escaping (CGEvent) throws -> Void) -> any InputInjector {
        MacInjector(source: source, makeButton: { createMouseEvent($0, $1, $2, $3) }, post: post)
    }
    static func makePointer() -> PointerOutput {
        let pointer = PointerOutput(injector: injector(post: { sign($0, .controller); try postEvent($0) }), clock: AppEngine.clock, bounds: { screenBounds() })
        pointer.permitted = { outputAllowed() }
        pointer.location = { cursorLocation() }
        // Pushing on through the edge that faces the other Mac hands the controller over to it.
        pointer.crossed = { handoffCrossed($0, $1, $2) }
        return pointer
    }
    static var handoffCrossed: (CGPoint, Double, Double) -> Bool = { Handoff.shared.crossed(location: $0, dx: $1, dy: $2) }
    private static func neutral(_ button: CGMouseButton) -> MouseButton { button == .left ? .left : button == .right ? .right : .middle }
    static var leftHeld: Bool { pointer.leftHeld }
    static var rightHeld: Bool { pointer.rightHeld }
    static var mouseReady: Bool { pointer.ready }
    /// `at`: where the event says it happens (default: where the cursor is). An Agent press (`as: .agent`) goes
    /// through the Agent's own pointer: a single click, its own gate, never `--dry-run` (Desktop+Sender.swift).
    @discardableResult static func mouseButton(_ button: CGMouseButton, down: Bool, at point: CGPoint? = nil,
                                               as sender: Sender = .controller) -> Bool {
        (sender == .agent ? agentPointer : pointer).button(neutral(button), down: down, at: point)
    }
    static func mouseHeld(_ button: CGMouseButton) -> Bool { pointer.held(neutral(button)) }
    /// The controller's buttons and anything the Agent left down.
    static func releaseMouseButtons() { pointer.releaseButtons(); agentPointer.releaseButtons() }
    /// A relative step. `handoff`: whether pushing through the edge that faces the other Mac may hand the controller
    /// over (default: only the controller's own moves; an Agent move never does).
    static func moveCursor(dx: Double, dy: Double, as sender: Sender = .controller, handoff: Bool? = nil) {
        (sender == .agent ? agentPointer : pointer).move(dx: dx, dy: dy, crossing: handoff ?? (sender == .controller))
    }
    /// GO-1: to a point, as one relative step from where the cursor is (a drag walks there step by step at 120 Hz).
    static func moveCursor(to point: CGPoint, as sender: Sender = .controller, handoff: Bool? = nil) {
        (sender == .agent ? agentPointer : pointer).move(to: point, crossing: handoff ?? (sender == .controller))
    }

    /// Wheel pixels (`dy` > 0 shows what is further up). `at`: scroll there rather than under the cursor, delivered as
    /// `delivery` says.
    @discardableResult static func scroll(dx: Int32, dy: Int32, at point: CGPoint? = nil, as sender: Sender = .controller,
                                          delivery: ScrollDelivery = .atLocation) -> Bool {
        let output = sender == .agent ? agentPointer : pointer
        guard let point else { return output.scroll(dx: dx, dy: dy) }
        switch delivery {
        case .atLocation:
            return output.scroll(dx: dx, dy: dy, at: point)
        case .warpCursor:
            let back = cursorLocation()
            warp(point)
            defer { warp(back) }
            return output.scroll(dx: dx, dy: dy, at: point)
        }
    }

    static func shaped(_ x: Float, _ y: Float, dead: Float) -> (Double, Double) { shaped(x, y, .init(dead: dead)) }
    /// CFG-INPUT (design 4.2): a stick's push → speed. Inside `dead` nothing; the outer ring past `1 - outer` is full
    /// speed; a component under `axis` (of the push) is dropped, so a nearly straight push stays straight; the curve is
    /// `norm ^ exponent`. The shipped shape (no outer ring, no axis deadzone, exponent 2) is computed exactly as before.
    static func shaped(_ x: Float, _ y: Float, _ shape: Configuration.Parameters.StickShape) -> (Double, Double) {
        StickCurve.shaped(x, y, shape)   // XP-108: the curve is in DSRuntime (PointerOutput.swift), unchanged
    }

    static func keyPlan(_ key:DesktopInput.Key,configuration:Configuration = .builtIn) -> (CGKeyCode,CGEventFlags) {
        KeyTable.plan(key) {let plan=configuration.macros["cmd_grave"]!;return (plan.code,plan.flags)}   // AC-CORE: the table is in the library
    }
}

// MARK: - The App around DSRuntime's input coordinator


extension Desktop {
    /// What only this Mac can do for the input rules (DSApp's DesktopHosts.swift).
    static let parts: DeskParts = DeskParts(
        open: { MacroRunner.open($0) }, media: { $0.send() },
        lockScreen: { $0.send(code: 12, flags: [.maskCommand, .maskControl]) },   // ⌃⌘Q
        switchWindow: .absent(because: "macOS has a shortcut for it (⌘`), which the rules send as a key"),
        dictationAllowed: .here({ MicrophoneLock.canStartDictation(DualSenseHID.connection.transport) }),
        scrollBar: { MacScrollBar.read(at: $0, vertical: $1, $2) })
    static let host: InputHost = InputHost.app(parts, output: DualSenseHID.output, desk: { control })
    static let surroundings = InputSurroundings(foreground: MacForegroundApp.shared, session: MacSessionEvents.shared) { exited in
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { _ in exited() }
        return Cancellation { center.removeObserver(observer) }
    }
}

/// The front app by its bundle identifier; one without a bundle has no name here (`MacForegroundApp` gives its path).
struct BundledForeground: ForegroundApp {
    private func named(_ app: NSRunningApplication?) -> RunningApp? { app.flatMap { $0.bundleIdentifier == nil ? nil : MacForegroundApp.app($0) } }
    var current: RunningApp? { named(NSWorkspace.shared.frontmostApplication) }
    func onChange(_ changed: @escaping (RunningApp?) -> Void) -> Cancellation {
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            changed(named(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication))
        }
        return Cancellation { center.removeObserver(observer) }
    }
}

extension InputCoordinator.Target {
    /// The front process, told apart from a later one with the same number by when it was launched.
    static func current() -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated, let date = app.launchDate else { return nil }
        return .init(pid: app.processIdentifier, launch: date.timeIntervalSince1970)
    }
}

extension InputCoordinator {
    /// The App's coordinator: this Mac's keyboard, front application and session, each replaceable by a test.
    convenience init(configuration: Configuration = .builtIn, keyboard: KeyboardOutput? = nil, target: (() -> Target?)? = nil,
                     sessionAvailable: @escaping () -> Bool = { SessionAvailability.shared.allowed }, notifications: Bool = true,
                     optionsScheduler: ConnectionScheduler = .live, readOptions: (() -> DesktopInput.Snapshot?)? = nil) {
        self.init(configuration: configuration,
                  keyboard: keyboard ?? KeyboardOutput(configuration: configuration, post: { try Desktop.submit($0, permitted: sessionAvailable) }),
                  host: Desktop.host, surroundings: notifications ? Desktop.surroundings : nil,
                  target: target ?? { Target.current() }, sessionAvailable: sessionAvailable,
                  optionsScheduler: optionsScheduler, readOptions: readOptions)
    }
}
