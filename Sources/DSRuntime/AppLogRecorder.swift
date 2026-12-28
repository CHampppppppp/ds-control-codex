// What a run leaves in `runtime.log`: fixed events only, picked out of everything the program prints, or named by it.
import DSBase
import DSConfig
import Foundation

/// The caller never waits for the disk. A bounded reservation prevents a pile of waiting lines.
package final class AppLogRecorder: @unchecked Sendable {
    package let writer = DispatchQueue(label: "DS Control.log-writer", qos: .utility)
    private let mutex = NSLock(), store: AppLogStore
    private var pending = 0, dropped = false, failed = false
    private let changed: () -> Void
    private var filter = AppOutputFilter()              // `printed` only, on one thread

    /// `changed`, on some thread: `problem` says something else.
    package init(root: URL, limit: Int = 1048576, copies: Int = 5, io: AppLogIO = AppLogIO(), changed: @escaping () -> Void = {}) throws {
        self.changed = changed
        store = try AppLogStore(root: root, limit: limit, copies: copies, io: io)
    }
    package var hasFailed: Bool { mutex.withLock { failed } }
    package var hasDropped: Bool { mutex.withLock { dropped } }
    /// What the menu says of the log; nil: all is well.
    package var problem: String? {
        if hasFailed { return Self.unwritable }
        return hasDropped ? L10n.t("app.appMenu.logDropped.status") : nil
    }
    /// Also when there is no recorder, as its folder could not be made.
    package static var unwritable: String { L10n.t("app.appMode.logTakeover.status") }

    /// B10: local wall-clock time with milliseconds and offset, as `log show` prints bluetoothd's lines, so the two
    /// can be lined up (e.g. `2026-12-07 13:22:01.123+0800 link_rhythm_stuck`).
    package static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSZ"; return f
    }()
    package static func line(_ event: AppLogEvent, at date: Date) -> String { stamp.string(from: date) + " " + event.rawValue }

    package func record(_ event: AppLogEvent) {
        let line = Self.line(event, at: AppEngine.clock.wallNow), count = line.utf8.count + 1
        guard mutex.try() else { return }
        guard pending + count <= 65536, !failed else {
            let new = !dropped && !failed
            dropped = true; mutex.unlock()
            if new { writer.async { [changed] in changed() } }
            return
        }
        pending += count; mutex.unlock()
        writer.async { [self] in
            store.append(line: line)
            let new = mutex.withLock { () -> Bool in
                defer { pending -= count; failed = store.paused }
                return failed != store.paused
            }
            if new { changed() }
        }
    }
    /// The bytes the program printed, as they come.
    package func printed(_ bytes: Data) { for event in filter.consume(bytes) { record(event) } }
}
