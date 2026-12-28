// PICK-PAD (design §2.2, §2.5) / PICK-EGO (refactor-design §二, spec 03): the AX adapter's session and its reads.
// Lives on the AX thread (`executor`): every method hops there, every completion is called there (the caller hops back
// to main). Holds the AX objects of the open session, so the main thread only ever sees `PickSnapshot`s and identities.
//
// Reading never changes the app: `prepare` (called by `open`, the target binding) is the only attribute writer, and
// it is reported. Actions are in AXPerform.swift / AXEnterText.swift, the hit test in AXHitTest.swift.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class AXSource<T: AXTransport> {
    package struct Timing: Equatable {
        /// After an AX notification, wait this long for more before reading again (design: "约 0.15 s").
        package var debounce = 0.15
        /// The first read found nothing or only window-frame buttons (the app still building its tree): read again after this.
        package var retry = 0.3
        /// After a context menu was asked for: look for it this often, this long.
        package var menuPoll = 0.05, menuWait = 0.3
        /// Settle window after writing `AXValue` directly so async inputs commit before deciding whether keyboard typing is needed.
        package var axWriteSettlePoll = 0.04, axWriteSettleWait = 0.0
        /// Settle window after posting keyboard events before final `AXValue` readback.
        package var inputVerifyPoll = 0.04, inputVerifyDelay = 0.0
    }
    package typealias Outcome = PickOutcome

    package static var sessionNotifications: [UINotification] {
        [.focusedElementChanged, .created, .destroyed, .menuOpened, .menuClosed, .windowMoved, .windowResized, .focusedWindowChanged,
         .mainWindowChanged, .layoutChanged, .selectedChildrenChanged, .selectedRowsChanged, .rowCountChanged]
    }
    /// While any app is in front: tells when it gets (or changes) a window, so "can it be picked" stays current.
    package static var frontNotifications: [UINotification] { [.focusedWindowChanged, .mainWindowChanged, .windowCreated, .destroyed] }
    /// The app-level attribute a web engine (Electron / Chromium) exposes to turn its accessibility tree on.
    package static var manualAccessibility: UIAttribute { .manualAccessibility }

    package let transport: T
    package let reader: AXReader<T>
    package let executor: PickExecutor
    package var timing = Timing()
    /// The app embeds a web engine (bundle carries its framework): its accessibility tree is off until switched on.
    /// Also detected by capability: the app element exposes a settable `AXManualAccessibility`.
    package var chromium: (ProcessID) -> Bool = { _ in false }
    /// An app as the system names it (name, bundle id and path), for the cover check (`pointOwner`).
    package var appIdentity: (ProcessID) -> PickPointApp? = { PickPointApp(pid: $0) }
    /// A menu is asked for with a right click, as people do there: nothing went wrong when it was one (XP-305, Windows).
    package var menuByClick = false
    /// A synthesized click at a global point (right: a right click), the cursor put back after. AX thread.
    package var click: (CGPoint, Bool) -> Void = { _, _ in }
    /// Optional completion-bearing click hook so live main-thread `CGEvent` posting completes before `AXSource` continues.
    package var clickAsync: ((CGPoint, Bool, @escaping () -> Void) -> Void)? = nil
    /// Enters text into the newly focused input field (`text`, `mode`, `collapseSelection`). AX thread.
    package var enterText: (String, PickTextMode, Bool) -> Void = { _, _, _ in }
    /// Optional completion-bearing text hook so live main-thread `CGEvent` posting completes before verification timers start.
    package var enterTextAsync: ((String, PickTextMode, Bool, @escaping () -> Void) -> Void)? = nil
    /// The session changed by itself (notifications, debounced): a new read. AX thread.
    package var onRefresh: (PickSnapshot) -> Void = { _ in }
    /// The front app's windows changed: check again whether it can be picked. AX thread.
    package var onFrontChanged: (ProcessID) -> Void = { _ in }

    /// Apps whose switches were set (once each, for the app's lifetime).
    package private(set) var switched: Set<ProcessID> = []
    private var generation = 0

    /// The open session. AX thread only (the action extensions in the other files of this folder use it too).
    package struct Session {
        package let pid: ProcessID, bundle: String?
        package var window: T.Node
        package var windowSource: String?
        package var menu: T.Node?
        package var screens: [CGRect]
        package var identities: [T.Node: Int] = [:]
        package var found: [Int: AXReader<T>.Found] = [:]
        package var watch: AnyObject?
        package var pending = 0
        package var debounceInFlight = false
        package var recheckWindow = false
        /// A press may have opened a menu: the next read looks for one and, when found, reads it (reported).
        package var checkOpenMenuOnNextRead = false
        package var agentOpenedMenu = false
    }
    package var session: Session?
    private var nextIdentity = 1
    private var front: (pid: ProcessID, watch: AnyObject?)?

    package var isMutating: Bool { session?.debounceInFlight == true }

    package init(transport: T, executor: PickExecutor, reader: AXReader<T>? = nil) {
        self.transport = transport; self.executor = executor
        self.reader = reader ?? AXReader(transport: transport)
    }

    // MARK: can it be picked

    /// A focused (or main) window with a size: there is something to read.
    package func checkPickable(_ pid: ProcessID, _ done: @escaping (Bool) -> Void) {
        executor.async { [self] in done(window(of: pid) != nil) }
    }

    /// Watches the front app's windows (replacing the previous app's watch).
    package func watchFront(_ pid: ProcessID?) {
        executor.async { [self] in
            if let old = front, old.pid == pid { return }
            if let token = front?.watch { transport.unwatch(token) }
            front = nil
            guard let pid else { return }
            let token = transport.watch(process: pid, node: transport.application(pid), notifications: Self.frontNotifications) { [weak self] _ in
                self?.onFrontChanged(pid)
            }
            front = (pid, token)
        }
    }

    /// The window to read: focused, else main, else any sized window (background apps often report neither).
    /// `source` is nil for the focused window, else `"main"` / `"other"`, so the read can say which it used.
    package func window(of pid: ProcessID) -> (node: T.Node, source: String?)? {
        let app = transport.application(pid)
        func sized(_ node: T.Node) -> Bool { (try? transport.info(node))?.frame.map { $0.width > 0 && $0.height > 0 } ?? false }
        for (attribute, source) in [(UIAttribute.focusedWindow, nil), (.mainWindow, "main")] as [(UIAttribute, String?)] {
            if let window = try? transport.element(app, attribute), sized(window) { return (window, source) }
        }
        if let window = ((try? transport.elements(app, .windows)) ?? []).first(where: sized) { return (window, "other") }
        return nil
    }

    // MARK: prepare (the only writer)

    /// Whether the app's accessibility tree has to be switched on and has not been yet. Reads only.
    package func needsPrepare(_ pid: ProcessID) -> Bool {
        guard !switched.contains(pid) else { return false }
        if chromium(pid) { return true }
        return (try? transport.isSettable(transport.application(pid), Self.manualAccessibility)) == true
    }

    /// Switches a web-engine app's accessibility tree on (`AXManualAccessibility`, `AXEnhancedUserInterface`), once per
    /// app. The adapter's only attribute write outside actions; `open` calls it, and callers may bind a target with it.
    package func prepare(pid: ProcessID, _ done: @escaping (PickPrepareResult) -> Void) {
        executor.async { [self] in done(prepareNow(pid)) }
    }

    package func prepareNow(_ pid: ProcessID) -> PickPrepareResult {
        if switched.contains(pid) { return .alreadyDone }
        guard needsPrepare(pid) else { return .notNeeded }
        let app = transport.application(pid)
        let manual = transport.setBool(app, Self.manualAccessibility, true)
        let enhanced = transport.setBool(app, .enhancedUserInterface, true)
        switched.insert(pid)
        return .switched(accepted: manual && enhanced)
    }

    // MARK: text

    /// Reads structured visible text from `pid`'s window without changing the active pick session. Never writes.
    package func readText(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int)?) -> Void) {
        readTextWithScroll(pid: pid, screens: screens) { res in done(res.map { ($0.0, $0.1) }) }
    }

    package func readTextWithScroll(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int, Double?)?) -> Void) {
        readTextReport(pid: pid, screens: screens) { done($0.map { ($0.lines, $0.panelLines, $0.scrollVertical) }) }
    }

    /// One text read, with what the caller must say about it.
    package struct TextRead {
        package var lines: [CLIPickTextLine]
        package var panelLines: Int
        package var scrollVertical: Double?
        /// The app's accessibility tree has not been switched on (`prepare` not done): the text may be missing.
        package var needsPrepare: Bool
        package var windowSource: String?
        /// Nodes that did not answer (their text is missing), and whether the line / node / time cap cut the read short.
        package var droppedSubtrees = 0
        package var truncated = false
    }

    /// `readTextWithScroll` with the facts around it. nil: no window to read.
    package func readTextReport(pid: ProcessID, screens: [CGRect], _ done: @escaping (TextRead?) -> Void) {
        executor.async { [self] in
            guard let (root, source) = window(of: pid) else { done(nil); return }
            let walk = reader.textWalk(root: root, screens: screens)
            done(TextRead(lines: walk.lines, panelLines: walk.panelLines, scrollVertical: walk.scrollVertical,
                          needsPrepare: needsPrepare(pid), windowSource: source,
                          droppedSubtrees: walk.droppedSubtrees, truncated: walk.stopped))
        }
    }

    // MARK: session

    /// Binds `pid` as the target: `prepare`s it (the switch, reported in `stats.switched`), reads its window, reads
    /// again after `retry` when nothing (or only window-frame buttons) was found, then follows the app's notifications.
    /// nil: no window to read.
    package func open(pid: ProcessID, bundle: String?, screens: [CGRect], _ done: @escaping (PickSnapshot?) -> Void) {
        executor.async { [self] in
            end()
            let prepared = prepareNow(pid)
            guard let (window, source) = window(of: pid) else { done(nil); return }
            session = Session(pid: pid, bundle: bundle, window: window, windowSource: source, screens: screens)
            let didSwitch: Bool, refused: Bool
            if case .switched(let accepted) = prepared { didSwitch = accepted; refused = !accepted } else { didSwitch = false; refused = false }
            // A freshly switched web engine builds its tree over a few hundred ms: one more read for it.
            readUntilContent(pid: pid, reads: didSwitch || refused ? 3 : 2, attempt: 1) { snapshot in
                var snapshot = snapshot
                snapshot.stats.switched = didSwitch
                snapshot.stats.switchRefused = refused
                self.begin(); done(snapshot)
            }
        }
    }

    /// Reads; when nothing with content was found, reads again after `retry`, up to `reads` reads. The last read is
    /// used as it is, and says so (`stats.acceptedPending`).
    private func readUntilContent(pid: ProcessID, reads: Int, attempt: Int, _ done: @escaping (PickSnapshot) -> Void) {
        var snapshot = read()
        snapshot.stats.retried = attempt > 1
        let empty = snapshot.elements.isEmpty || snapshot.contentPending
        if !empty { done(snapshot); return }
        if attempt >= reads { snapshot.stats.acceptedPending = true; done(snapshot); return }
        executor.after(timing.retry) { [self] in
            guard session?.pid == pid else { return }
            readUntilContent(pid: pid, reads: reads, attempt: attempt + 1, done)
        }
    }

    private func begin() {
        guard var s = session else { return }
        s.watch = transport.watch(process: s.pid, node: transport.application(s.pid), notifications: Self.sessionNotifications) { [weak self] name in
            self?.changed(name)
        }
        session = s
    }

    /// A notification: read again once they stop for `debounce`.
    private func changed(_ notification: UINotification? = nil) {
        guard var current = session else { return }
        if notification == .focusedWindowChanged || notification == .mainWindowChanged {
            current.recheckWindow = true
        }
        current.pending += 1
        current.debounceInFlight = true
        session = current
        let ticket = current.pending
        executor.after(timing.debounce) { [self] in
            guard var s = session, s.pending == ticket else { return }
            s.debounceInFlight = false
            session = s
            onRefresh(read())
        }
    }

    /// An explicit read now (after a scroll burst or before a two-phase Agent pick). Never writes: a target not yet
    /// `prepare`d stays as it is.
    package func refresh(screens: [CGRect]? = nil, _ done: @escaping (PickSnapshot?) -> Void) {
        executor.async { [self] in
            guard session != nil else { done(nil); return }
            if let screens { session?.screens = screens }
            session?.recheckWindow = true
            done(read())
        }
    }

    /// Lightweight single-element probe: verifies `identity` still lives in the current front window and refreshes its
    /// rect in one AX call instead of walking the window. nil when it cannot be used (`probeResult` says why).
    package func probe(_ identity: Int, _ done: @escaping (PickRect?) -> Void) {
        probeResult(identity) { result in
            if case .live(let rect) = result { done(rect) } else { done(nil) }
        }
    }

    package func probeResult(_ identity: Int, _ done: @escaping (PickProbe) -> Void) {
        executor.async { [self] in done(probeNow(identity)) }
    }

    private func probeNow(_ identity: Int) -> PickProbe {
        guard let s = session, let found = s.found[identity] else { return .unknownIdentity }
        if s.menu == nil, window(of: s.pid)?.node != s.window { return .windowChanged }
        guard let info = try? transport.info(found.node) else { return .gone }
        if info.enabled == false { return .disabled }
        guard let seen = visible(info.frame, in: s.screens) else { return .outOfSight }
        session?.found[identity]?.rect = seen
        return .live(PickRect(seen))
    }

    /// The part of `frame` on the screens, when at least 6 × 6 points.
    package func visible(_ frame: CGRect?, in screens: [CGRect]) -> CGRect? {
        guard let frame, frame.width >= 6, frame.height >= 6 else { return nil }
        let union = screens.reduce(CGRect.null) { $0.union($1) }
        let seen = union.isNull ? frame : frame.intersection(union)
        return !seen.isNull && seen.width >= 6 && seen.height >= 6 ? seen : nil
    }

    package func close() { executor.async { [self] in end() } }

    private func end() {
        if let token = session?.watch { transport.unwatch(token) }
        session = nil
    }

    // MARK: read

    /// Which root this read uses, and what changed about it since the last read (reported in the stats).
    private struct Rooting { var preRead: AXReader<T>.Result?; var leftMenu = false; var rootedAtMenu = false }

    /// The menu an Agent press opened has closed: back to the window. A press asked to look for a menu and one is open
    /// with items: read the menu instead of the window. Both are reported, never silent.
    private func reroot(_ s: inout Session) -> Rooting {
        var rooting = Rooting()
        if s.agentOpenedMenu, let current = s.menu, menu(of: s.pid) != current {
            s.menu = nil; s.agentOpenedMenu = false; rooting.leftMenu = true
        }
        if s.checkOpenMenuOnNextRead {
            s.checkOpenMenuOnNextRead = false
            if s.menu == nil, let opened = menu(of: s.pid) {
                let candidate = reader.read(root: opened, screens: s.screens)
                if !candidate.found.isEmpty {
                    s.menu = opened; s.agentOpenedMenu = true
                    rooting.preRead = candidate; rooting.rootedAtMenu = true
                }
            }
        }
        if s.recheckWindow {
            s.recheckWindow = false
            if s.menu == nil, let current = window(of: s.pid) { s.window = current.node; s.windowSource = current.source }
        }
        return rooting
    }

    package func read() -> PickSnapshot {
        guard var s = session else { return PickSnapshot(pid: 0, generation: 0, window: .null, elements: [], identities: [], stats: .init()) }
        let rooting = reroot(&s)
        let result = rooting.preRead ?? reader.read(root: s.menu ?? s.window, screens: s.screens)
        generation += 1
        var elements: [PickElement] = [], identities: [Int] = [], focused: Int?
        s.found = [:]
        for (i, found) in result.found.enumerated() {
            let identity: Int
            if let known = s.identities[found.node] { identity = known } else {
                identity = nextIdentity; nextIdentity += 1; s.identities[found.node] = identity
            }
            s.found[identity] = found
            elements.append(PickElement(id: "\(generation):\(i)", kind: found.kind, label: found.label, rect: PickRect(found.rect), actions: found.actions, valuePreview: found.valuePreview, fullValue: found.fullValue, state: found.state))
            identities.append(identity)
            if found.focused, focused == nil { focused = i }
        }
        var stats = result.stats
        stats.windowSource = s.menu == nil ? s.windowSource : nil
        stats.leftMenu = rooting.leftMenu
        if s.agentOpenedMenu, let menu = s.menu {
            stats.rootedAtMenu = true
            stats.menuTitle = (try? transport.info(menu))?.title.map(PickElement.clip).flatMap { $0.isEmpty ? nil : $0 }
        }
        session = s
        return PickSnapshot(pid: s.pid, bundle: s.bundle, generation: generation, window: result.frame, elements: elements,
                            identities: identities, focused: focused, stats: stats, menu: s.menu != nil,
                            scrollVertical: result.scrollVertical, notices: result.notices,
                            contentPending: s.menu == nil && result.contentPending)
    }

    // MARK: menus

    /// Where a context menu turns up: under the app, under the system-wide focus (web-engine menus are native
    /// `NSMenu`s), or under a menu bar item that is open.
    package func menu(of pid: ProcessID) -> T.Node? {
        func isMenu(_ node: T.Node) -> Bool {
            guard let info = try? transport.info(node), info.role == .menu else { return false }
            return (info.frame.map { $0.width > 0 && $0.height > 0 }) ?? true
        }
        let app = transport.application(pid)
        if let children = (try? transport.info(app))?.children, let menu = children.first(where: isMenu) { return menu }
        var node = try? transport.systemFocused()
        for _ in 0..<4 {
            guard let current = node else { break }
            if isMenu(current) { return current }
            node = try? transport.element(current, .parent)
        }
        if let bar = try? transport.element(app, .menuBar), let items = (try? transport.info(bar))?.children {
            for item in items where ((try? transport.number(item, .selected)) ?? nil) == 1 {
                if let menu = (try? transport.info(item))?.children.first(where: isMenu) { return menu }
            }
        }
        return nil
    }
}
