// PlatformHost on Windows, the engine (XP-106): a stand-in for tools and tests. The App
// puts PlatformWindows.WindowsEngineLoop, a thread of its own, in AppEngine at its start (XP-201).
//
// The stand-in is the main run loop, like macOS, so that shared code and its tests meet the same shape on both
// systems today: work runs on the main thread when its run loop turns. It is for tests and tools, not for an App: on
// Windows the interface thread stops turning while a window is dragged.
//
// Both delays and repeats are Foundation Timers. Dispatch's `asyncAfter` is not used here: on the Windows development
// machine dispatch's timers stop for seconds at a time (roadmap.md §9 R22), and Foundation's Timer does not.
import Foundation
import PAL
import PlatformWindows

extension PlatformHost {
    public static let engineLoop: any EngineLoop = MainRunLoopEngine()
    public static let engineClock: any EngineClock = WindowsEngineClock()
}

final class MainRunLoopEngine: EngineLoop, @unchecked Sendable {
    func post(_ work: @escaping () -> Void) {
        // A block on the main run loop, not on the main queue: a test that turns the run loop runs it, and nothing
        // waits on dispatch.
        RunLoop.main.perform(inModes: [.common], block: work)
    }

    func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation {
        let timer = Timer(fire: Date(timeIntervalSinceNow: max(0, after)), interval: repeating ?? 0, repeats: repeating != nil) { _ in work() }
        if tolerance > 0 { timer.tolerance = tolerance }
        if Thread.isMainThread {
            RunLoop.main.add(timer, forMode: .common)
        } else {
            post { RunLoop.main.add(timer, forMode: .common) }
        }
        return Cancellation { [weak self] in
            if Thread.isMainThread { timer.invalidate() } else { self?.post { timer.invalidate() } }
        }
    }

    var isOnEngine: Bool { Thread.isMainThread }
}
