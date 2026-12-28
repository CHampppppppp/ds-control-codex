// Runtime (XP-103): small facts about the process the code runs in.
import Foundation

package enum Runtime {
    /// Whether this process is a test run (XCTest is loaded).
    ///
    /// The code asked `NSClassFromString("XCTestCase") != nil`. On macOS XCTest is Objective-C and has that short
    /// name. Elsewhere it is written in Swift and only its module-qualified name is found,
    /// so both are asked: on macOS the answer is what it was.
    package static let underTest: Bool = NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil

    /// XP-104: whether this is the Windows build. Shared code asks this instead of branching on the system itself
    /// (the rules test allows `#if os` only here and in the platform modules); a configuration uses it to pick the
    /// keys it names for this system.
    #if os(Windows)
    package static let windows = true
    #else
    package static let windows = false
    #endif
}
