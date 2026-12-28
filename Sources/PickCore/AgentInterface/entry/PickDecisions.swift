// PICK-EGO entry: what the person decides on the controller during an Agent session — take over (one place for every
// session kind), deny (one place), approve an element, approve a scroll, choose in `guide`. The swap setting is read in
// one place (`choiceButtons`, `choiceKeys`, `choiceKeyIds`).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// Approve and deny buttons, after the swap setting.
    package func choiceButtons() -> (approve: DesktopInput.Button, deny: DesktopInput.Button) {
        swapConfirm() ? (.circle, .cross) : (.cross, .circle)
    }

    /// Approve and deny as the keys' plain characters, after the swap setting, for the Agent's text replies only. A
    /// screen names the roles (`.confirm`, `.back`) and draws their icons (KEY-ICONS).
    package func choiceKeys() -> (approve: String, deny: String) {
        (PadKeys.symbol(for: .confirm, swapConfirm: swapConfirm()), PadKeys.symbol(for: .back, swapConfirm: swapConfirm()))
    }

    /// Approve and deny as controller key ids (`cross`, `circle`), after the swap setting, for the web bar, which draws
    /// them as icons.
    package func choiceKeyIds() -> (approve: String, deny: String) {
        (PadKeys.keys(for: .confirm, swapConfirm: swapConfirm()).first ?? "", PadKeys.keys(for: .back, swapConfirm: swapConfirm()).first ?? "")
    }

    /// `Create + Options`: stops whatever the Agent is doing (a session, an action held for the person, a pick run between
    /// steps) and ends the control
    /// session (N1), also between steps. False: nothing to stop. Every takeover plays its cue (a ring lingering after a
    /// finished act included). An act already performing finishes and says so (F1); a scroll part way says how far it got.
    package func takeOver(_ input: inout DesktopInput.Snapshot) -> Bool {
        guard isInControl else { return false }
        swallowChord(Self.takeoverChord, in: &input)
        endControl(code: "TAKEOVER", reason: Self.cliMsg("cli.pick.err.takeover.error"))
        return true
    }

    /// Something to stop: a session, a run, or the control session's glow.
    package var isInControl: Bool { active != nil || scriptAbort != nil || presence?.state.controlling == true }

    /// The takeover's effect, for `Create + Options` and for a locked screen (state/PickScreenLock.swift): everything
    /// the Agent is doing stops and the control session ends, with the takeover's cue.
    package func endControl(code: String, reason: String) {
        defer { presence?.end(.takeover, lead: AgentPickCue.takeover.length) }
        onTakeover()
        cue(.takeover, 0)
        if let session = active { record(session, outcome: code == "TAKEOVER" ? "takeover" : code) }
        stopHold(code: code, reason: reason)
        interruptActive(code: code, reason: reason)
        scriptAbort?(code, reason)
    }

    /// Deny (or leave `guide`): one place for every question kind. False: this session asks nothing.
    package func deny(_ session: ActiveSession, _ input: inout DesktopInput.Snapshot) -> Bool {
        let key: String
        switch session.kind {
        case .confirm: key = "cli.pick.err.declined.error"
        case .confirmInput: key = "cli.pick.err.declined.error"
        case .guideInput: key = "cli.pick.err.exitedGuide.error"
        case let .confirmDrag(_, guide): key = guide ? "cli.pick.err.exitedGuide.error" : "cli.pick.err.declined.error"
        case .guide: key = "cli.pick.err.exitedGuide.error"; stripAllControls(&input)
        default: return false
        }
        swallow(choiceButtons().deny, in: &input)
        cue(.deny, 0)
        record(session, outcome: "declined")
        finishActive(.refused(code: "DECLINED", reason: Self.cliMsg(key), otherElement: nil))
        return true
    }

    /// The call record for a decision, from whatever the session was about.
    package func record(_ session: ActiveSession, outcome: String) {
        switch session.kind {
        case let .scrolling(req):
            recordScrollDiagnostic(snapshot: session.snapshot, tier: session.tier ?? .direct, request: req, outcome: outcome)
        case let .directPending(entry, action, _, _):
            recordDiagnostic(snapshot: session.snapshot, tier: .direct, action: action, element: entry.cli, outcome: outcome)
        case let .confirm(entry, action, _, _):
            recordDiagnostic(snapshot: session.snapshot, tier: .confirm, action: action, element: entry.cli, outcome: outcome)
        case let .guide(_, action, _, _, selectedIndex):
            guard session.snapshot.entries.indices.contains(selectedIndex) else { return }
            recordDiagnostic(snapshot: session.snapshot, tier: .guide, action: action, element: session.snapshot.entries[selectedIndex].cli, outcome: outcome)
        case let .inputPending(req), let .confirmInput(req, _), let .guideInput(req, _):
            recordInputDiagnostic(snapshot: session.snapshot, tier: session.tier ?? .direct, input: req.input, outcome: outcome)
        case let .dragPending(plan), let .confirmDrag(plan, _):
            recordDragDiagnostic(snapshot: session.snapshot, tier: session.tier ?? .direct, plan: plan, outcome: outcome)
        case .preparing, .executing, .directLingering:
            break
        }
    }

    package func approveElement(_ session: ActiveSession, entry: TargetEntry, action: String, text: String?) {
        let snap = session.snapshot
        guard let proof = requireAnnounced(session) else { return }
        if snap.source == "app" { clearActiveVisuals(snapshot: snap, kind: session.kind) } else { speech.stop() }
        cue(.approve, panForEntry(entry, in: snap))
        // Approved: no second answer and no more asking while it may still wait for the person to be still.
        active?.kind = .preparing
        releaseElementAction(session, entry: entry) { [self] in performApproved(session, proof, entry: entry, action: action, text: text) }
    }

    private func performApproved(_ session: ActiveSession, _ proof: Announced, entry: TargetEntry, action: String, text: String?) {
        let snap = session.snapshot
        active?.kind = .executing
        executeElementAction(proof, snapshot: snap, entry: entry, action: action, text: text, keepWebOverlay: false) { [self] result in
            guard let current = active, current.token == session.token else { return }
            active = nil
            let stopped = stoppedAfterAct(current)
            switch result {
            case .failure(let err):
                recordDiagnostic(snapshot: snap, tier: .confirm, action: action, element: entry.cli, outcome: err.code)
                session.done?(.refused(code: err.code, reason: err.reason, otherElement: nil))
            case .success(let info):
                recordDiagnostic(snapshot: snap, tier: .confirm, action: action, element: entry.cli,
                                 outcome: stopped != nil ? "confirmed-stopped" : "confirmed", detail: info.fallbackReason)
                deliverActedOutcome(tier: .confirm, before: snap, actedElement: applyExecInfo(entry.cli, info: info), action: action,
                                    text: text, info: info, noRefresh: session.noRefresh, stopped: stopped, done: session.done)
            }
        }
    }

    /// `guide`: the person chose an element. A recommended one is the Agent's action; another one is the person's own
    /// choice (`CHOSE_OTHER`). `guide` never types for the Agent: fill / insert focus the input.
    package func chooseGuided(_ session: ActiveSession, candidates: [String], action: String, text: String?, selectedIndex: Int) {
        speech.stop()
        let snap = session.snapshot
        guard snap.entries.indices.contains(selectedIndex) else { return }
        let chosen = snap.entries[selectedIndex]
        let pan = panForEntry(chosen, in: snap)
        let recommended = candidates.contains(chosen.cli.id)
        guard let proof = requireAnnounced(session) else { return }
        if snap.source == "app" { clearActiveVisuals(snapshot: snap, kind: session.kind) }
        if recommended { cue(.approve, pan) } else { emitWebCue(.activate, pan) }
        active?.kind = .preparing
        releaseElementAction(session, entry: chosen) { [self] in
            performChosen(session, proof, chosen: chosen, recommended: recommended, action: action, text: text)
        }
    }

    private func performChosen(_ session: ActiveSession, _ proof: Announced, chosen: TargetEntry, recommended: Bool,
                               action: String, text: String?) {
        let snap = session.snapshot
        active?.kind = .executing
        let requested = (action == "fill" || action == "insert") ? "focus" : action
        let execAction = chosen.cli.actions.contains(requested) ? requested : "press"
        executeElementAction(proof, snapshot: snap, entry: chosen, action: execAction, text: nil, keepWebOverlay: false) { [self] result in
            guard let current = active, current.token == session.token else { return }
            active = nil
            let stopped = stoppedAfterAct(current)
            switch result {
            case .failure(let err):
                recordDiagnostic(snapshot: snap, tier: .guide, action: execAction, element: chosen.cli, outcome: err.code)
                session.done?(.refused(code: err.code, reason: err.reason, otherElement: nil))
            case .success(let info) where recommended:
                recordDiagnostic(snapshot: snap, tier: .guide, action: action, element: chosen.cli, outcome: "guided", detail: info.fallbackReason)
                deliverActedOutcome(tier: .guide, before: snap, actedElement: applyExecInfo(chosen.cli, info: info), action: action,
                                    text: text, info: info, noRefresh: session.noRefresh, stopped: stopped, done: session.done)
            case .success:
                recordDiagnostic(snapshot: snap, tier: .guide, action: execAction, element: chosen.cli, outcome: "chose-other")
                deliverActWithDelta(before: snap, actedElement: chosen.cli, noRefresh: session.noRefresh, stopped: stopped, build: { delta in
                    .refused(code: "CHOSE_OTHER", reason: Self.cliMsg("cli.pick.err.choseOther.error"), otherElement: chosen.cli, delta: delta)
                }, done: session.done)
            }
        }
    }
}
