// The macOS interface tree (design.md §3.6, XP-113): PAL's `UITreeTransport` over `AXUIElement`, the names mapped by
// `MacAXVocabulary`. Moved from Sources/ds-pad/…/adapters/ax/AXTransport.swift (`LiveAX`, which is now a name for this).
// Every call is made on the AX thread (ds-pad's `AXThread`), never on the input (main) thread.
//
import ApplicationServices
import Foundation
import PAL

/// An `AXUIElement` that compares and hashes as the same AX object (`CFEqual`).
public struct AXRef: Hashable {
    public let element: AXUIElement
    public init(element: AXUIElement) { self.element = element }
    public static func == (a: AXRef, b: AXRef) -> Bool { CFEqual(a.element, b.element) }
    public func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

public final class MacUITree: UITreeTransport {
    public typealias Node = AXRef
    public init() {}
    static let infoAttributes = ([.role, .subrole, .position, .size, .children, .title, .description, .value, .enabled, .focused,
                                  .placeholderValue, .help, .selected] as [UIAttribute]).map(MacAXVocabulary.ax) as CFArray

    public func application(_ process: ProcessID) -> AXRef { AXRef(element: AXUIElementCreateApplication(process)) }

    public func setDefaultTimeout(_ seconds: Float) { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds) }

    private static func check(_ error: AXError) throws {
        switch error {
        case .success: return
        case .cannotComplete: throw UITreeError.timeout
        default: throw UITreeError.failed
        }
    }

    public func info(_ node: AXRef) throws -> UINodeInfo<AXRef> {
        var values: CFArray?
        try Self.check(AXUIElementCopyMultipleAttributeValues(node.element, Self.infoAttributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values))
        let list = (values as [AnyObject]?) ?? []
        var timedOut = false
        func at(_ i: Int) -> AnyObject? {
            guard i < list.count else { return nil }
            let v = list[i]
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError {
                var error = AXError.success
                if AXValueGetValue(v as! AXValue, .axError, &error), error == .cannotComplete { timedOut = true }
                return nil
            }
            return v
        }
        var info = UINodeInfo<AXRef>()
        info.role = (at(0) as? String).map(MacAXVocabulary.role)
        info.subrole = (at(1) as? String).map(MacAXVocabulary.subrole)
        if let p = at(2), let s = at(3), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() {
            var point = CGPoint.zero, size = CGSize.zero
            if AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) {
                info.frame = CGRect(origin: point, size: size)
            }
        }
        info.children = ((at(4) as? [AXUIElement]) ?? []).map(AXRef.init)
        info.title = at(5) as? String
        info.description = at(6) as? String
        info.value = at(7) as? String
        if info.value == nil, let num = at(7) as? NSNumber { info.numericValue = num.doubleValue }
        info.enabled = (at(8) as? NSNumber)?.boolValue
        info.focused = (at(9) as? NSNumber)?.boolValue
        info.placeholder = at(10) as? String
        info.help = at(11) as? String
        info.selected = (at(12) as? NSNumber)?.boolValue
        if timedOut { throw UITreeError.timeout }
        return info
    }

    public func actions(_ node: AXRef) throws -> [UIAction] {
        var names: CFArray?
        try Self.check(AXUIElementCopyActionNames(node.element, &names))
        return ((names as? [String]) ?? []).map(MacAXVocabulary.action)
    }
    public func isSettable(_ node: AXRef, _ attribute: UIAttribute) throws -> Bool {
        var settable: DarwinBoolean = false
        try Self.check(AXUIElementIsAttributeSettable(node.element, MacAXVocabulary.ax(attribute) as CFString, &settable))
        return settable.boolValue
    }
    private func copy(_ node: AXRef, _ attribute: UIAttribute) throws -> AnyObject? {
        var value: AnyObject?
        let error = AXUIElementCopyAttributeValue(node.element, MacAXVocabulary.ax(attribute) as CFString, &value)
        if error == .noValue || error == .attributeUnsupported { return nil }
        try Self.check(error)
        return value
    }
    public func element(_ node: AXRef, _ attribute: UIAttribute) throws -> AXRef? {
        guard let value = try copy(node, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return AXRef(element: value as! AXUIElement)
    }
    public func elements(_ node: AXRef, _ attribute: UIAttribute) throws -> [AXRef] {
        ((try copy(node, attribute) as? [AXUIElement]) ?? []).map(AXRef.init)
    }
    public func number(_ node: AXRef, _ attribute: UIAttribute) throws -> Double? { (try copy(node, attribute) as? NSNumber)?.doubleValue }
    public func systemFocused() throws -> AXRef? { try element(AXRef(element: AXUIElementCreateSystemWide()), .focusedElement) }
    public func element(at point: CGPoint) throws -> AXRef? {
        var hit: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        if error == .noValue { return nil }
        try Self.check(error)
        return hit.map(AXRef.init)
    }
    public func process(of node: AXRef) -> ProcessID? {
        var pid: pid_t = 0
        return AXUIElementGetPid(node.element, &pid) == .success && pid > 0 ? pid : nil
    }
    public func setBool(_ node: AXRef, _ attribute: UIAttribute, _ value: Bool) -> Bool {
        AXUIElementSetAttributeValue(node.element, MacAXVocabulary.ax(attribute) as CFString, value ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }
    public func setString(_ node: AXRef, _ attribute: UIAttribute, _ value: String) -> Bool {
        AXUIElementSetAttributeValue(node.element, MacAXVocabulary.ax(attribute) as CFString, value as CFString) == .success
    }
    public func perform(_ node: AXRef, _ action: UIAction) -> Bool { AXUIElementPerformAction(node.element, MacAXVocabulary.ax(action) as CFString) == .success }

    public func hasNonEmptySelection(_ node: AXRef) -> Bool? {
        guard let raw = try? copy(node, .selectedTextRange),
              CFGetTypeID(raw) == AXValueGetTypeID(),
              AXValueGetType(raw as! AXValue) == .cfRange else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range) else { return nil }
        return range.length > 0
    }

    /// One `AXObserver` per watch, its run loop source on the AX thread's run loop (the caller's: always the AX thread).
    private final class Watch {
        let observer: AXObserver, node: AXRef, notifications: [String], handler: (String) -> Void
        init(observer: AXObserver, node: AXRef, notifications: [String], handler: @escaping (String) -> Void) {
            self.observer = observer; self.node = node; self.notifications = notifications; self.handler = handler
        }
    }
    public func watch(process pid: ProcessID, node: AXRef, notifications neutral: [UINotification], handler neutralHandler: @escaping (UINotification) -> Void) -> AnyObject? {
        let notifications = neutral.map(MacAXVocabulary.ax), handler = { (name: String) in neutralHandler(MacAXVocabulary.notification(name)) }
        var made: AXObserver?
        let callback: AXObserverCallback = { _, _, name, context in
            guard let context else { return }
            Unmanaged<Watch>.fromOpaque(context).takeUnretainedValue().handler(name as String)
        }
        guard AXObserverCreate(pid, callback, &made) == .success, let observer = made else { return nil }
        let watch = Watch(observer: observer, node: node, notifications: notifications, handler: handler)
        let context = Unmanaged.passUnretained(watch).toOpaque()
        for name in notifications { _ = AXObserverAddNotification(observer, node.element, name as CFString, context) }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        return watch
    }
    public func unwatch(_ token: AnyObject) {
        guard let watch = token as? Watch else { return }
        for name in watch.notifications { _ = AXObserverRemoveNotification(watch.observer, watch.node.element, name as CFString) }
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(watch.observer), .defaultMode)
    }
}

