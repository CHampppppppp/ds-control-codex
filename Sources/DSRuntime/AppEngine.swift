// AppEngine (XP-106): the loop the runtime's work runs on and the clock it reads, for code that is not handed them.
//
// The design has the App build one Platform and hand it down. Until the App is
// that composition root (XP-120), the runtime's code reaches the engine here, the way it reached `DispatchQueue.main`
// and `ProcessInfo.systemUptime` before: `AppEngine.loop.post { … }`, `AppEngine.loop.schedule(after:) { … }`,
// `AppEngine.clock.now`, `AppEngine.clock.wallNow`. It starts as the system's own (on macOS the main run loop and the clocks
// the code read before). A test that wants to own time puts a PALTesting.VirtualLoop here and puts the old one back.
import Foundation
import PAL
import PlatformHost

package enum AppEngine {
    package static var loop: any EngineLoop = PlatformHost.engineLoop
    package static var clock: any EngineClock = PlatformHost.engineClock
}
