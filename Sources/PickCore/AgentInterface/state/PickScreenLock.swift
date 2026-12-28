// PICK-GO state (GO-3): a locked screen is the person leaving. Whatever
// the tier and wherever the controller is:
// - a run or an action in progress stops at once: held keys and mouse buttons are let go, the line in hand is not
//   finished, and the control session ends as on `Create + Options` (`SCREEN_LOCKED`);
// - while the screen stays locked every `dsctl pick` and `dsctl go` call is refused `SCREEN_LOCKED`, reads included
//   (the gate is `pickState`, which `dsctl` asks first);
// - once it is open again nothing resumes: the next call's reply says it was unlocked, so the Agent reads again.
// The lock is the one `SessionAvailability` reads (screen locked, asleep, or another user's session in front).
//
// Also here: the status line every reply ends with (§三 `@`).
import DSConfig
import Foundation
import DSBase
import DSProtocol
import DSRuntime
import PAL

extension AgentPickService {
    package static let screenLockedCode = "SCREEN_LOCKED"

    /// `SessionAvailability` saw the session go (or may have): when the screen is locked now, stop everything.
    package func sessionMayHaveLocked() {
        onMain { [self] in
            guard screenLocked() else { return }
            lockSeen = true
            let reason = Self.cliMsg("cli.go.err.screenLocked.error")
            if let q = queued {
                queued = nil
                clearQueueBanner(snapshot: q.snapshotAtEnqueue)
                q.done(.refused(code: Self.screenLockedCode, reason: reason, otherElement: nil))
            }
            guard isInControl else { return }
            // A drag is cancelled first (Esc, back to its source, let go there): letting go of held input would drop
            // it where it is.
            runningDrag?.cancel(code: Self.screenLockedCode, reason: reason)
            releaseHeldInput()
            log(L10n.t("app.agentPick.log.screenLocked.status"))
            endControl(code: Self.screenLockedCode, reason: reason)
        }
    }

    /// The status line, and the gate: `locked` refuses the call; `unlockedSinceLastCall` is said once.
    package func pickState(_ done: @escaping (CLIPickState) -> Void) {
        onMain { [self] in
            let locked = screenLocked()
            var unlocked = false
            if locked { lockSeen = true } else if lockSeen { lockSeen = false; unlocked = true }
            let front = frontmost()
            let read = cached.flatMap { snap in snap.pid == front?.pid ? snap : nil }
            done(CLIPickState(
                time: uptime(), app: front.map(displayName), window: read?.pageTitle,
                focus: read?.entries.first(where: { $0.cli.focused })?.cli.id, held: heldInputs(),
                locked: locked, unlockedSinceLastCall: unlocked))
        }
    }

    /// Admission for an acting call: refused while the screen is locked (the gate in `dsctl` may have been passed a
    /// moment before it locked).
    package func checkScreenOpen(_ done: (CLIPickOutcome) -> Void) -> Bool {
        guard screenLocked() else { return true }
        lockSeen = true
        done(.refused(code: Self.screenLockedCode, reason: Self.cliMsg("cli.go.err.screenLocked.error"), otherElement: nil))
        return false
    }
}
