// ConnectionScheduler and ConnectionTasks, moved from Sources/ds-pad/ConnectionLifecycle.swift (XP-106). They were the
// App's seam for "run this later" before EngineLoop existed, and most of the runtime and its tests are written against
// them: a clock and a schedule call as two closures. The live one is now an EngineLoop and an EngineClock.
import Foundation
import PAL

/// Scheduling is an OS boundary. Cancellation and delivery-time generation checks are both required.
package struct ConnectionScheduler {
    package var now: () -> Double
    /// (delay, interval, action) -> cancel. With an interval the action repeats every interval, first one interval
    /// from now (the delay is not used); without, it runs once after the delay.
    package var schedule: (Double, Double?, @escaping () -> Void) -> (() -> Void)

    package init(now: @escaping () -> Double, schedule: @escaping (Double, Double?, @escaping () -> Void) -> (() -> Void)) {
        self.now = now; self.schedule = schedule
    }

    /// On an engine: its clock, its delays and its repeats.
    package static func on(_ loop: any EngineLoop, clock: any EngineClock) -> Self {
        .init(now: { clock.now }, schedule: { delay, interval, action in
            let scheduled = interval.map { loop.schedule(after: $0, repeating: $0, action) } ?? loop.schedule(after: delay, action)
            return { scheduled.cancel() }
        })
    }

    /// The App's engine (`AppEngine.loop`, `AppEngine.clock`), read at each use.
    package static var live: Self { .on(AppEngine.loop, clock: AppEngine.clock) }
}

package final class ConnectionTasks {
    package let scheduler: ConnectionScheduler
    private var generation=0
    private var cancellations: [UUID: () -> Void] = [:]
    package init(_ scheduler: ConnectionScheduler) { self.scheduler=scheduler }
    package func add(_ delay: Double, repeating: Double? = nil, _ action: @escaping () -> Void) {
        let id=UUID(), token=generation
        cancellations[id]=scheduler.schedule(delay,repeating) { [weak self] in
            guard let self, self.generation==token else { return }
            if repeating == nil { self.cancellations[id]=nil }
            action()
        }
    }
    package func cancel() {
        generation += 1
        let old=cancellations.values; cancellations.removeAll()
        for cancel in old { cancel() }
    }
    deinit { cancel() }
}
