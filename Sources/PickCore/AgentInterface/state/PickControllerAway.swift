// PICK-EGO state: Agent actions while this Mac's controller is away (unplugged, out of range, or switched to another
// Mac; 2026-12-03 maintainer decision). Decided by tier, read only (`peek`, `peekStillnessGuard`), and the reply says
// the real reason:
// - away, and the tier or the stillness guard needs the controller (confirm, guide, or direct with the guard on):
//   refused `CONTROLLER_AWAY` before anything is announced or held, and again where an action is released;
// - away, effective tier `direct` with the guard off (the person confirmed that three times): unattended, the action
//   goes ahead without haptic cues; the glow, the header, the log and the hold for the person all stay. Said once per
//   control session, in the log and in the reply;
// - here, but a cue does not play: refused as a playback failure, with its reason (state/PickAnnouncement.swift).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// The verdict for a target. `pageKnown` false: a browser whose page has not been read, so its tier is not known
    /// yet; it is decided again once the page is read.
    package func controllerVerdict(bundle: String?, domain: String?, pageKnown: Bool = true) -> PickPreflight.ControllerVerdict {
        guard !controllerHere() else { return .here }
        let tier = pageKnown ? permissions.peek(bundle: bundle, domain: domain).effective : nil
        return PickPreflight.controller(present: false, tier: tier, stillnessGuard: permissions.peekStillnessGuard)
    }

    package func controllerVerdict(_ snapshot: LoadedSnapshot) -> PickPreflight.ControllerVerdict {
        controllerVerdict(bundle: snapshot.bundle, domain: snapshot.domain)
    }

    /// The verdict for an app about to be brought forward or admitted: a page read of it counts for its domain.
    package func controllerVerdict(app target: AppRef) -> PickPreflight.ControllerVerdict {
        let knownDomain = (cached?.pid == target.pid && cached?.bundle == target.bundle) ? cached?.domain : nil
        let pageKnown = !isBrowser(target.bundle) || knownDomain != nil
        return controllerVerdict(bundle: target.bundle, domain: knownDomain, pageKnown: pageKnown)
    }

    /// Admission: the call is answered here when the controller is away and the target needs it.
    package func checkControllerHere(_ target: AppRef, _ done: (CLIPickOutcome) -> Void) -> Bool {
        guard controllerVerdict(app: target) == .away else { return true }
        let err = PickPreflight.controllerAway()
        done(.refused(code: err.code, reason: err.reason, otherElement: nil))
        return false
    }

    /// Where an action is released (after the tier's delay or a hold): the controller may have left meanwhile. Nil:
    /// go ahead (unattended says so once).
    package func controllerStillAllows(_ verdict: PickPreflight.ControllerVerdict) -> CLIPickListError? {
        switch verdict {
        case .here: return nil
        case .unattended: goingUnattended(); return nil
        case .away: return PickPreflight.controllerAway()
        }
    }

    /// Going ahead without the controller: said once per control session, in the log and in the next reply.
    package func goingUnattended() {
        guard !controllerAwaySaid else { return }
        controllerAwaySaid = true
        controllerAwayNotePending = true
        log(L10n.t("app.agentPick.log.controllerAwayUnattended.status"))
    }

    /// The unattended note for the reply being sent, once.
    package func takeControllerAwayNote() -> String? {
        guard controllerAwayNotePending else { return nil }
        controllerAwayNotePending = false
        return Self.cliMsg("cli.pick.controllerAway.unattended.status")
    }

    /// A new control session: the unattended note is said again in it.
    package func controllerSessionStarted() {
        controllerAwaySaid = false
        controllerAwayNotePending = false
    }

    /// The controller is here and the announcement's cue did not play: the person was not told, so nothing is done.
    /// The reason: the haptics switch, the cue's own switch, or the voice coil not taking it.
    package func cueRefused(_ cue: AgentPickCue) -> CLIPickListError {
        let reason = Self.cliMsg(cueFailureReason(cue) ?? "cli.pick.cueReason.player.label")
        return CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.cuePlayback.error", ["reason": reason]))
    }
}
