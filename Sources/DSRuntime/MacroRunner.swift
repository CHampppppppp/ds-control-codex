// The macro runner (XP-108: moved here from the App, unchanged; opening a target and the media keys stay with the
// App, which knows its system).

import Foundation
import DSConfig

/// Runs one macro at a time, in order. Triggering the running macro again stops what is left;
/// so does `cancel()` (disconnect, profile switch). Every step first asks `allowed` (enabled, not locked).
package final class MacroRunner {
    package private(set) var running: String?
    private var generation = 0, cancelDelay: (() -> Void)?
    private let scheduler: ConnectionScheduler
    private let perform: (MacroStep) -> Bool
    package var allowed: () -> Bool = { true }

    package init(scheduler: ConnectionScheduler = .live, perform: @escaping (MacroStep) -> Bool) {
        self.scheduler = scheduler; self.perform = perform
    }

    /// `finished` gets the index of the step that failed (or was stopped), or nil when every step ran (design 14's test).
    package func trigger(_ id: String, _ steps: [MacroStep], finished: ((Int?) -> Void)? = nil) {
        let again = running == id
        cancel()
        if again { return }
        running = id; self.finished = finished
        run(steps[...], generation)
    }
    private var finished: ((Int?) -> Void)?
    private func end(_ failed: Int?) { running = nil; let done = finished; finished = nil; done?(failed) }

    package func cancel() {
        generation += 1; running = nil
        let pending = cancelDelay; cancelDelay = nil; pending?()
        let stopped = finished; finished = nil; stopped?(-1)
    }

    private func run(_ steps: ArraySlice<MacroStep>, _ token: Int) {
        guard token == generation else { return }
        guard let step = steps.first else { end(nil); return }
        guard allowed() else { end(steps.startIndex); return }
        if case .delay(let ms) = step {
            cancelDelay = scheduler.schedule(Double(ms) / 1000, nil) { [weak self] in
                self?.cancelDelay = nil; self?.run(steps.dropFirst(), token)
            }
            return
        }
        guard perform(step) else { end(steps.startIndex); return }
        run(steps.dropFirst(), token)
    }
}
