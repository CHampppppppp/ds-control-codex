// PlatformHost on macOS, the engine (XP-106): the main run loop and the system's clocks, for shared code that is not
// handed its loop by a composition root (a default argument, a test that asks for the real thing).
//
import Foundation
import PAL
import PlatformMac

extension PlatformHost {
    public static let engineLoop: any EngineLoop = MacEngineLoop.shared
    public static let engineClock: any EngineClock = MacEngineClock.shared
}
