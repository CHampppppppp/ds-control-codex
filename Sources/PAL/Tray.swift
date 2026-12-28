// The app's icon in the system's status area: the menu bar on macOS, the
// notification area on Windows. The runtime says what the menu holds; a chosen entry comes back as its id.
import Foundation

public struct TrayItem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case action, separator }
    public var kind: Kind
    /// What `Tray.onAction` is called with. Empty for a line that only tells something.
    public var id: String
    public var title: String
    public var checked: Bool

    public init(id: String = "", title: String, checked: Bool = false) {
        kind = .action; self.id = id; self.title = title; self.checked = checked
    }
    private init(kind: Kind) { self.kind = kind; id = ""; title = ""; checked = false }
    public static let separator = TrayItem(kind: .separator)

    /// A line without an id cannot be chosen; the systems draw it greyed.
    public var enabled: Bool { !id.isEmpty }
}

public struct TrayContent: Equatable, Sendable {
    /// Shown when the pointer rests on the icon.
    public var hint: String
    public var items: [TrayItem]
    public init(hint: String, items: [TrayItem]) { self.hint = hint; self.items = items }
}

public protocol Tray: AnyObject {
    /// On the engine: the id of the entry the person chose.
    var onAction: ((String) -> Void)? { get set }
    /// On the engine: the person clicked the icon itself, on a system where that does not open the menu.
    var onOpen: (() -> Void)? { get set }
    /// Puts the icon there, or replaces what it says. It comes back by itself when the system's shell restarts.
    func show(_ content: TrayContent)
    func remove()
}
