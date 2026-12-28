// PICK-EGO state: announce, the one step between the check and the action. It draws what the Agent is about to do
// (the page's own overlay, or the shared native overlay), plays the cue, tells the phase-3 hooks, and only then hands
// out the `Announced` proof that every perform function asks for. No highlight means no action, and the reply says why.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// Proof that the person was shown what the Agent is about to do. Only `AgentPickService.announce` (and
/// `announceActivation`) make one, and every perform function and injected perform closure asks for one, so performing
/// without announcing does not compile.
package struct Announced {
    package let token: Int
    /// The announcement's cue was played (set after it played; an announcement whose cue failed is refused instead).
    /// False for a redraw, which plays no cue, and when unattended without the controller (state/PickControllerAway).
    package let cueFelt: Bool
    /// When it was shown.
    package let at: Date

    fileprivate init(token: Int, cueFelt: Bool, at: Date) {
        self.token = token
        self.cueFelt = cueFelt
        self.at = at
    }
}

#if DEBUG
extension Announced {
    /// Adapter tests only (an adapter driven without the service). Not in release builds.
    package static func forAdapterTests(token: Int = 0, at: Date = AppEngine.clock.wallNow) -> Announced {
        Announced(token: token, cueFelt: true, at: at)
    }
}
#endif

/// What an announcement shows, for the phase-3 hooks: N1 (screen-edge glow) and N4 (target glow).
package struct PickAnnouncement: Equatable {
    package enum Kind: Equatable { case act, scroll, activate, input, wait }
    package var token: Int
    package var kind: Kind
    package var pid: ProcessID
    package var source: String
    /// The element, in the snapshot's coordinates (web: page CSS pixels; app: global points). Nil for a whole-page scroll.
    package var target: PickRect?
    /// The step waits for the person's answer (confirm, guide): the edge glow pulses. False: full-auto, done at once,
    /// the glow keeps breathing.
    package var asks = false
    /// What the step does: the only source of the strip's rows (GO-8), for a single act and for a script's step alike.
    package var step: PickStepFact? = nil
    /// Why, in the Agent's words: the step's own; nil when it wrote none.
    package var why: String? = nil
    /// A drag's other end, in the same coordinates as `target`.
    package var other: PickRect? = nil
    /// `target` and `other` as global screen points, for the strip to keep clear of; filled in by `announce`. Empty when
    /// there is no target, or a page's place on the screen is not known.
    package var boxes: [CGRect] = []

    package init(token: Int, kind: Kind, pid: ProcessID, source: String, target: PickRect? = nil, asks: Bool = false,
                 step: PickStepFact? = nil, why: String? = nil, other: PickRect? = nil) {
        self.token = token; self.kind = kind; self.pid = pid; self.source = source
        self.target = target; self.asks = asks; self.step = step; self.why = why; self.other = other
    }
}

extension AgentPickService {
    /// Plays an Agent cue; a refused cue is recorded, never dropped. With the controller away nothing is played: that
    /// is said once per control session instead (state/PickControllerAway.swift).
    @discardableResult
    package func cue(_ cue: AgentPickCue, _ pan: Double) -> Bool {
        guard controllerHere() else { return false }
        let felt = emitCue(cue, pan)
        if !felt { log(L10n.t("app.agentPick.log.cueFailed", ["cue": cue.rawValue])) }
        return felt
    }

    /// Draws `web` (a `hints.open` request) or `native` (the shared overlay), then plays `cue` and tells `onAnnounce`.
    /// A redraw of the same request passes `cue: nil`. A cue the voice coil refuses refuses the announcement (the
    /// person would not feel it), so nothing is performed. With the controller away: refused `CONTROLLER_AWAY` before
    /// anything is drawn, or, unattended, announced without the cue.
    package func announce(_ what: PickAnnouncement, snapshot: LoadedSnapshot, cue: (AgentPickCue, Double)?, web: [String: Any],
                  native: @escaping (PickOverlay) -> Void, _ done: @escaping (Result<Announced, CLIPickListError>) -> Void) {
        let verdict = cue == nil ? PickPreflight.ControllerVerdict.here : controllerVerdict(snapshot)
        if verdict == .away { done(.failure(PickPreflight.controllerAway())); return }
        var what = what
        what.boxes = [what.target, what.other].compactMap { $0 }.compactMap { Self.screenBox($0, in: snapshot) }
        let finish = { [self, what] in
            // N1: the first announcement turns the screen-edge glow on with its own cue; this one follows it.
            let lead = presence?.announced(what) ?? 0
            onAnnounce(what)
            guard let cue else { done(.success(Announced(token: what.token, cueFelt: false, at: now()))); return }
            // GO-5: in a `go` run the announcement slides from the last target to this one (state/PickGoFeel).
            let (played, later) = goAnnouncementCue(cue, kind: what.kind, lead: lead)
            announceCue(played, token: what.token, lead: lead + later, verdict: verdict, done)
        }
        guard snapshot.source == "web" else {
            guard let overlay else {
                done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.noHighlight.error"))))
                return
            }
            native(overlay)
            // Seen first, then done.
            overlay.canvas.settled { [self] seen in
                onMain {
                    if seen { finish() } else { done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.noHighlight.error")))) }
                }
            }
            return
        }
        guard let page = webPage(for: snapshot) else { done(.failure(Self.webDisconnected(snapshot.appName))); return }
        page.request("hints.open", page.args(web)) { [self] reply in
            onMain {
                switch reply {
                case .success: finish()
                case .failure(let err):
                    let raw = PickWebError.remote(err).map { PickWebError.baseCode($0.code) }
                    let stale = raw == "stale-id" || raw == "tab-changed"
                    done(.failure(CLIPickListError(
                        code: stale ? "STALE_ELEMENT" : "NOT_PICKABLE",
                        reason: Self.cliMsg(stale ? "cli.pick.err.overlayStale.error" : "cli.pick.err.overlayOpenFailed.error"))))
                }
            }
        }
    }

    /// The announcement's cue: played (one that does not play refuses, with why), or, unattended without the
    /// controller, skipped and said once.
    private func announceCue(_ cue: (AgentPickCue, Double), token: Int, lead: Double, verdict: PickPreflight.ControllerVerdict,
                             _ done: @escaping (Result<Announced, CLIPickListError>) -> Void) {
        guard verdict == .here else {
            goingUnattended()
            done(.success(Announced(token: token, cueFelt: false, at: now())))
            return
        }
        playCue(cue, after: lead) { [self] felt in
            guard felt else { done(.failure(cueRefused(cue.0))); return }
            done(.success(Announced(token: token, cueFelt: true, at: now())))
        }
    }

    /// The handler of a session's announcement: stores the proof (then `next`), or ends the session with the reason.
    /// A redraw keeps the first proof (its time is when the person was first shown the action).
    package func settleAnnouncement(_ token: Int, then next: ((Announced) -> Void)? = nil) -> (Result<Announced, CLIPickListError>) -> Void {
        { [self] result in
            guard let current = active, current.token == token else { return }
            switch result {
            case .failure(let err):
                finishActive(.refused(code: err.code, reason: err.reason, otherElement: nil))
            case .success(let proof):
                if current.announced == nil { active?.announced = proof }
                next?(active?.announced ?? proof)
            }
        }
    }

    /// The proof stored on a session. Nothing is performed that was not announced first: a failed announcement already
    /// ended the session, so a live one without a proof is still waiting for its cue (F7: `cueFelt` only after the
    /// cue played). A decision pressed in that moment does nothing and is logged; the prompt stays.
    package func requireAnnounced(_ session: ActiveSession) -> Announced? {
        if let proof = session.announced { return proof }
        log(L10n.t("pick.log.decisionBeforeCue.status"))
        return nil
    }

    /// Bringing the target app to the front is an action too, and never silent: announced before it happens (the
    /// edge glow, a pulse on the app's glow, the `front` cue, a log line). A refused cue refuses the bring-forward;
    /// the controller away refuses it before anything shows, unless unattended (then no cue).
    package func announceActivation(_ target: AppRef, why: String? = nil, _ done: @escaping (Result<Announced, CLIPickListError>) -> Void) {
        let verdict = controllerVerdict(app: target)
        if verdict == .away { done(.failure(PickPreflight.controllerAway())); return }
        let token = allocateToken()
        let what = PickAnnouncement(token: token, kind: .activate, pid: target.pid, source: isBrowser(target.bundle) ? "web" : "app",
                                    target: nil, step: .activate(app: displayName(target)), why: why)
        let lead = presence?.announced(what) ?? 0
        onAnnounce(what)
        log(L10n.t("app.agentPick.log.activating", ["app": displayName(target)]))
        announceCue((.front, 0), token: token, lead: lead, verdict: verdict, done)
    }

    /// A script's named wait (`w`, `wait`) is told like any step. It touches nothing: no highlight, no cue of its own
    /// (GO-5's heartbeat is the run's).
    package func announceWait(for name: String?, snapshot: LoadedSnapshot, why: String?) {
        let what = PickAnnouncement(token: allocateToken(), kind: .wait, pid: snapshot.pid, source: snapshot.source,
                                    step: .wait(name: name), why: why)
        _ = presence?.announced(what)
        onAnnounce(what)
    }

    /// An element's box as global screen points. Nil: a page whose place on the screen is not known.
    package static func screenBox(_ rect: PickRect, in snapshot: LoadedSnapshot) -> CGRect? {
        snapshot.source == "web" ? webScreenBox(rect, in: snapshot) : rect.cgRect
    }
}
