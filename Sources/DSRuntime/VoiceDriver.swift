import DSConfig
import Foundation

/// XP-310 (2026-12-23): the driver some input methods need before the controller can press their voice key (Doubao on
/// Windows takes a real keyboard only), and the keys that are pressed now. The first-run guide and 设置 › 手柄 ask
/// `voiceDriver`; it is installed only when the user presses the button there. No system but Windows needs it.
package final class VoiceDriver {
    package enum State: String { case notNeeded, missing, installing, restart, connecting, failed, ready }
    /// How the last install ended, when not well.
    package enum Problem: String { case declined, failed }
    package struct Environment {
        package var state: () -> State = { .notNeeded }
        /// The keys a hold and a toggle press now, written as `dsctl set dictation-hold-key` takes them.
        package var keys: () -> (hold: String, toggle: String) = {
            (CLIVoiceKeys.show(Configuration.live.macros["dictation"]), CLIVoiceKeys.show(Configuration.live.macros["dictation_toggle"]))
        }
        /// Asks for the administrator and installs; not on the caller's thread. Nil: installed.
        package var install: () -> Problem? = { .failed }
        /// Restarts the computer; false when it could not.
        package var restart: () -> Bool = { false }
        package init() {}
    }
    package static let shared = VoiceDriver()
    package var environment = Environment()
    private let progress = NSLock()
    private var installing = false, problem: Problem?
    package init() {}

    package var status: [String: Any] {
        let (busy, last) = progress.withLock { (installing, problem) }
        let keys = environment.keys()
        return ["state": (busy ? .installing : environment.state()).rawValue, "result": last?.rawValue ?? NSNull(),
                "holdKey": keys.hold, "toggleKey": keys.toggle]
    }
    /// Answers at once; the page asks for the status until it is no longer `installing`. Only where it is missing.
    package func install() {
        guard environment.state() == .missing, progress.withLock({ if installing { return false }; installing = true; problem = nil; return true }) else { return }
        let work = environment.install
        Thread { [self] in
            let ended = work()
            progress.withLock { installing = false; problem = ended }
        }.start()
    }
    /// Only after an install that waits for it: a page cannot restart the computer at any other time.
    package func restart() -> Bool { environment.state() == .restart && environment.restart() }
}

extension PageBridge {
    package static let voiceDriverCommands: [String: Command] = [
        "voiceDriver": .init(["action"]) { request in
            let driver = VoiceDriver.shared
            switch request.payload["action"] as? String {
            case "status": request.finish(true, driver.status)
            case "install": driver.install(); request.finish(true, driver.status)
            case "restart":
                guard driver.restart() else {
                    request.fail("RESTART", L10n.t("app.voiceDriver.restart.error")); return
                }
                request.finish(true, driver.status)
            default: request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error"))
            }
        },
    ]
}
