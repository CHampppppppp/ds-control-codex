// A positive observation is a lease from read start, never from completion.
import AppKit
import ApplicationServices
import Foundation
import Darwin
import PlatformHost

final class SessionAvailability {
    static let shared = SessionAvailability(read: { PlatformHost.sessionEvents.isActive },
        diagnostics: HIDStats.enabled, cleanup: {
        _ = Desktop.coordinator.interrupt(at: AppEngine.clock.now)
        Desktop.releaseMouseButtons()
    })
    static func continuousTime() -> Double {
        AppEngine.clock.nowAcrossSleep
    }
    private let now: () -> Double
    private let read: () -> Bool
    private let lock = NSLock()
    private var epoch: UInt64 = 0
    private var deadline: Double?
    private var latest = -Double.infinity
    private var inFlight = false
    private var timer: DispatchSourceTimer?
    private var sessionEvents: Cancellation?
    private var cleanupQueued = false
    private var diagnostics: Bool
    private var reads = 0, late = 0, unavailableReads = 0, invalidations = 0
    func stopDiagnostics() { lock.lock(); diagnostics = false; lock.unlock() }
    var diagnosticSummary: String {
        lock.lock(); defer { lock.unlock() }
        return L10n.t("app.sessionAvailability.summary.status", ["reads": reads, "late": late, "unavailableReads": unavailableReads, "invalidations": invalidations])
    }
    private let cleanup: () -> Void
    /// Told on the main thread after every revocation's cleanup (a lock, sleep, a session switch, a negative read).
    private var revocationListeners: [() -> Void] = []
    func onRevoked(_ listener: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        revocationListeners.append(listener)
    }
    /// The session as the system says it is now (console session in front, screen not locked), read once.
    func sessionOpenNow() -> Bool { read() }
    init(now: @escaping () -> Double = SessionAvailability.continuousTime,
         read: @escaping () -> Bool, diagnostics: Bool = false, cleanup: @escaping () -> Void = {}) {
        self.now = now; self.read = read; self.cleanup = cleanup; self.diagnostics = diagnostics
    }
    // Called only with lock held; no system query or callback under the lock.
    private func time() -> Double? {
        let value = now()
        guard value.isFinite, value >= 0, value >= latest else {
            revoke(); return nil
        }
        latest = value
        if let deadline, value >= deadline { revoke() }
        return value
    }
    private func revoke() {
        deadline = nil; epoch &+= 1
        if diagnostics { invalidations += 1 }
    }
    var allowed: Bool {
        lock.lock()
        let generation = epoch
        let value = time()
        let result = value != nil && deadline != nil && value! < deadline!
        let changed = epoch != generation
        lock.unlock()
        if changed { enqueueCleanup() }
        return result
    }
    func invalidate() {
        lock.lock(); revoke(); lock.unlock()
        enqueueCleanup()
    }
    func refresh() {
        lock.lock()
        let previousEpoch = epoch
        guard !inFlight, let start = time() else { lock.unlock(); return }
        let generation = epoch
        let hadPermit = deadline != nil
        inFlight = true
        if diagnostics { reads += 1 }
        lock.unlock()
        let positive = read()
        lock.lock()
        inFlight = false
        let end = time()
        if !positive {
            if diagnostics { unavailableReads += 1 }
            revoke()
        } else if generation == epoch, let end, end < start + 0.200 {
            deadline = start + 0.200
        } else if diagnostics { late += 1 }
        let needsCleanup = previousEpoch != generation || (hadPermit && deadline == nil)
        lock.unlock()
        if needsCleanup { enqueueCleanup() }
    }
    private func enqueueCleanup() {
        lock.lock()
        guard !cleanupQueued else { lock.unlock(); return }
        cleanupQueued = true
        lock.unlock()
        AppEngine.loop.post { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.cleanupQueued = false; self.lock.unlock()
            self.cleanup()
            self.revocationListeners.forEach { $0() }
        }
    }
    // Registration is on the main thread; callbacks revoke directly, not via a main queue hop.
    func start() {
        precondition(Thread.isMainThread)
        guard timer == nil else { return }
        // XP-109: the session's events come through PAL. The six that revoke are the ones this class listened to
        // itself (switched away and back, sleep and wake, locked and unlocked); they arrive on the posting thread.
        sessionEvents = PlatformHost.sessionEvents.subscribe { [weak self] event in
            if event != .screensChanged, event != .willQuit { self?.invalidate() }
        }
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "ds-control.session", qos: .userInitiated))
        source.schedule(deadline: .now(), repeating: .milliseconds(50))
        source.setEventHandler { [weak self] in self?.refresh() }
        timer = source; source.resume()
    }
    deinit {
        timer?.cancel()
        sessionEvents?.cancel()
    }
}
