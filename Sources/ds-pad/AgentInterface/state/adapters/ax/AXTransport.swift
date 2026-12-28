// PICK-PAD (design §2.2): the narrow AX interface the reader and the source go through. `LiveAX` is the system's;
// tests hand in a fake tree. Every call is made on the AX thread (`AXThread`), never on the input (main) thread.
// Only this adapter folder (state/adapters/) talks to the system (refactor-design §二).
import Foundation
import PAL
import PlatformMac
@_exported import PickCore

// XP-113: the interface and its vocabulary are PAL's (`UITreeTransport`, `UIRole`, `UIAction`…), under the names the
// pick code and its tests use; `LiveAX` (PlatformMac's `MacUITree`) maps them to AX names (`MacAXVocabulary`).
// (`AXNodeInfo`, `AXCallError`, `AXTransport`: PickCore's AXVocabulary.swift.)

/// XP-113: the macOS transport is PlatformMac's (`MacUITree`), under the name the wiring uses.
typealias LiveAX = MacUITree

/// One thread with its own run loop: every AX call, and the AX observers' callbacks, happen here.
final class AXThread: PickExecutor {
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)
    private var thread: Thread?

    init(start: @escaping () -> Void = {}) {
        let thread = Thread { [weak self] in
            self?.runLoop = CFRunLoopGetCurrent()
            start()
            self?.ready.signal()
            // Keep the run loop alive with nothing scheduled yet.
            let port = NSMachPort()
            RunLoop.current.add(port, forMode: .default)
            while true { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
        }
        thread.name = "DS Control.ax"
        thread.qualityOfService = .userInitiated
        self.thread = thread
        thread.start()
        ready.wait()   // once, at startup: the thread only sets its run loop and the default timeout
    }
    func async(_ work: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) { autoreleasepool(invoking: work) }
        CFRunLoopWakeUp(runLoop)
    }
    func after(_ seconds: Double, _ work: @escaping () -> Void) {
        guard let runLoop else { return }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + seconds, 0, 0, 0) { _ in autoreleasepool(invoking: work) }
        CFRunLoopAddTimer(runLoop, timer, .defaultMode)
    }
}
