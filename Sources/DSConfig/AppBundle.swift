// Where this program keeps what comes with it (PlatformHost: in the App's bundle, or beside the program).
import Foundation
import PlatformHost

package enum AppBundle {
    /// The version it was packaged with; nil in a build without one.
    package static func version() -> String? { PlatformHost.programVersion }
    /// The folder of `agent-skill`.
    package static func resources() -> URL? { PlatformHost.programResources }
    /// A folder of the source checkout, for `swift run` and `swift test`. `#filePath` puts the path of the computer that
    /// builds into the program, with the user's name in it, so a release build has none and looks beside the program.
    package static func sourceFolder(_ name: String) -> URL {
        #if DEBUG
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        #else
        let root = resources() ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        #endif
        return root.appendingPathComponent(name)
    }
    /// The full path of `dsctl`.
    package static func dsctl() -> String { PlatformHost.programDsctl }
}
