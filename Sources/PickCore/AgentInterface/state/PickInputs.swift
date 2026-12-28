// PICK-KEYS state: a step that names no element. Key combinations or one line of typed text for whatever has the
// keyboard in the target app, or text for the clipboard (`dsctl pick keys`, `pick type`, `pick clipboard set`). It goes
// the way a scroll goes: the target app in front, one fresh read, the tier (direct / confirm / guide), the announcement
// with its cue, the hold while the person works, then the keys, a read back, and a reply that says what really went out.
// Reading the clipboard (`dsctl pick clipboard`) asks nothing: it is a read, logged.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package func pickInput(_ request: CLIPickInputRequest, _ done: @escaping (CLIPickOutcome) -> Void) {
        pickInput(request, onProgress: nil, done)
    }

    package func pickInput(_ request: CLIPickInputRequest, onProgress: ((String) -> Void)?, _ reply: @escaping (CLIPickOutcome) -> Void) {
        let recorded = recording(.input, asked: Self.inputAsked(request.input), reply)
        onMain { [self] in
            guard let target = admit(appQuery: request.app, forScroll: false, recorded) else { return }
            let done = noting(appMatchNote(query: request.app, bound: target), recorded)
            // A known `guide` tier without `--why` is refused before any window is switched.
            if !request.input.readOnly, knownTierNeedsWhy(target: target, why: request.why) { done(Self.needsWhy()); return }
            frontAndRead(target, payload: .input(request), onProgress: onProgress, done) { [self] token, fresh in
                beginInput(token: token, request: request, against: fresh, onProgress: onProgress, done: done)
            }
        }
    }

    /// The clipboard as it is now. Nothing is asked on the controller; the read is logged, and it shows in the control
    /// session like any other read.
    package func pickClipboard(_ done: @escaping (Result<CLIPickClipboard, CLIPickListError>) -> Void) {
        onMain { [self] in
            let board = clipboardRead()
            log(L10n.t("app.agentPick.log.clipboardRead", ["count": board.concealed ? 0 : board.chars]))
            done(.success(board))
        }
    }

    /// What the call record and the log say was asked: the keys by name, text by its length only.
    package static func inputAsked(_ input: CLIPickInput) -> String {
        switch input {
        case .keys: return "keys " + input.combos.joined(separator: " ")
        case .type(let text): return "type \(text.count) chars"
        case .clipboard(let text): return "clipboard set \(text.count) chars"
        }
    }

    package func recordInputDiagnostic(snapshot: LoadedSnapshot, tier: AgentTier, input: CLIPickInput, outcome: String) {
        log(L10n.t("app.agentPick.log.record", [
            "target": snapshot.domain ?? snapshot.bundle ?? "?", "tier": tier.rawValue, "action": Self.inputAsked(input), "outcome": outcome,
        ]))
    }

    // MARK: The tier's session

    package func beginInput(token: Int, request: CLIPickInputRequest, against snapshot: LoadedSnapshot,
                    stepProgress: (step: Int, total: Int)? = nil, directLeadOverride: Double? = nil,
                    onProgress: ((String) -> Void)? = nil, done: @escaping (CLIPickOutcome) -> Void) {
        // Keys that only select, copy or move the view change nothing: sent without asking, whatever the tier.
        let tier = request.input.readOnly ? .direct : permissions.resolve(bundle: snapshot.bundle, domain: snapshot.domain).effective
        let why = request.why?.trimmingCharacters(in: .whitespacesAndNewlines)
        if tier == .guide, (why ?? "").isEmpty { finishPreparing(token: token, outcome: Self.needsWhy()); return }
        if controllerVerdict(snapshot) == .away {
            let err = PickPreflight.controllerAway()
            finishPreparing(token: token, outcome: .refused(code: err.code, reason: err.reason, otherElement: nil))
            return
        }
        switch tier {
        case .direct:
            active = ActiveSession(token: token, snapshot: snapshot, tier: .direct, kind: .inputPending(request: request),
                                   noRefresh: request.noRefresh, stepProgress: stepProgress, directLeadOverride: directLeadOverride,
                                   onProgress: onProgress, done: done)
            startDirectInput(token: token, request: request, snapshot: snapshot, why: why, lead: directLeadOverride ?? timing.directLead)
        case .confirm, .guide:
            let guide = tier == .guide
            active = ActiveSession(token: token, snapshot: snapshot, tier: tier,
                                   kind: guide ? .guideInput(request: request, why: why ?? "") : .confirmInput(request: request, why: why),
                                   noRefresh: request.noRefresh, stepProgress: stepProgress, onProgress: onProgress, done: done)
            showInputPrompt(token: token, snapshot: snapshot, request: request, why: why, isGuide: guide, stepProgress: stepProgress, cue: (.ask, 0))
            emitWaitProgress(onProgress, kind: guide ? "guide" : "confirm", snapshot: snapshot, stepProgress: stepProgress)
            if guide, speechEnabled() { speech.speak(why ?? "", language: uiLanguage()) }
            scheduleTimeout(token: token)
            startAskReminderLoop(token: token)
        }
    }

    /// `direct`: the announcement with its cue, the tier's reaction delay, the hold while the person works, then the
    /// keys. The takeover chord held before anything shows refuses at once.
    package func startDirectInput(token: Int, request: CLIPickInputRequest, snapshot: LoadedSnapshot, why: String?, lead: Double) {
        if Self.takeoverChord.isSubset(of: lastButtons) {
            cue(.takeover, 0)
            recordInputDiagnostic(snapshot: snapshot, tier: .direct, input: request.input, outcome: "takeover")
            finishPreparing(token: token, outcome: .refused(code: "TAKEOVER", reason: Self.cliMsg("cli.pick.err.takeover.error"), otherElement: nil))
            return
        }
        showDirectInput(token: token, snapshot: snapshot, request: request, why: why, cue: (.act, 0)) { [self] proof in
            let go = { [self] in
                guard let session = active, session.token == token, case .inputPending = session.kind else { return }
                releaseInput(session, proof, request: request, tier: .direct)
            }
            if lead <= 0 { go() } else { after(lead) { go() } }
        }
    }

    /// The person approved (`confirm`, `guide`): the approve cue, then the same release and perform as `direct`.
    package func approveInput(_ session: ActiveSession, request: CLIPickInputRequest) {
        guard let tier = session.tier, let proof = requireAnnounced(session) else { return }
        clearActiveVisuals(snapshot: session.snapshot, kind: session.kind)
        cue(.approve, 0)
        // Approved: no second answer and no more asking while it may still wait for the person to be still.
        active?.kind = .preparing
        releaseInput(session, proof, request: request, tier: tier)
    }

    /// Held while the person works (PickRelease), checked again after a wait, then performed.
    private func releaseInput(_ session: ActiveSession, _ proof: Announced, request: CLIPickInputRequest, tier: AgentTier) {
        releaseScroll(token: session.token, snapshot: session.snapshot, refuse: { [self] err in
            recordInputDiagnostic(snapshot: session.snapshot, tier: tier, input: request.input, outcome: err.code)
            finishActive(.refused(code: err.code, reason: err.reason, otherElement: nil))
        }) { [self] in
            guard active?.token == session.token else { return }
            goPerforming(pan: nil)   // GO-5: keys, typing, the clipboard, where the focus is
            performInput(proof, token: session.token, tier: tier, snapshot: session.snapshot, request: request)
        }
    }

    // MARK: Performing

    /// The gap between two key combinations: an app takes ⌘A in before ⌘C reads the selection.
    package static let keyComboGap = 0.09

    /// The announced step itself. Keys and typed text go only while the target app is still in front; a combination
    /// not sent because the app changed or a stop arrived is said as not sent.
    package func performInput(_ proof: Announced, token: Int, tier: AgentTier, snapshot: LoadedSnapshot, request: CLIPickInputRequest) {
        guard let session = active, session.token == token, proof.token == token else { return }
        let keepLinger = tier == .direct && timing.directLinger > 0 && session.stepProgress == nil
        active?.kind = .executing

        let finish = { [self] (sent: Int, failure: CLIPickListError?) in
            guard let current = active, current.token == token else { return }
            let stopped = stoppedAfterAct(current)
            if let failure, sent == 0 {
                clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
                active = nil
                recordInputDiagnostic(snapshot: snapshot, tier: tier, input: request.input, outcome: failure.code)
                session.done?(.refused(code: failure.code, reason: failure.reason, otherElement: nil))
                return
            }
            recordInputDiagnostic(snapshot: snapshot, tier: tier, input: request.input,
                                  outcome: failure != nil || stopped != nil ? "sent-stopped" : "sent")
            // The bubble lingers a moment after a direct step on its own; otherwise it goes now (a page keeps its
            // overlay until told to close it).
            if keepLinger, stopped == nil, failure == nil {
                endDirect(current, linger: true)
            } else {
                clearActiveVisuals(snapshot: current.snapshot, kind: current.kind)
                active = nil
            }
            deliverActWithDelta(before: snapshot, noRefresh: session.noRefresh, stopped: stopped ?? failure?.reason, build: { delta in
                .sent(tier: tier, input: request.input, sent: sent, delta: delta)
            }, done: session.done)
        }

        switch request.input {
        case .clipboard(let text):
            guard clipboardWrite(proof, text) else {
                finish(0, CLIPickListError(code: "CLIPBOARD_FAILED", reason: Self.cliMsg("cli.pick.err.clipboardWrite.error")))
                return
            }
            finish(1, nil)
        case .type(let text):
            if let changed = inputTargetChanged(snapshot) { finish(0, changed); return }
            typeKeys(proof, text)
            finish(1, nil)
        case .keys(let combos):
            sendCombos(proof, combos, from: 0, token: token, snapshot: snapshot, finish)
        }
    }

    /// One combination, then the next after a gap; stops (saying how many went) when the target app is no longer in
    /// front or a stop arrived (F1).
    private func sendCombos(_ proof: Announced, _ combos: [[Int]], from index: Int, token: Int, snapshot: LoadedSnapshot,
                            _ finish: @escaping (Int, CLIPickListError?) -> Void) {
        guard let current = active, current.token == token else { return }
        guard index < combos.count else { finish(index, nil); return }
        if current.stop != nil { finish(index, nil); return }
        if let changed = inputTargetChanged(snapshot) { finish(index, changed); return }
        sendKeys(proof, combos[index])
        guard index + 1 < combos.count else { finish(index + 1, nil); return }
        after(Self.keyComboGap) { [self] in sendCombos(proof, combos, from: index + 1, token: token, snapshot: snapshot, finish) }
    }

    /// Keys go to the app in front: when that is no longer the target, nothing more is sent.
    private func inputTargetChanged(_ snapshot: LoadedSnapshot) -> CLIPickListError? {
        guard let front = frontmost(), front.pid == snapshot.pid else {
            let app = frontmost().map(displayName) ?? Self.cliMsg("cli.pick.appUnnamed.label")
            return Self.changedByPerson(Self.cliMsg("cli.pick.changed.app.label", ["app": app]))
        }
        return nil
    }

    // MARK: What the person sees

    /// The step's fact for the header (N1) and the prompt: the keys by name; typed or clipboard text is never shown there.
    package static func inputStep(_ input: CLIPickInput) -> PickStepFact {
        switch input {
        case .keys: return .keys(input.combos)
        case .type: return .type
        case .clipboard: return .clipboard
        }
    }

    /// The label over the text a prompt shows in full (what will be typed, what goes on the clipboard); nil for keys.
    private func inputPayloadLabel(_ input: CLIPickInput) -> String? {
        switch input {
        case .keys: return nil
        case .type: return L10n.t("app.agentPick.bubble.type.label")
        case .clipboard: return L10n.t("app.agentPick.bubble.clipboard.label")
        }
    }

    private func inputBody(_ input: CLIPickInput, why: String?) -> (summary: String, body: String) {
        let summary = PickStepLine.of(Self.inputStep(input))
        return (summary, why.flatMap { $0.isEmpty ? nil : "\(summary)\n\($0)" } ?? summary)
    }

    private func webInputBubble(_ input: CLIPickInput, title: String, body: String) -> [String: Any] {
        var bubble: [String: Any] = ["title": title, "text": body]
        if let label = inputPayloadLabel(input), let text = input.text {
            bubble["payloadLabel"] = label
            bubble["payload"] = text
        }
        return bubble
    }

    /// `confirm` / `guide`: the bar asks, the bubble says which keys (or shows the whole text) and why.
    package func showInputPrompt(token: Int, snapshot: LoadedSnapshot, request: CLIPickInputRequest, why: String?, isGuide: Bool,
                         stepProgress: (step: Int, total: Int)? = nil, cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil) {
        let (approveKey, denyKey) = choiceKeyIds()
        let barTitle = titled(L10n.t(isGuide ? "app.agentPick.bar.guide.title" : "app.agentPick.bar.confirm.title"), stepProgress: stepProgress)
        let approveWord = L10n.t("app.agentPick.bar.approve.action")
        let denyWord = L10n.t(isGuide ? "app.agentPick.bar.exit.action" : "app.agentPick.bar.deny.action")
        let (summary, body) = inputBody(request.input, why: why)
        let title = Self.bubbleTitle(guide: isGuide)
        let args: [String: Any] = [
            "onlyIds": [String](), "allowEmpty": true,
            "bar": ["title": barTitle, "hints": [[approveKey, approveWord], [denyKey, denyWord]], "label": summary],
            "bubble": webInputBubble(request.input, title: title, body: body),
            "pulse": true, "color": highlightColor(),
        ]
        let bar = PickBar(title: barTitle, hints: [.init(role: .confirm, word: approveWord), .init(role: .back, word: denyWord)],
                          label: summary, anchor: snapshot.window, swapConfirm: swapConfirm())
        let bubble = PickBubble(title: title, text: body, anchor: snapshot.window,
                                payloadLabel: inputPayloadLabel(request.input), payload: request.input.text, pulse: true)
        let color = highlightColor()
        let what = PickAnnouncement(token: token, kind: .input, pid: snapshot.pid, source: snapshot.source, target: nil,
                                    asks: true, step: Self.inputStep(request.input), why: why)
        announce(what, snapshot: snapshot, cue: cue, web: args,
                 native: { $0.show([], selected: nil, color: color, bar: bar, bubble: bubble, pulse: true) },
                 settleAnnouncement(token, then: then))
    }

    /// `direct`: no question. The strip says which keys go, and why; text about to be typed or put on the clipboard is
    /// shown in full first, and never on the strip.
    package func showDirectInput(token: Int, snapshot: LoadedSnapshot, request: CLIPickInputRequest, why: String?,
                         cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil) {
        var args: [String: Any] = ["onlyIds": [String](), "allowEmpty": true, "hideBar": true, "color": highlightColor()]
        var bubble: PickBubble?
        if let label = inputPayloadLabel(request.input), let text = request.input.text {
            args["bubble"] = ["text": "", "payloadLabel": label, "payload": text]
            bubble = PickBubble(title: "", text: "", anchor: snapshot.window, payloadLabel: label, payload: text)
        }
        let color = highlightColor()
        let what = PickAnnouncement(token: token, kind: .input, pid: snapshot.pid, source: snapshot.source, target: nil,
                                    step: Self.inputStep(request.input), why: why)
        announce(what, snapshot: snapshot, cue: cue, web: args,
                 native: { [bubble] in $0.show([], selected: nil, color: color, bar: nil, bubble: bubble) },
                 settleAnnouncement(token, then: then))
    }
}
