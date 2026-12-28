import DSConfig
import Foundation
import PickCore

/// PICK-EGO wiring: connects `StoreToolHost` (the `dsctl` socket handler) to `AgentPickService.shared`. Forwards only;
/// every acting call passes `onProgress` through, so streamed progress reaches the caller. Every call is an Agent call
/// for the control session (N1, `agentCall` in PickPresenceWiring).
extension StoreToolHost: CLIPickService {
    /// The service the socket reaches; tests point it at their own.
    package static var pickService = AgentPickService.shared
    private var pick: AgentPickService { Self.pickService }

    package func agentStatusSnapshot(_ done: @escaping (CLIAgentStatusSnapshot) -> Void) {
        pick.agentStatusSnapshot(pick.agentCall(done))
    }

    package func pickList(refresh: Bool, app: String?, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) {
        pick.pickList(refresh: refresh, app: app, pick.agentCall(done, stop: AgentPickService.stopCode))
    }

    package func pickRead(app: String?, _ done: @escaping (Result<CLIPickReadResult, CLIPickListError>) -> Void) {
        pick.pickRead(app: app, pick.agentCall(done, stop: AgentPickService.stopCode))
    }

    package func pickTarget(query: String?, clear: Bool, _ done: @escaping (Result<CLIPickTargetInfo, CLIPickListError>) -> Void) {
        let answer = pick.agentCall(done, stop: AgentPickService.stopCode)
        pick.pickTarget(query: query, clear: clear) { [pick] reply in
            answer(reply)
            if clear { pick.agentClearedTarget() }
        }
    }

    package func pickAct(_ request: CLIPickActRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        pick.agentActs(request.agent)
        pick.pickAct(request, onProgress: onProgress, pick.agentStep(why: request.why, done))
    }

    package func pickScroll(_ request: CLIPickScrollRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        pick.agentActs(request.agent)
        pick.pickScroll(request, onProgress: onProgress, pick.agentStep(why: request.why, done))
    }

    package func pickRun(_ request: CLIPickRunRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        pick.agentActs(request.agent)
        pick.pickRun(request, onProgress: onProgress, pick.agentStep(why: request.why, done))
    }

    package func pickInput(_ request: CLIPickInputRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        pick.agentActs(request.agent)
        pick.pickInput(request, onProgress: onProgress, pick.agentStep(why: request.why, done))
    }

    package func pickClipboard(_ done: @escaping (Result<CLIPickClipboard, CLIPickListError>) -> Void) {
        pick.pickClipboard(pick.agentCall(done, stop: AgentPickService.stopCode))
    }

    package func pickCancel() -> Bool {
        pick.agentCancel()
    }

    /// The status line and the screen-lock gate: not an Agent call of its own (it opens no control session).
    package func pickState(_ done: @escaping (CLIPickState?) -> Void) {
        pick.pickState { done($0) }
    }

    package func pickPersonChanges(_ done: @escaping (CLIPickPersonChanges?) -> Void) {
        pick.pickPersonChanges(pick.agentCall(done))
    }
}
