// HandBack.swift — which front apps get the controller back. What the system knows about an app is read by the App
// (`HandBack.describe`, Sources/ds-pad/HandBack.swift).

import DSConfig
import Foundation

/// Which front apps get the controller back (design 4.2, 2026-11-19): DS Control otherwise holds it seized.
/// The user's list (`Configuration.handBack`) decides first; unlisted apps are games when they declare a games
/// category (Apple Arcade and most App Store games), run from a Steam library, or are Steam itself.
package enum HandBack {
    package static let steam="com.valvesoftware.steam"

    package struct App: Equatable {
        package var bundleID: String?
        package var category: String?
        package var executable: String?
        package init(bundleID: String?, category: String?, executable: String?) {
            self.bundleID=bundleID; self.category=category; self.executable=executable
        }
    }

    package static func wanted(_ app: App?, list: [String:Bool]) -> Bool {
        guard let app, app.bundleID != Configuration.selfApp else { return false }
        if let id=app.bundleID, let choice=list[id] { return choice }
        return looksLikeGame(app)
    }
    /// CFG-CORE: each rule can be turned off in `handBackRules` (all on by default).
    package static func looksLikeGame(_ app: App, rules: Configuration.HandBackRules = Configuration.live.handBackRules) -> Bool {
        if rules.steam, app.bundleID == steam { return true }
        if rules.gameCategory, let category=app.category?.lowercased(), category.hasPrefix("public.app-category."), category.hasSuffix("games") { return true }
        if rules.steamPath, let path=app.executable, path.contains("/steamapps/") || path.contains("/Steam.app/") { return true }
        return false
    }
}
