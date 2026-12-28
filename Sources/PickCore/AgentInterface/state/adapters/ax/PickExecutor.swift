import Foundation

/// Where AX work runs. On macOS the live one is `AXThread`; tests run work at once and hold delayed work until flushed.
package protocol PickExecutor: AnyObject {
    func async(_ work: @escaping () -> Void)
    func after(_ seconds: Double, _ work: @escaping () -> Void)
}
