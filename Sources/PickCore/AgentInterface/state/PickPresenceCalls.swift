// PICK-EGO state: the presence (N1 edge glow and the Agent control session, N4 target glow) joined to the service: its
// cue, log and timers, the app-quit notification, and the Agent's calls as the `dsctl` socket forwards them
// (`ToolHost+Pick`). The windows that draw it are the wiring's to give; the decisions are in PickPresence.
import DSBase
import DSConfig
import DSRuntime
import Foundation

extension AgentPickService {
    package func attachPresence(display: PickPresenceDisplay) {
        guard presence == nil else { return }
        let control = PickPresenceControl(display: display)
        control.cue = { [weak self] in self?.cue($0, 0) ?? false }
        control.log = { [weak self] in self?.log($0) }
        control.after = { [weak self] delay, work in self?.after(delay) { self?.onMain(work) } }
        control.isBusy = { [weak self] in self?.isControlling == true }
        control.color = { [weak self] in self?.highlightColor() ?? "" }
        control.tone = { [weak self] in self?.presenceTone() ?? .healthy }
        control.onEdge = { [weak self] on in self?.edgeChanged(on) }
        presence = control
        // The glow's colour follows the rules: a configuration change, or a confirmation adopted on the controller.
        Configuration.observeLive { [weak self] _ in self?.onMain { self?.presence?.refreshTone() } }
        let permissionsChanged = permissions.onChange
        permissions.onChange = { [weak self] in
            permissionsChanged()
            self?.onMain { self?.presence?.refreshTone() }
        }
        if let pinnedApp { control.bind((pinnedApp.pid, displayName(pinnedApp))) }
        guard quitObserver == nil else { return }
        quitObserver = observeQuit { [weak self] pid in self?.presence?.appQuit(pid) }
    }

    /// The edge glow's tone (N1): red only when the effective stillness guard is off and the effective tier for the
    /// Agent's target is `direct`. The target is the bound app (`pick target`), else the front app; the page's domain
    /// counts when the last read was of that app. Read only (`peek`): drawing never changes the permissions.
    package func presenceTone() -> PickGlowTone {
        guard let app = pinnedApp ?? lastObservedFront ?? frontmost() else {
            return PickGlowTone.of(stillnessGuard: permissions.peekStillnessGuard, tier: permissions.peek(bundle: nil, domain: nil).effective)
        }
        let domain = cached?.pid == app.pid ? cached?.domain : nil
        return PickGlowTone.of(stillnessGuard: permissions.peekStillnessGuard,
                               tier: permissions.peek(bundle: app.bundle, domain: domain).effective)
    }

    /// AIDA: which Agent works the computer now, told with its act before the act is announced. `onWorking` hears its
    /// name when the strip shows an act of it, and nil when the control session ends.
    package func agentActs(_ agent: String?) { onMain { [self] in acting = agent } }
    private func edgeChanged(_ on: Bool) {
        if !on { acting = nil }
        if !on || acting != nil { onWorking(acting) }
    }
    /// Ends the control session if `agent` has it and nothing is in progress (its turn is over).
    package func agentFinished(_ agent: String) {
        onMain { [self] in if acting == agent, !isControlling { presence?.end(.cleared) } }
    }

    /// An Agent call arrived: the control session starts, or stays on. Returns `done` wrapped so that the reply keeps
    /// the session on too, or ends it when the reply says the person took over (`stop` gives the reply's code).
    package func agentCall<T>(_ done: @escaping (T) -> Void, stop: @escaping (T) -> String? = { _ in nil }) -> (T) -> Void {
        onMain { [self] in
            if presence?.state.controlling != true { controllerSessionStarted() }
            presence?.called()
        }
        return { [weak self] reply in
            self?.onMain { [weak self] in
                if let why = stop(reply).flatMap(PickSessionEnd.of(code:)) { self?.presence?.end(why) } else { self?.presence?.called(starts: false) }
            }
            done(reply)
        }
    }

    /// An acting call (`pick` act, `scroll`, `run`): `agentCall`, and the reply ends its row on the strip (GO-8). `why`:
    /// the call's own. A refusal that comes while another call's step is in progress is not about that step.
    package func agentStep(why: String? = nil, _ done: @escaping (CLIPickOutcome) -> Void) -> (CLIPickOutcome) -> Void {
        let answer = agentCall(done, stop: Self.stopCode)
        return { [weak self] outcome in
            self?.onMain { [weak self] in
                guard let self, let end = PickStepEnd.of(outcome), end.missed == nil || !isControlling else { return }
                presence?.stepEnded(end, why: why)
            }
            answer(outcome)
        }
    }

    /// `pick cancel`: stops what is running and ends the control session.
    package func agentCancel() -> Bool {
        let stopped = pickCancel()
        onMain { [self] in presence?.end(.cancelled) }
        return stopped
    }

    /// `pick target clear` ends the session too when nothing else is running.
    package func agentClearedTarget() {
        onMain { [self] in if !isControlling { presence?.end(.cleared) } }
    }

    /// The code of a reply that stopped: a refusal's, or the failed step's in a `pick run`.
    package static func stopCode(_ outcome: CLIPickOutcome) -> String? {
        switch outcome {
        case .refused(let code, _, _, _): return code
        case .ran(let report): return report.failure?.code
        case .scrolledInterrupted(let report): return report.stopCode
        case .acted, .scrolled, .sent: return nil
        }
    }

    package static func stopCode<T>(_ result: Result<T, CLIPickListError>) -> String? {
        if case .failure(let err) = result { return err.code }
        return nil
    }
}
