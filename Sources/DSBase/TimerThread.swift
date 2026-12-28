// TimerThread (XP-106): a thread of our own that runs work at a given time.
//
// On the Windows development machine dispatch's timers stop for seconds at a time whenever the global queues have a
// backlog: asyncAfter, timer sources and Task.sleep were all measured late by 16 to 18 seconds for a 20 ms timer.
// A thread that sleeps by itself is not affected. What has to happen on time —
// a permission that runs out, a key that must come up — is scheduled here instead of on a dispatch timer.
//
// The work runs on the timer's thread: keep it short, and hop to where the state lives (EngineLoop.post) for the rest.
// It is as exact as a sleeping thread is: within a millisecond or two on macOS, within one clock interrupt on Windows
// (up to about 16 ms). The Bluetooth audio beat needs better and has its own interface (PAL.PrecisionTicker).
import Foundation
#if os(Windows)
import WinSDK
#endif

/// Seconds on a clock that never goes back, for measuring how long something took.
package enum Monotonic {
    #if os(Windows)
    private static let frequency: Double = {
        var value = LARGE_INTEGER()
        QueryPerformanceFrequency(&value)
        return Double(value.QuadPart)
    }()
    #endif

    /// On macOS the time since the machine started, not counting sleep: the clock Foundation's "system uptime" reads,
    /// which is what the code read before. On Windows QueryPerformanceCounter, which counts sleep too.
    package static func seconds() -> Double {
        #if os(Windows)
        var value = LARGE_INTEGER()
        QueryPerformanceCounter(&value)
        return Double(value.QuadPart) / frequency
        #else
        return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
        #endif
    }
}

package final class TimerThread: @unchecked Sendable {
    /// The one most code shares. It starts with the first thing scheduled and lives as long as the process.
    package static let shared = TimerThread(name: "ds-control.timers")

    private struct Entry {
        var due: Double
        let interval: Double?
        let work: () -> Void
    }
    private let name: String
    private let condition = NSCondition()
    private var entries: [UInt64: Entry] = [:]      // guarded by `condition`
    private var order: UInt64 = 0
    private var thread: Thread?
    private var stopped = false

    package init(name: String) { self.name = name }

    /// Any thread. `work` runs on the timer's thread `after` seconds from now, and with `repeating` every that many
    /// seconds after that on a fixed grid (a late run does not push the next ones; missed ones are left out). The
    /// closure returned cancels it: after it returns the work does not start again, a run already begun finishes.
    @discardableResult
    package func schedule(after: Double, repeating: Double? = nil, _ work: @escaping () -> Void) -> () -> Void {
        condition.lock()
        order += 1
        let id = order
        entries[id] = Entry(due: Monotonic.seconds() + max(0, after), interval: repeating.map { max($0, 0.000_1) }, work: work)
        if thread == nil, !stopped {
            let thread = Thread { [weak self] in self?.run() }
            thread.name = name
            thread.qualityOfService = .userInteractive
            self.thread = thread
            thread.start()
        }
        condition.signal()
        condition.unlock()
        return { [weak self] in
            guard let self else { return }
            self.condition.lock()
            self.entries[id] = nil
            self.condition.unlock()
        }
    }

    /// Whether the caller is on this timer's thread.
    package var isCurrent: Bool {
        condition.lock(); defer { condition.unlock() }
        return thread === Thread.current
    }

    /// Ends the thread; what was still waiting never runs. For a timer made for one job, not for `shared`.
    package func stop() {
        condition.lock()
        stopped = true
        entries.removeAll()
        condition.signal()
        condition.unlock()
    }

    private func run() {
        condition.lock()
        while !stopped {
            guard let (id, entry) = entries.min(by: { ($0.value.due, $0.key) < ($1.value.due, $1.key) }) else {
                condition.wait()
                continue
            }
            let now = Monotonic.seconds()
            if entry.due > now {
                // The wait is on the calendar's clock, which can be set: never wait long without looking again.
                condition.wait(until: Date(timeIntervalSinceNow: min(entry.due - now, 0.5)))
                continue
            }
            if let interval = entry.interval {
                var again = entry
                again.due = entry.due + interval * ((now - entry.due) / interval).rounded(.down) + interval
                entries[id] = again
            } else {
                entries[id] = nil
            }
            condition.unlock()
            entry.work()
            condition.lock()
        }
        thread = nil
        condition.unlock()
    }
}
