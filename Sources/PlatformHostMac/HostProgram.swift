// What this program brings with it, inside the App's bundle (scripts/package-app.sh).
//
import Foundation
import PAL

extension PlatformHost {
    /// The version it was packaged with; nil in a build without one.
    public static var programVersion: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }
    /// The folder of `agent-skill`.
    public static var programResources: URL? { Bundle.main.resourceURL }
    /// The full path of `dsctl`.
    public static var programDsctl: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/dsctl").path }
    /// A command the usual folders do not have: an App here does not see the user's PATH, so none.
    public static func command(_ name: String, home: URL) -> String? { nil }
    /// The applications here, as Windows lists them; none, for DSConfig reads the App folders of a Mac itself.
    public static func installedApps() -> [InstalledApp]? { nil }
    /// The Skill's words where this system differs from a Mac: none.
    public static let skillWords: [(String, String)] = []
}
