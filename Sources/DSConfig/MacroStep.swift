import Foundation

// AC-CORE: moved from MacroRunner.swift (the configuration stores macro steps); the runner stays in the App.
/// One step of a named macro (R5).
package enum MacroStep: Equatable {
    case key(Configuration.KeyPlan)
    case delay(Int)      // milliseconds
    case text(String)
    case open(String)    // a URL with a scheme, a file path, or an app's bundle ID

    package static let maxSteps = 64, delays = 10...10000, maxTotalDelay = 60000
}
