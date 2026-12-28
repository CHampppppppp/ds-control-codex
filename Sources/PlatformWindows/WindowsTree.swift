// The Windows interface tree (XP-305; design.md §3.6): PAL's `UITreeTransport` over UI Automation. What it is built on was
// measured in XP-011: a window is read whole, only what is on screen, in one round trip; Chromium builds a page's tree
// when it is first asked; an item of a list is pressed by selecting it.
//
// An answer is good for the piece of work it was read in: the next one asks again, and so does anything read after acting.
// Everything on the tree's thread. Frames are pixels of the desktop, as everywhere on Windows.
import CWinShim
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsTree: UITreeTransport {
    /// An element, or something the vocabulary has and UI Automation does not: the program, the scroll area around a
    /// page, a scroll bar.
    public final class Node: Hashable {
        enum Part: Hashable { case element, application(ProcessID), scrollArea, vertical, horizontal }
        let part: Part, id: [Int32]
        fileprivate let element: UnsafeMutableRawPointer?, window: HWND?
        fileprivate var facts: Facts?, children: [Node] = [], turn = 0
        /// Whose window it was found in, for one found by its place.
        fileprivate var owner: ProcessID?
        fileprivate init(_ part: Part, id: [Int32] = [], element: UnsafeMutableRawPointer? = nil, window: HWND? = nil) {
            self.part = part; self.id = id; self.element = element; self.window = window
        }
        deinit { if part == .element { ds5_tree_release(element) } }
        /// The same element of the same window has the same id for as long as it lives.
        public static func == (a: Node, b: Node) -> Bool { a === b || (a.part == b.part && a.id == b.id && (!a.id.isEmpty || a.element == b.element)) }
        public func hash(into hasher: inout Hasher) { hasher.combine(part); hasher.combine(id) }
    }
    /// UI Automation's control types.
    enum Control: Int32 {
        case button = 50000, calendar, checkBox, comboBox, edit, hyperlink, image, listItem, list, menu, menuBar, menuItem, progressBar, radioButton, scrollBar,
             slider, spinner, statusBar, tab, tabItem, text, toolBar, toolTip, tree, treeItem, custom, group, thumb, dataGrid, dataItem, document, splitButton,
             window, pane, header, headerItem, table, titleBar, separator, semanticZoom, appBar
    }
    struct Facts {
        var type: Control?, frame = CGRect.zero, flags: UInt32 = 0, toggle = 0, process: ProcessID = 0
        var range = 0.0, scrollV = 0.0, scrollH = 0.0
        var name = "", value = "", help = "", automation = ""
        func has(_ flag: Int) -> Bool { flags & UInt32(flag) != 0 }
    }

    private let thread: WindowsTreeThread
    private var tree: UnsafeMutableRawPointer?, acted = 0
    private var turn: Int { thread.turn + acted }
    /// Windows of a web engine that have shown a page: they need no more waking.
    private var awake: Set<Int> = []
    /// How often a web engine's window is asked again for its page, and for how long.
    static let wakeEvery = 0.1, wakeFor = 1.0

    /// The thread's own tree; every other call is made on it.
    public init(thread: WindowsTreeThread) {
        self.thread = thread
        thread.async { [self] in
            if ds5_tree_open(&tree) != 0 { tree = nil }
        }
    }

    public func setDefaultTimeout(_ seconds: Float) {
        guard let tree else { return }
        // The second bounds one trip of a query, not the query.
        ds5_tree_timeouts(tree, UInt32(seconds * 1000), 2000)
    }

    // MARK: Reading

    private final class Gathered { var nodes: [(node: Node, depth: Int)] = [] }
    private static let gather: ds5_tree_visitor = { context, element, depth, given in
        guard let context, let given = given?.pointee else { return }
        func text(_ pointer: UnsafePointer<wchar_t>?) -> String { pointer.map { String(decodingCString: $0, as: UTF16.self) } ?? "" }
        let id = given.id_count > 0 ? Array(UnsafeBufferPointer(start: given.id, count: Int(given.id_count))) : []
        let node = Node(.element, id: id, element: element)
        node.facts = Facts(type: Control(rawValue: given.type), frame: CGRect(x: Double(given.left), y: Double(given.top), width: Double(given.right - given.left), height: Double(given.bottom - given.top)),
                           flags: given.flags, toggle: Int(given.toggle), process: given.process, range: given.range, scrollV: given.scroll_v, scrollH: given.scroll_h,
                           name: text(given.name), value: text(given.value), help: text(given.help), automation: text(given.automation_id))
        Unmanaged<Gathered>.fromOpaque(context).takeUnretainedValue().nodes.append((node, Int(depth)))
    }
    private func ask(_ call: (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int32) throws -> [(node: Node, depth: Int)] {
        guard let tree else { throw UITreeError.failed }
        let gathered = Gathered()
        let result = call(tree, Unmanaged.passUnretained(gathered).toOpaque())
        if result != 0 { throw UInt32(bitPattern: result) == 0x8013_1505 ? UITreeError.timeout : UITreeError.failed }
        return gathered.nodes
    }

    /// `node` as it is now, with all below it.
    private func fill(_ node: Node) throws {
        guard node.turn != turn else { return }
        var found = try read(node)
        guard !found.isEmpty else { throw UITreeError.failed }
        if let window = node.window, Self.isChromium(window), !awake.contains(Int(bitPattern: window)) {
            let start = GetTickCount64()
            while !found.contains(where: { $0.node.facts!.type == .document }), Double(GetTickCount64() - start) / 1000 < Self.wakeFor {
                Sleep(DWORD(Self.wakeEvery * 1000))
                found = try read(node)
                guard !found.isEmpty else { throw UITreeError.failed }
            }
            awake.insert(Int(bitPattern: window))
        }
        var above: [Node] = []
        for (index, (read, depth)) in found.enumerated() {
            let own = index == 0 ? node : read
            if index == 0 { node.facts = read.facts; node.children = [] }
            own.turn = turn
            above.removeLast(above.count - min(above.count, depth))
            above.last?.children.append(own)
            // The box one writes into is a part of its own in most; a page's is the whole.
            if read.facts!.type == .edit, above.last?.facts?.type == .comboBox { above.last!.facts!.flags |= UInt32(DS5_TREE_TEXT) }
            above.append(own)
        }
    }
    private func read(_ node: Node) throws -> [(node: Node, depth: Int)] {
        if let window = node.window { return try ask { ds5_tree_read_window($0, UnsafeMutableRawPointer(window), Self.gather, $1) } }
        return try ask { ds5_tree_read_element($0, node.element, Self.gather, $1) }
    }

    public func application(_ process: ProcessID) -> Node { Node(.application(process)) }

    public func info(_ node: Node) throws -> UINodeInfo<Node> {
        switch node.part {
        case .application(let process):
            return UINodeInfo(role: .application, children: Self.windows(of: process).filter { !$0.ordinary }.compactMap { menu(in: $0.window) })
        case .vertical, .horizontal:
            return UINodeInfo(role: .scrollBar, numericValue: try number(node, .value))
        case .scrollArea:
            let page = node.children[0]
            try fill(page)
            return UINodeInfo(role: .scrollArea, frame: page.facts!.frame, children: [page], enabled: true)
        case .element:
            try fill(node)
            let facts = node.facts!, role = Self.role(facts)
            var info = UINodeInfo<Node>(role: role, subrole: Self.subrole(facts), frame: facts.frame.width > 0 && facts.frame.height > 0 ? facts.frame : nil)
            // The arrows and the thumb of a scroll bar are nothing to pick: one scrolls.
            info.children = role == .scrollBar ? [] : node.children.map { child in
                // A page scrolls by itself; elsewhere what scrolls is around what it scrolls.
                guard Self.role(child.facts!) == .webArea, Self.scrolls(child.facts!) else { return child }
                let area = Node(.scrollArea, id: child.id, element: child.element)
                area.children = [child]
                return area
            }
            info.title = facts.name
            info.help = facts.help.isEmpty ? nil : facts.help
            info.enabled = facts.has(DS5_TREE_ENABLED)
            info.focused = facts.has(DS5_TREE_FOCUSED)
            switch role {
            case .staticText: info.value = facts.name
            case .textField, .textArea, .comboBox, .popUpButton: if facts.has(DS5_TREE_VALUE) { info.value = facts.value }
            case .checkBox: info.numericValue = Double(facts.toggle)
            case .radioButton: info.numericValue = facts.has(DS5_TREE_SELECTED) ? 1 : 0
            default: if facts.has(DS5_TREE_RANGE) { info.numericValue = facts.range }
            }
            if facts.has(DS5_TREE_SELECTABLE) { info.selected = facts.has(DS5_TREE_SELECTED) }
            return info
        }
    }

    /// The facts as last read; read now when there are none.
    private func facts(_ node: Node) throws -> Facts {
        if node.facts == nil || node.turn != turn { try fill(node) }
        return node.facts!
    }

    public func actions(_ node: Node) throws -> [UIAction] {
        guard node.part == .element else { return [] }
        let facts = try facts(node)
        var actions: [UIAction] = []
        if !Self.presses(facts).isEmpty { actions.append(.press) }
        if facts.has(DS5_TREE_RANGE), !facts.has(DS5_TREE_READ_ONLY) { actions += [.increment, .decrement] }
        // Every one of these may have a menu; whether it has shows when it is asked for.
        if Self.mayHaveMenu.contains(Self.role(facts)) { actions.append(.showMenu) }
        return actions
    }
    public func isSettable(_ node: Node, _ attribute: UIAttribute) throws -> Bool {
        guard node.part == .element else { return false }
        let facts = try facts(node)
        switch attribute {
        case .focused: return facts.has(DS5_TREE_FOCUSABLE)
        case .value: return facts.has(DS5_TREE_VALUE) && !facts.has(DS5_TREE_READ_ONLY)
        default: return false
        }
    }
    public func element(_ node: Node, _ attribute: UIAttribute) throws -> Node? {
        if case .application(let process) = node.part {
            let windows = Self.windows(of: process)
            switch attribute {
            case .focusedWindow: return GetForegroundWindow().flatMap { front in windows.first { $0.window == front } }.map { Self.node($0.window) }
            case .mainWindow: return windows.first { $0.ordinary && !IsIconic($0.window) }.map { Self.node($0.window) }
            default: return nil
            }
        }
        switch attribute {
        case .verticalScrollBar, .horizontalScrollBar:
            let scrolled = node.part == .scrollArea ? node.children[0] : node, facts = try facts(scrolled), vertical = attribute == .verticalScrollBar
            guard facts.has(vertical ? DS5_TREE_SCROLL_V : DS5_TREE_SCROLL_H) else { return nil }
            let bar = Node(vertical ? .vertical : .horizontal, id: scrolled.id, element: scrolled.element)
            bar.children = [scrolled]
            return bar
        case .parent:
            guard node.part == .element, let element = node.element ?? (try? read(node).first?.node.element) else { return nil }
            let above = try ask { ds5_tree_parent($0, element, Self.gather, $1) }.first?.node
            // The desktop is above every window, and reading it is reading all of them.
            return above?.id == [42, Int32(truncatingIfNeeded: Int(bitPattern: GetDesktopWindow()))] ? nil : above
        default: return nil
        }
    }
    public func elements(_ node: Node, _ attribute: UIAttribute) throws -> [Node] {
        guard case .application(let process) = node.part, attribute == .windows else { return [] }
        return Self.windows(of: process).filter { $0.ordinary && !IsIconic($0.window) }.map { Self.node($0.window) }
    }
    public func number(_ node: Node, _ attribute: UIAttribute) throws -> Double? {
        switch (node.part, attribute) {
        case (.vertical, .value): return try facts(node.children[0]).scrollV / 100
        case (.horizontal, .value): return try facts(node.children[0]).scrollH / 100
        case (.element, .selected): return try facts(node).has(DS5_TREE_SELECTED) ? 1 : 0
        default: return nil
        }
    }
    /// The text cursor of what has the keyboard, or the box of that when it does not say; on the tree's thread.
    public func caret() -> (rect: CGRect, exact: Bool)? {
        guard let tree else { return nil }
        var r = [Double](repeating: 0, count: 4)
        let found = ds5_tree_caret(tree, &r)
        return found == 0 ? nil : (CGRect(x: r[0], y: r[1], width: r[2], height: r[3]), found == 2)
    }
    public func systemFocused() throws -> Node? { try ask { ds5_tree_focused($0, Self.gather, $1) }.first?.node }
    public func element(at point: CGPoint) throws -> Node? {
        let node = try ask { ds5_tree_at($0, Int32(point.x.rounded(.down)), Int32(point.y.rounded(.down)), Self.gather, $1) }.first?.node
        // A page inside a program is another process, in the program's window.
        node?.owner = Self.owner(at: point)
        return node
    }
    /// Where what lies at `point` is scrolled to, 0 to 1 along one axis: of the innermost part that scrolls that way. nil: nothing does.
    /// Asked every 80 ms: only the parts at that place are read, one at a time, never what is in them.
    public func scrolled(at point: CGPoint, vertical: Bool) -> Double? {
        var node = try? element(at: point)
        for _ in 0..<40 {
            guard let here = node, let facts = here.facts else { return nil }
            if facts.has(vertical ? DS5_TREE_SCROLL_V : DS5_TREE_SCROLL_H) { return (vertical ? facts.scrollV : facts.scrollH) / 100 }
            node = try? element(here, .parent)
        }
        return nil
    }
    public func process(of node: Node) -> ProcessID? {
        if let owner = node.owner { return owner }
        guard node.part == .element, let process = node.facts?.process ?? (try? facts(node))?.process, process > 0 else { return nil }
        return process
    }
    public func hasNonEmptySelection(_ node: Node) -> Bool? {
        guard node.part == .element, let element = node.element else { return nil }
        let answer = ds5_tree_has_selection(element)
        return answer < 0 ? nil : answer == 1
    }

    // MARK: Acting

    /// What was read before is not what is there after.
    private func act(_ node: Node, _ work: (UnsafeMutableRawPointer) -> Int32) -> Bool {
        defer { acted += 1 }
        return node.part == .element && node.element.map { work($0) == 0 } ?? false
    }
    public func setBool(_ node: Node, _ attribute: UIAttribute, _ value: Bool) -> Bool {
        if case .application(let process) = node.part, value, attribute == .manualAccessibility || attribute == .enhancedUserInterface {
            // Asking is what builds a page's tree, and `fill` asks until there is one.
            return Self.windows(of: process).contains { $0.ordinary && (try? fill(Self.node($0.window))) != nil }
        }
        return attribute == .focused && value && act(node, ds5_tree_focus)
    }
    public func setString(_ node: Node, _ attribute: UIAttribute, _ value: String) -> Bool {
        attribute == .value && act(node) { ds5_tree_set_value($0, wide(value)) }
    }
    public func perform(_ node: Node, _ action: UIAction) -> Bool {
        guard node.part == .element, let facts = try? facts(node) else { return false }
        switch action {
        case .press: return act(node) { element in Self.presses(facts).contains { $0(element) == 0 } ? 0 : -1 }
        case .increment, .decrement: return act(node) { ds5_tree_step($0, action == .increment ? 1 : -1) }
        case .showMenu: return act(node, facts.has(DS5_TREE_EXPAND) && Self.role(facts) == .menuButton ? ds5_tree_expand : ds5_tree_context_menu)
        default: return false
        }
    }

    // MARK: Vocabulary

    private static let mayHaveMenu: Set<UIRole> = [.button, .menuButton, .link, .textField, .textArea, .row, .cell, .tab]
    private static func scrolls(_ facts: Facts) -> Bool { facts.has(DS5_TREE_SCROLL_V) || facts.has(DS5_TREE_SCROLL_H) }

    /// How it is pressed, the first that works. An item is selected, not opened (XP-011).
    private static func presses(_ facts: Facts) -> [(UnsafeMutableRawPointer?) -> Int32] {
        var ways: [(UnsafeMutableRawPointer?) -> Int32] = []
        if facts.has(DS5_TREE_INVOKE) { ways.append(ds5_tree_invoke) }
        if facts.has(DS5_TREE_TOGGLE) { ways.append(ds5_tree_toggle) }
        let item = [.listItem, .treeItem, .dataItem, .tabItem, .radioButton].contains(facts.type)
        if facts.has(DS5_TREE_SELECTABLE) { ways.insert(ds5_tree_select, at: item ? 0 : ways.count) }
        if facts.has(DS5_TREE_EXPAND) { ways.append(ds5_tree_expand) }
        return ways
    }

    static func role(_ facts: Facts) -> UIRole {
        let writable = facts.has(DS5_TREE_VALUE) && !facts.has(DS5_TREE_READ_ONLY)
        if facts.has(DS5_TREE_HEADING), [.text, .group].contains(facts.type) { return .heading }
        return switch facts.type {
        case .button: facts.has(DS5_TREE_EXPAND) && !facts.has(DS5_TREE_INVOKE) ? .menuButton : .button
        case .splitButton: .menuButton
        case .headerItem: .button
        case .checkBox: .checkBox
        case .radioButton: .radioButton
        case .comboBox: writable && facts.has(DS5_TREE_TEXT) ? .comboBox : .popUpButton
        case .edit: .textField
        // A page, or the text of an editor.
        case .document: writable ? .textArea : .webArea
        case .hyperlink: .link
        case .image: .image
        // An item that can be chosen; a point in a page's list is only text.
        case .listItem: facts.has(DS5_TREE_SELECTABLE) || facts.has(DS5_TREE_INVOKE) ? .row : .group
        case .treeItem, .dataItem: .row
        case .list: .list
        case .tree: .outline
        case .dataGrid, .table: .table
        case .menu: .menu
        case .menuBar: .menuBar
        case .menuItem: .menuItem
        case .progressBar: .valueIndicator
        case .scrollBar: .scrollBar
        case .slider: .slider
        case .spinner: .incrementor
        case .tab: .tabGroup
        case .tabItem: .tab
        case .text: .staticText
        case .toolBar: .toolbar
        case .window: .window
        case .separator: .splitter
        case .pane: scrolls(facts) ? .scrollArea : .group
        case .group, .custom, .statusBar, .titleBar,
             .header, .toolTip, .appBar: .group
        default: .unknown
        }
    }
    static func subrole(_ facts: Facts) -> UISubrole? {
        if facts.has(DS5_TREE_PASSWORD) { return .secureTextField }
        if facts.has(DS5_TREE_DIALOG) { return .dialog }
        guard facts.type == .button else { return nil }
        // What the system's own title bar calls them, in every language.
        return switch facts.automation {
        case "Close": .closeButton
        case "Minimize": .minimizeButton
        case "Maximize", "Restore": .zoomButton
        default: nil
        }
    }

    // MARK: Windows

    private static func node(_ window: HWND) -> Node { Node(.element, id: [42, Int32(truncatingIfNeeded: Int(bitPattern: window))], window: window) }
    static func isChromium(_ window: HWND) -> Bool { className(window).hasPrefix("Chrome_WidgetWin_") }
    /// Whether one of its windows shows web pages (Chrome, Edge, Electron).
    public static func isChromium(_ process: ProcessID) -> Bool { windows(of: process).contains { isChromium($0.window) } }
    private static func className(_ window: HWND) -> String {
        var name = [WCHAR](repeating: 0, count: 128)
        let length = Int(GetClassNameW(window, &name, 128))
        return String(decoding: name.prefix(length), as: UTF16.self)
    }

    private final class Listed { var windows: [HWND] = [] }
    /// Those on screen, from the front; `ordinary` ones the user switches between, the others are menus, tips and the like.
    private static func windows(of process: ProcessID) -> [(window: HWND, ordinary: Bool)] {
        let listed = Listed()
        EnumWindows({ window, context in
            if let window, IsWindowVisible(window) { Unmanaged<Listed>.fromOpaque(UnsafeRawPointer(bitPattern: Int(context))!).takeUnretainedValue().windows.append(window) }
            return true
        }, LPARAM(Int(bitPattern: Unmanaged.passUnretained(listed).toOpaque())))
        return listed.windows.compactMap { window in
            guard owner(of: window) == process else { return nil }
            // A dialog is owned by its window, so it is not in the switcher; it has a title bar.
            let ordinary = ds5_window_listed(UnsafeMutableRawPointer(window)) != 0 || GetWindowLongW(window, GWL_STYLE) & LONG(WS_CAPTION) == LONG(WS_CAPTION)
            return (window, ordinary)
        }
    }
    /// The process of the application: the frame of a packaged one belongs to another.
    private static func owner(of window: HWND) -> ProcessID {
        var process: DWORD = 0
        GetWindowThreadProcessId(window, &process)
        guard className(window) == "ApplicationFrameWindow" else { return ProcessID(bitPattern: process) }
        let found = UnsafeMutablePointer<ds5_app>.allocate(capacity: 1)
        defer { found.deallocate() }
        return ds5_window_app(UnsafeMutableRawPointer(window), found) != 0 ? ProcessID(bitPattern: found.pointee.process) : ProcessID(bitPattern: process)
    }
    /// The application whose window is on top at a point, whatever that window is.
    public static func owner(at point: CGPoint) -> ProcessID? {
        guard let window = WindowFromPoint(POINT(x: LONG(point.x), y: LONG(point.y))), let root = GetAncestor(window, UINT(GA_ROOT)) else { return nil }
        return owner(of: root)
    }
    /// The menu a window without a title holds.
    private func menu(in window: HWND) -> Node? {
        let root = Self.node(window)
        guard (try? fill(root)) != nil else { return nil }
        var level = [root]
        for _ in 0..<8 {
            if let menu = level.first(where: { $0.facts.map(Self.role) == .menu }) { return menu }
            level = level.flatMap(\.children)
        }
        return nil
    }

    // MARK: Changes

    private final class Watch {
        let process: ProcessID, wanted: Set<UINotification>, handler: (UINotification) -> Void
        var hooks: [HWINEVENTHOOK] = []
        init(_ process: ProcessID, _ wanted: Set<UINotification>, _ handler: @escaping (UINotification) -> Void) { self.process = process; self.wanted = wanted; self.handler = handler }
    }
    /// The callback is a C function and finds them here; on the tree's thread, like everything.
    nonisolated(unsafe) private static var watches: [ObjectIdentifier: Watch] = [:]

    /// The system's own events, which every program causes, rather than UI Automation's: those make the program watched
    /// work for each one, and come on other threads.
    public func watch(process: ProcessID, node: Node, notifications: [UINotification], handler: @escaping (UINotification) -> Void) -> AnyObject? {
        let watch = Watch(process, Set(notifications), handler)
        for range in [EVENT_SYSTEM_FOREGROUND...EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_MENUPOPUPSTART...EVENT_SYSTEM_MENUPOPUPEND, EVENT_OBJECT_CREATE...EVENT_OBJECT_SELECTIONWITHIN,
                      EVENT_OBJECT_LOCATIONCHANGE...EVENT_OBJECT_LOCATIONCHANGE] {
            if let hook = SetWinEventHook(DWORD(range.lowerBound), DWORD(range.upperBound), nil, { hook, event, window, object, child, _, _ in
                WindowsTree.heard(hook, event, window, object, child)
            }, DWORD(bitPattern: process), 0, DWORD(WINEVENT_OUTOFCONTEXT)) { watch.hooks.append(hook) }
        }
        Self.watches[ObjectIdentifier(watch)] = watch
        return watch
    }
    public func unwatch(_ token: AnyObject) {
        guard let watch = Self.watches.removeValue(forKey: ObjectIdentifier(token)) else { return }
        for hook in watch.hooks { UnhookWinEvent(hook) }
    }
    private static func heard(_ hook: HWINEVENTHOOK?, _ event: DWORD, _ window: HWND?, _ object: LONG, _ child: LONG) {
        guard let window, let watch = watches.values.first(where: { $0.hooks.contains { $0 == hook } }) else { return }
        // The window itself, and one on its own, not a part of another.
        let whole = object == LONG(OBJID_WINDOW) && child == 0, top = whole && GetAncestor(window, UINT(GA_ROOT)) == window
        let what: UINotification? = switch Int32(event) {
        case EVENT_SYSTEM_FOREGROUND: .focusedWindowChanged
        case EVENT_SYSTEM_MENUPOPUPSTART: .menuOpened
        case EVENT_SYSTEM_MENUPOPUPEND: .menuClosed
        case EVENT_OBJECT_CREATE, EVENT_OBJECT_SHOW: top ? .windowCreated : .created
        case EVENT_OBJECT_DESTROY, EVENT_OBJECT_HIDE: .destroyed
        case EVENT_OBJECT_REORDER: .layoutChanged
        case EVENT_OBJECT_FOCUS: .focusedElementChanged
        case EVENT_OBJECT_SELECTION...EVENT_OBJECT_SELECTIONWITHIN: .selectedChildrenChanged
        // Also the pointer and the text cursor.
        case EVENT_OBJECT_LOCATIONCHANGE: top ? .windowMoved : nil
        default: nil
        }
        if let what, watch.wanted.contains(what) { watch.handler(what) }
    }
}
