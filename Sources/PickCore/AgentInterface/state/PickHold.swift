// PICK-EGO collaboration: hold until the person is still. The person's activity never stops the Agent; every Agent
// action, once announced and past its tier's delay, is held right before it is performed while the person uses the
// mouse, keyboard or controller, and released once they have been still for `PickRegistry.personQuietSeconds`.
// Seen (the header and glow), felt (a hold cue, a release cue) and logged; the Agent gets a progress line. Event-driven:
// one quiet timer, armed for when the quiet period would end after the last input and armed again from there if the
// person moved meanwhile; one deadline (`PickRegistry.personBusySeconds`) hands the action back (`PERSON_BUSY`).
// Only takeover and `pick cancel` stop a held action (and declining, in the tiers that ask).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// One Agent action waiting for the person to be still.
package struct PickHold {
    package var serial: Int
    package var startedAt: Date
    /// The action is still wanted (its session or bring-forward is the current one).
    package var isLive: () -> Bool
    /// A stop answered here (a bring-forward has no session whose interrupt would answer it).
    package var onStop: ((String, String) -> Void)?
    package var end: (PickHoldEnd) -> Void
}

package enum PickHoldEnd: Equatable {
    /// Go: `held` says whether it waited (then the target is checked once more before it is performed).
    case released(held: Bool)
    /// The person kept working until the deadline: nothing is performed.
    case busy
}

extension AgentPickService {
    /// The person used the mouse, keyboard or controller within the quiet period.
    package var personIsActive: Bool {
        guard let last = person.lastInput else { return false }
        return now().timeIntervalSince(last) < PickRegistry.personQuietSeconds
    }

    /// The gate every Agent action passes right before it is performed. Answers `.released(held: false)` at once when
    /// the person is still; otherwise holds (cue, header, log, progress) and answers later.
    package func releaseWhenStill(isLive: @escaping () -> Bool, onProgress: ((String) -> Void)?,
                          onStop: ((String, String) -> Void)? = nil, _ end: @escaping (PickHoldEnd) -> Void) {
        guard personIsActive else { presence?.approved(); end(.released(held: false)); return }
        if hold != nil { finishHold(cue: nil, logKey: "pick.log.hold.stopped.status") }
        holdSerial += 1
        let serial = holdSerial
        hold = PickHold(serial: serial, startedAt: now(), isLive: isLive, onStop: onStop, end: end)
        cue(.hold, 0)
        presence?.holding(true)
        log(L10n.t("pick.log.hold.start.status"))
        onProgress?(Self.cliMsg("cli.pick.progress.held.status"))
        armQuiet(serial)
        after(PickRegistry.personBusySeconds) { [self] in holdDeadline(serial) }
    }

    /// The gate for a session's action: live while that session is the current one.
    package func releaseWhenStill(session token: Int, _ end: @escaping (PickHoldEnd) -> Void) {
        releaseWhenStill(isLive: { [weak self] in self?.active?.token == token }, onProgress: active?.onProgress, end)
    }

    /// Fires when the quiet period after the last input would end; armed again from there if the person moved since.
    private func armQuiet(_ serial: Int) {
        let idle = person.lastInput.map { now().timeIntervalSince($0) } ?? PickRegistry.personQuietSeconds
        after(max(0.01, PickRegistry.personQuietSeconds - idle)) { [self] in quietElapsed(serial) }
    }

    private func quietElapsed(_ serial: Int) {
        guard let current = hold, current.serial == serial else { return }
        guard current.isLive() else { finishHold(cue: nil, logKey: "pick.log.hold.stopped.status"); return }
        if personIsActive { armQuiet(serial); return }
        let waited = Int(now().timeIntervalSince(current.startedAt).rounded())
        finishHold(cue: .release, logKey: "pick.log.hold.release.status", values: ["seconds": waited])
        current.end(.released(held: true))
    }

    private func holdDeadline(_ serial: Int) {
        guard let current = hold, current.serial == serial else { return }
        guard current.isLive() else { finishHold(cue: nil, logKey: "pick.log.hold.stopped.status"); return }
        finishHold(cue: .handBack, logKey: "pick.log.hold.busy.status")
        current.end(.busy)
    }

    /// Takeover or `pick cancel` during a hold: the held action is not performed. True when the stop was answered
    /// here (a bring-forward); a session's stop is answered by its own interrupt.
    @discardableResult
    package func stopHold(code: String, reason: String) -> Bool {
        guard let current = hold else { return false }
        finishHold(cue: nil, logKey: "pick.log.hold.stopped.status")
        guard let onStop = current.onStop else { return false }
        onStop(code, reason)
        return true
    }

    /// The session a hold belonged to ended another way (stillness guard, a lost page): the hold goes too.
    package func dropHoldIfOver() {
        guard let current = hold, !current.isLive() else { return }
        finishHold(cue: nil, logKey: "pick.log.hold.stopped.status")
    }

    private func finishHold(cue which: AgentPickCue?, logKey: String, values: [String: Any] = [:]) {
        hold = nil
        presence?.holding(false)
        if let which { cue(which, 0) }
        log(L10n.t(logKey, values))
    }

    package static func personBusy() -> CLIPickListError {
        CLIPickListError(code: "PERSON_BUSY", reason: cliMsg("cli.pick.err.personBusy.error", ["seconds": Int(PickRegistry.personBusySeconds)]))
    }

    package static func changedByPerson(_ what: String) -> CLIPickListError {
        CLIPickListError(code: "CHANGED_BY_PERSON", reason: cliMsg("cli.pick.err.changedByPerson.error", ["what": what]))
    }
}
