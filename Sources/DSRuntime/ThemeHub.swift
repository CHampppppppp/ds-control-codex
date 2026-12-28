import DSConfig
import Foundation

/// TASTE-103: the theme every native window and overlay reads. The main window's page sends it (`themeShown`) whenever
/// the theme on its root changes; the hub keeps the latest and tells each follower once per change. A window that draws
/// with theme colours follows the hub; one that hosts a web page forwards it (DSApp's `FloatingPage`).
/// Storing the theme and switching it from dsctl is TASTE-105: it will call ``show(_:)`` the same way.
package final class ThemeHub {
    package static let shared = ThemeHub()
    package init() {}
    /// nil until the page has sent one. Native code that draws before then uses its own look, as it does today.
    package private(set) var current: DerivedTheme?
    private var followers: [UUID: (DerivedTheme) -> Void] = [:]

    /// Takes `theme`; every follower hears it once. The same theme again is a no-op (false).
    @discardableResult
    package func show(_ theme: DerivedTheme) -> Bool {
        precondition(AppEngine.loop.isOnEngine)
        guard theme != current else { return false }
        current = theme
        for follower in Array(followers.values) { follower(theme) }
        return true
    }

    /// Calls `change` with the current theme now (if there is one) and on every change, until the token goes.
    package func follow(_ change: @escaping (DerivedTheme) -> Void) -> Following {
        precondition(AppEngine.loop.isOnEngine)
        let id = UUID()
        followers[id] = change
        if let current { change(current) }
        return Following { [weak self] in self?.followers[id] = nil }
    }
    package var followerCount: Int { followers.count }

    /// Ends a follow when cancelled or released.
    package final class Following {
        private var end: (() -> Void)?
        package init(_ end: @escaping () -> Void) { self.end = end }
        package func cancel() { end?(); end = nil }
        deinit { cancel() }
    }
}
