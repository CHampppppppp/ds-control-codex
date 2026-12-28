// The tray for tests (XP-201): keeps what it was told to show, and lets the test choose.
import Foundation
import PAL

public final class FakeTray: Tray {
    public var onAction: ((String) -> Void)?
    public var onOpen: (() -> Void)?
    /// What is shown now; nil when there is no icon.
    public private(set) var content: TrayContent?

    public init() {}
    public func show(_ content: TrayContent) { self.content = content }
    public func remove() { content = nil }

    /// Chooses the entry with this id. False when the menu has none that can be chosen.
    public func choose(_ id: String) -> Bool {
        guard content?.items.contains(where: { $0.enabled && $0.id == id }) == true else { return false }
        onAction?(id)
        return true
    }
}
