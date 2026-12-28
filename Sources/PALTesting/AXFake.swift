// XP-113: a fake macOS accessibility tree behind PAL's `UITreeTransport`, for the pick reader's tests on every system.
// Moved from Tests/ds-padTests/AXFake.swift; the tests that build these trees did not change.
import Foundation
import DSBase
import PAL

/// PlatformMac's `MacAXVocabulary` rule, which this target cannot import: the AX name is the neutral one with `AX` in front.
package enum FakeAXNames {
    package static func ax<V: RawRepresentable>(_ value: V) -> String where V.RawValue == String { "AX" + value.rawValue }
    private static func bare(_ ax: String) -> String { ax.hasPrefix("AX") ? String(ax.dropFirst(2)) : ax }
    package static func role(_ ax: String) -> UIRole { UIRole(rawValue: bare(ax)) }
    package static func subrole(_ ax: String) -> UISubrole { UISubrole(rawValue: bare(ax)) }
    package static func action(_ ax: String) -> UIAction { UIAction(rawValue: bare(ax)) }
    package static func notification(_ ax: String) -> UINotification { UINotification(rawValue: bare(ax)) }
}

/// PICK-PAD: a fake AX tree for the reader and the source. Every call costs `cost` seconds of `now`, so the total
/// budget can be tested without waiting. XP-113: the tree is written, and what was asked of it recorded, in AX names, as
/// before; the interface it serves is PAL's neutral one, mapped at each call by the rule of PlatformMac's
/// `MacAXVocabulary` (the AX name is the neutral one with `AX` in front), so the fake builds on every system.
package final class AXFake: UITreeTransport {
    package typealias Node = Int
    package init() {}
    package struct Item {
        package var role: String
        package var subrole: String? = nil
        package var frame: CGRect?
        package var children: [Int] = []
        package var title: String?, description: String?, value: String?
        package var numericValue: Double? = nil
        package var placeholder: String? = nil
        package var help: String? = nil
        package var enabled: Bool? = true
        package var focused = false
        package var selected: Bool? = nil
        package var actions: [String] = []
        package var focusSettable = false
        package var valueSettable = false
        /// Other attributes this node reports as settable (e.g. an app's `AXManualAccessibility`).
        package var settable: Set<String> = []
        /// The app does not answer for this node.
        package var timeout = false
        package var number: [String: Double] = [:]
        package var links: [String: Int] = [:]
        package var lists: [String: [Int]] = [:]
        package var pressWorks = true
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(role: String, subrole: String? = nil, frame: CGRect? = nil, children: [Int] = [], title: String? = nil, description: String? = nil, value: String? = nil, numericValue: Double? = nil, placeholder: String? = nil, help: String? = nil, enabled: Bool? = true, focused: Bool = false, selected: Bool? = nil, actions: [String] = [], focusSettable: Bool = false, valueSettable: Bool = false, settable: Set<String> = [], timeout: Bool = false, number: [String: Double] = [:], links: [String: Int] = [:], lists: [String: [Int]] = [:], pressWorks: Bool = true) {
            self.role = role; self.subrole = subrole; self.frame = frame; self.children = children; self.title = title; self.description = description; self.value = value; self.numericValue = numericValue; self.placeholder = placeholder; self.help = help; self.enabled = enabled; self.focused = focused; self.selected = selected; self.actions = actions; self.focusSettable = focusSettable; self.valueSettable = valueSettable; self.settable = settable; self.timeout = timeout; self.number = number; self.links = links; self.lists = lists; self.pressWorks = pressWorks
        }
    }
    package var items: [Int: Item] = [:]
    package var now = 0.0, cost = 0.0
    package var infoCalls = 0
    package var setCalls: [(Int, String, Bool)] = []
    package var performed: [(Int, String)] = []
    package var defaultTimeout: Float?
    package var systemFocus: Int?
    package var setWorks: (Int, String) -> Bool = { _, _ in true }
    package var setStringBehavior: ((Int, String, String, inout Item) -> Bool)? = nil
    package var watches: [(pid: ProcessID, node: Int, notifications: [String], handler: (String) -> Void, token: NSObject)] = []
    package var unwatched: [NSObject] = []
    /// pid → application node.
    package var apps: [ProcessID: Int] = [:]

    @discardableResult package func add(_ id: Int, _ role: String, _ frame: CGRect?, children: [Int] = [], title: String? = nil,
                                actions: [String] = [], configure: (inout Item) -> Void = { _ in }) -> Int {
        var item = Item(role: role, frame: frame, children: children, title: title, actions: actions)
        configure(&item)
        items[id] = item
        return id
    }

    package func application(_ pid: ProcessID) -> Int { apps[pid] ?? 0 }
    package func setDefaultTimeout(_ seconds: Float) { defaultTimeout = seconds }
    package func info(_ node: Int) throws -> UINodeInfo<Int> {
        now += cost; infoCalls += 1
        guard let item = items[node] else { throw UITreeError.failed }
        if item.timeout { throw UITreeError.timeout }
        return UINodeInfo(role: FakeAXNames.role(item.role), subrole: item.subrole.map(FakeAXNames.subrole), frame: item.frame, children: item.children, title: item.title,
                          description: item.description, value: item.value, numericValue: item.numericValue,
                          placeholder: item.placeholder, help: item.help, selected: item.selected,
                          enabled: item.enabled, focused: item.focused)
    }
    package func actions(_ node: Int) throws -> [UIAction] { (items[node]?.actions ?? []).map(FakeAXNames.action) }
    package func isSettable(_ node: Int, _ neutral: UIAttribute) throws -> Bool {
        let attribute = FakeAXNames.ax(neutral)
        if attribute == "AXFocused" { return items[node]?.focusSettable == true }
        if attribute == "AXValue" { return items[node]?.valueSettable == true }
        return items[node]?.settable.contains(attribute) == true
    }
    package func element(_ node: Int, _ attribute: UIAttribute) throws -> Int? { items[node]?.links[FakeAXNames.ax(attribute)] }
    package func elements(_ node: Int, _ attribute: UIAttribute) throws -> [Int] { items[node]?.lists[FakeAXNames.ax(attribute)] ?? [] }
    package func number(_ node: Int, _ attribute: UIAttribute) throws -> Double? { items[node]?.number[FakeAXNames.ax(attribute)] }
    package func systemFocused() throws -> Int? { systemFocus }
    /// What answers a hit test at a point; nil: nothing there. `hitFails`: the call itself fails.
    package var hitAt: (CGPoint) -> Int? = { _ in nil }
    package var hitFails = false
    package func element(at point: CGPoint) throws -> Int? {
        if hitFails { throw UITreeError.failed }
        return hitAt(point)
    }
    package func setBool(_ node: Int, _ neutral: UIAttribute, _ value: Bool) -> Bool {
        let attribute = FakeAXNames.ax(neutral)
        setCalls.append((node, attribute, value)); return setWorks(node, attribute)
    }
    package func setString(_ node: Int, _ neutral: UIAttribute, _ value: String) -> Bool {
        let attribute = FakeAXNames.ax(neutral)
        guard var item = items[node] else { return false }
        if let custom = setStringBehavior {
            let ok = custom(node, attribute, value, &item)
            items[node] = item
            return ok
        }
        guard attribute == "AXValue", item.valueSettable else { return false }
        item.value = value
        items[node] = item
        return true
    }
    package func perform(_ node: Int, _ neutral: UIAction) -> Bool {
        let action = FakeAXNames.ax(neutral)
        performed.append((node, action))
        return items[node].map { $0.pressWorks && $0.actions.contains(action) } ?? false
    }
    package func watch(process pid: ProcessID, node: Int, notifications neutral: [UINotification], handler neutralHandler: @escaping (UINotification) -> Void) -> AnyObject? {
        let notifications = neutral.map(FakeAXNames.ax), handler = { (name: String) in neutralHandler(FakeAXNames.notification(name)) }
        let token = NSObject()
        watches.append((pid, node, notifications, handler, token))
        return token
    }
    package func unwatch(_ token: AnyObject) {
        unwatched.append(token as! NSObject)
        watches.removeAll { $0.token === token }
    }
    package func fire(_ name: String) { for w in watches where w.notifications.contains(name) { w.handler(name) } }
}

