// The scroll bar under the cursor, through Accessibility, for DSApp's StickScroll (REMIND-WHEEL): whether what the stick
// scrolls is at its end. Off the main thread, since the program asked may be slow to answer.
import ApplicationServices
import Foundation

enum MacScrollBar {
    private static let queue = DispatchQueue(label: "ds-pad.scroll-end", qos: .userInitiated)
    static func read(at point: CGPoint, vertical: Bool, _ answer: @escaping @Sendable (Double?) -> Void) {
        queue.async { answer(verticalOrHorizontal(at: point, vertical: vertical)) }
    }

    /// The position (0 … 1) of the scroll bar of the scroll area at `point`, along the axis scrolled; nil when none answers.
    private static func verticalOrHorizontal(at point: CGPoint, vertical: Bool) -> Double? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, var node = hit else { return nil }
        for _ in 0..<40 {
            if attribute(node, kAXRoleAttribute) as? String == kAXScrollAreaRole,
               let bar = element(node, vertical ? kAXVerticalScrollBarAttribute : kAXHorizontalScrollBarAttribute) {
                return (attribute(bar, kAXValueAttribute) as? NSNumber)?.doubleValue
            }
            guard let parent = element(node, kAXParentAttribute) else { return nil }
            node = parent
        }
        return nil
    }

    private static func element(_ of: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(of, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
