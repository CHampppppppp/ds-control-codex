import Foundation

/// What `dsctl pick` asks of the App. The App's pick service implements it; `dsctl` alone does not.
/// One overload per call: the acting calls always carry `onProgress` (nil when the caller does not stream), so a host
/// cannot drop progress by implementing a shorter overload.
package protocol CLIPickService: AnyObject {
    func agentStatusSnapshot(_ done: @escaping (CLIAgentStatusSnapshot) -> Void)
    func pickList(refresh: Bool, app: String?, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void)
    func pickRead(app: String?, _ done: @escaping (Result<CLIPickReadResult, CLIPickListError>) -> Void)
    func pickTarget(query: String?, clear: Bool, _ done: @escaping (Result<CLIPickTargetInfo, CLIPickListError>) -> Void)
    func pickAct(_ request: CLIPickActRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void)
    func pickScroll(_ request: CLIPickScrollRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void)
    func pickRun(_ request: CLIPickRunRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void)
    /// Keys, typed text or clipboard text, with no element (`dsctl pick keys`, `pick type`, `pick clipboard set`).
    func pickInput(_ request: CLIPickInputRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void)
    /// What the clipboard holds now (`dsctl pick clipboard`). A read: nothing is asked on the controller.
    func pickClipboard(_ done: @escaping (Result<CLIPickClipboard, CLIPickListError>) -> Void)
    func pickCancel() -> Bool
    /// What the person changed since the Agent's last call (nil: nothing). Asked before every `pick` call, and again
    /// after a refusal that says the person changed or is still changing the screen (`PickRegistry.personDiffCodes`).
    func pickPersonChanges(_ done: @escaping (CLIPickPersonChanges?) -> Void)
    /// The status line every reply ends with, and the screen lock that refuses every call while it lasts (nil: the
    /// host does not know; no line, no gate).
    func pickState(_ done: @escaping (CLIPickState?) -> Void)
}

/// A service that lacks a call answers `UNSUPPORTED_ACTION` in words (`cli.pick.unavailable.error`), never silently.
extension CLIPickService {
    private static func unavailable(_ command: String) -> String {
        L10n.t("cli.pick.unavailable.error", ["command": "dsctl " + command])
    }

    package func pickRead(app: String?, _ done: @escaping (Result<CLIPickReadResult, CLIPickListError>) -> Void) {
        done(.failure(CLIPickListError(code: "UNSUPPORTED_ACTION", reason: Self.unavailable("pick read"))))
    }

    package func pickTarget(query: String?, clear: Bool, _ done: @escaping (Result<CLIPickTargetInfo, CLIPickListError>) -> Void) {
        done(.failure(CLIPickListError(code: "UNSUPPORTED_ACTION", reason: Self.unavailable("pick target"))))
    }

    package func pickInput(_ request: CLIPickInputRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        done(.refused(code: "UNSUPPORTED_ACTION", reason: Self.unavailable("pick " + request.input.word), otherElement: nil))
    }

    package func pickClipboard(_ done: @escaping (Result<CLIPickClipboard, CLIPickListError>) -> Void) {
        done(.failure(CLIPickListError(code: "UNSUPPORTED_ACTION", reason: Self.unavailable("pick clipboard"))))
    }

    package func pickState(_ done: @escaping (CLIPickState?) -> Void) {
        done(nil)
    }

    /// A host that does not record the person (tests of other modules) has nothing to tell.
    package func pickPersonChanges(_ done: @escaping (CLIPickPersonChanges?) -> Void) {
        done(nil)
    }

    package func pickRun(_ request: CLIPickRunRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        done(.refused(code: "UNSUPPORTED_ACTION", reason: Self.unavailable("pick run"), otherElement: nil))
    }
}
