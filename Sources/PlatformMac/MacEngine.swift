// The macOS half of PAL's EngineLoop and EngineClock (XP-106): the main run loop and the clocks the App read before.
//
// Nothing about when things run changes with this file. It is what `ConnectionScheduler.live` and `Timer.repeating`
// did (Sources/ds-pad/ConnectionLifecycle.swift), under the interface's names:
// - post: the main queue;
// - a delay: a work item on the main queue (`asyncAfter`), cancelled through the item;
// - a repeat: a Foundation Timer on the main run loop in the common modes, so an open menu or a window drag does not
//   pause it;
// - now: ProcessInfo.systemUptime; nowAcrossSleep: mach_continuous_time, as SessionAvailability read it.
//
import Darwin
import Foundation
import PAL

public final class MacEngineLoop: EngineLoop, @unchecked Sendable {
    public static let shared = MacEngineLoop()

    public init() {}

    public func post(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: work) }

    public func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation {
        guard let repeating else {
            let item = DispatchWorkItem(block: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: item)
            return Cancellation { item.cancel() }
        }
        // The first run one interval from now is the timer the App always made; another first delay sets the fire date.
        let timer = after == repeating
            ? Timer(timeInterval: repeating, repeats: true) { _ in work() }
            : Timer(fire: Date(timeIntervalSinceNow: after), interval: repeating, repeats: true) { _ in work() }
        if tolerance > 0 { timer.tolerance = tolerance }
        if Thread.isMainThread {
            RunLoop.main.add(timer, forMode: .common)
            return Cancellation {
                if Thread.isMainThread { timer.invalidate() } else { DispatchQueue.main.async { timer.invalidate() } }
            }
        }
        // A run loop is its thread's: from another thread the timer is added, and later taken away, on the main one.
        DispatchQueue.main.async { RunLoop.main.add(timer, forMode: .common) }
        return Cancellation { DispatchQueue.main.async { timer.invalidate() } }
    }

    public var isOnEngine: Bool { Thread.isMainThread }
}

public struct MacEngineClock: EngineClock, Sendable {
    public static let shared = MacEngineClock()

    public init() {}

    public var now: Double { ProcessInfo.processInfo.systemUptime }

    public var nowAcrossSleep: Double {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(mach_continuous_time()) * Double(scale.numer) / Double(scale.denom) / 1_000_000_000
    }

    public var wallNow: Date { Date() }
}
