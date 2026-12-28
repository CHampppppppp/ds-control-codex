// PICK-EGO state: from a checked act request to a verified session. The page or the element is confirmed live (one
// page.status read, or one AX probe; a full read only when the probe cannot tell) before anything is announced.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// What one act call carries through its checks into `startVerifiedSession`.
    package struct ActStart {
        package var token: Int
        package var tier: AgentTier
        package var request: CLIPickActRequest
        package var why: String?
        package var stepProgress: (step: Int, total: Int)?
        package var directLeadOverride: Double?
        package var onProgress: ((String) -> Void)?
        package var done: (CLIPickOutcome) -> Void
    }

    package func beginAct(
        token: Int,
        request: CLIPickActRequest,
        against snapshot: LoadedSnapshot,
        skipInitialRefresh: Bool,
        stepProgress: (step: Int, total: Int)? = nil,
        directLeadOverride: Double? = nil,
        onProgress: ((String) -> Void)? = nil,
        done: @escaping (CLIPickOutcome) -> Void
    ) {
        let tier = permissions.resolve(bundle: snapshot.bundle, domain: snapshot.domain).effective
        // Candidate count & `--why` against the effective tier before any round-trip
        if let refused = PickPreflight.tierRefusal(request, tier: tier) { finishPreparing(token: token, outcome: refused); return }
        if controllerVerdict(snapshot) == .away {
            let err = PickPreflight.controllerAway()
            finishPreparing(token: token, outcome: .refused(code: err.code, reason: err.reason, otherElement: nil))
            return
        }
        let start = ActStart(token: token, tier: tier, request: request,
                             why: request.why?.trimmingCharacters(in: .whitespacesAndNewlines), stepProgress: stepProgress,
                             directLeadOverride: directLeadOverride, onProgress: onProgress, done: done)
        guard let matched = matched(start, request, snapshot) else { return }
        if skipInitialRefresh {
            startVerified(start, matched: matched, snapshot: snapshot)
        } else if snapshot.source == "web" {
            confirmPage(start, matched: matched, snapshot: snapshot)
        } else {
            probeElements(start, matched: matched, snapshot: snapshot)
        }
    }

    /// The checker's match, or the start refused with its reason.
    package func matched(_ start: ActStart, _ request: CLIPickActRequest, _ snapshot: LoadedSnapshot) -> [TargetEntry]? {
        switch PickPreflight.match(request, in: snapshot) {
        case .success(let entries): return entries
        case .failure(let refused): refuseStart(start, refused.outcome); return nil
        }
    }

    package func refuseStart(_ start: ActStart, _ outcome: CLIPickOutcome) {
        finishPreparing(token: start.token, outcome: outcome)
    }

    package func refuseStart(_ start: ActStart, _ code: String, _ key: String) {
        finishPreparing(token: start.token, outcome: .refused(code: code, reason: Self.cliMsg(key), otherElement: nil))
    }

    /// The element is confirmed live: open the tier's session and announce it.
    package func startVerified(_ start: ActStart, matched: [TargetEntry], snapshot: LoadedSnapshot) {
        switch start.tier {
        case .direct: startDirect(start, entry: matched[0], snapshot: snapshot)
        case .confirm: startConfirm(start, entry: matched[0], snapshot: snapshot)
        case .guide: startGuide(start, entry: matched[0], snapshot: snapshot)
        }
    }

    package func session(_ start: ActStart, _ snapshot: LoadedSnapshot, _ kind: ActiveKind) -> ActiveSession {
        ActiveSession(token: start.token, snapshot: snapshot, tier: start.tier, kind: kind, noRefresh: start.request.noRefresh,
                      stepProgress: start.stepProgress,
                      directLeadOverride: start.tier == .direct ? start.directLeadOverride : nil,
                      onProgress: start.onProgress, done: start.done)
    }

    package func startDirect(_ start: ActStart, entry: TargetEntry, snapshot: LoadedSnapshot) {
        let req = start.request
        if Self.takeoverChord.isSubset(of: lastButtons) {
            cue(.takeover, 0)
            recordDiagnostic(snapshot: snapshot, tier: .direct, action: req.action, element: entry.cli, outcome: "takeover")
            refuseStart(start, "TAKEOVER", "cli.pick.err.takeover.error")
            return
        }
        active = session(start, snapshot, .directPending(entry: entry, action: req.action, text: req.text, why: start.why))
        showDirect(token: start.token, snapshot: snapshot, entry: entry, action: req.action, text: req.text, why: start.why,
                   stepProgress: start.stepProgress, cue: (.act, panForEntry(entry, in: snapshot))) { [self] proof in
            let lead = start.directLeadOverride ?? timing.directLead
            if lead <= 0 {
                performDirectNow(token: start.token, proof)
            } else {
                after(lead) { [self] in performDirectNow(token: start.token, proof) }
            }
        }
    }

    package func startConfirm(_ start: ActStart, entry: TargetEntry, snapshot: LoadedSnapshot) {
        let req = start.request
        active = session(start, snapshot, .confirm(entry: entry, action: req.action, text: req.text, why: start.why))
        showConfirm(token: start.token, snapshot: snapshot, entry: entry, action: req.action, text: req.text, why: start.why,
                    stepProgress: start.stepProgress, cue: (.ask, panForEntry(entry, in: snapshot)))
        emitWaitProgress(start.onProgress, kind: "confirm", snapshot: snapshot, stepProgress: start.stepProgress)
        scheduleTimeout(token: start.token)
        startAskReminderLoop(token: start.token)
    }

    package func startGuide(_ start: ActStart, entry: TargetEntry, snapshot: LoadedSnapshot) {
        let req = start.request
        let reason = start.why ?? ""
        let index = snapshot.entries.firstIndex(where: { $0.cli.id == entry.cli.id }) ?? 0
        active = session(start, snapshot, .guide(candidates: req.ids, action: req.action, text: req.text, why: reason, selectedIndex: index))
        guideStickNeedsCentre = lastGuideStickDeflected
        drawGuide(token: start.token, snapshot: snapshot, candidates: req.ids, action: req.action, text: req.text, why: reason,
                  selectedIndex: index, openWeb: true, stepProgress: start.stepProgress, cue: (.ask, panForEntry(entry, in: snapshot)))
        emitWaitProgress(start.onProgress, kind: "guide", snapshot: snapshot, stepProgress: start.stepProgress)
        if speechEnabled() { speech.speak(reason, language: uiLanguage()) }
        scheduleTimeout(token: start.token)
        startAskReminderLoop(token: start.token)
    }

    /// Web: the tab still shows the page that was read (same URL, same tab).
    package func confirmPage(_ start: ActStart, matched: [TargetEntry], snapshot: LoadedSnapshot) {
        guard let page = webPage(for: snapshot) else {
            let err = Self.webDisconnected(snapshot.appName)
            refuseStart(start, .refused(code: err.code, reason: err.reason, otherElement: nil))
            return
        }
        page.read("page.status", fallbackKey: "cli.pick.err.tabReadFailed.error") { [self] reply in
            onMain { [self] in
                guard active?.token == start.token else { return }
                switch reply {
                case .failure(let err):
                    refuseStart(start, .refused(code: err.code, reason: err.reason, otherElement: nil))
                case .success(let status) where (status["url"] as? String) != snapshot.pageURL:
                    refuseStart(start, "STALE_ELEMENT", "cli.pick.err.urlChangedSincePick.error")
                case .success(let status):
                    if let tab = snapshot.webTabId, let live = (status["tabId"] as? NSNumber)?.intValue, live != tab {
                        refuseStart(start, "STALE_ELEMENT", "cli.pick.err.tabChangedSincePick.error")
                    } else {
                        startVerified(start, matched: matched, snapshot: snapshot)
                    }
                }
            }
        }
    }

    /// Native AX channel (W4.2): one probe per element (a few ms); its reason refuses a gone, disabled or unseen
    /// element; an unknown identity or a changed window reads the window again.
    package func probeElements(_ start: ActStart, matched: [TargetEntry], snapshot: LoadedSnapshot) {
        guard let ax = axSource else { refuseStart(start, "NOT_PICKABLE", "cli.pick.err.axUnavailable.error"); return }
        let targets = matched.compactMap { entry in entry.axIdentity.map { (entry.cli, $0) } }
        guard targets.count == matched.count, !targets.isEmpty else { readWindowAgain(start, base: snapshot); return }
        var rects: [String: PickRect] = [:]
        func probe(_ idx: Int) {
            guard idx < targets.count else {
                var patched = snapshot
                for i in patched.entries.indices {
                    guard let r = rects[patched.entries[i].cli.id] else { continue }
                    patched.entries[i].rect = r
                    patched.entries[i].cli.rect = [r.left, r.top, r.width, r.height]
                }
                cached = patched
                rematchAndStart(start, in: patched)
                return
            }
            let (element, identity) = targets[idx]
            ax.probeResult(identity) { [self] result in
                onMain { [self] in
                    guard active?.token == start.token else { return }
                    if let refusal = Self.axProbeRefusal(result, entry: element) {
                        refuseStart(start, .refused(code: refusal.code, reason: refusal.reason, otherElement: nil))
                    } else if case .live(let rect) = result {
                        rects[element.id] = rect
                        probe(idx + 1)
                    } else {
                        readWindowAgain(start, base: snapshot)
                    }
                }
            }
        }
        probe(0)
    }

    package func rematchAndStart(_ start: ActStart, in snapshot: LoadedSnapshot) {
        guard let matched = matched(start, start.request, snapshot) else { return }
        startVerified(start, matched: matched, snapshot: snapshot)
    }

    /// The probe could not tell: read the window again (or open it when the session was lost), keeping handle ids.
    package func readWindowAgain(_ start: ActStart, base snapshot: LoadedSnapshot) {
        guard let ax = axSource else { refuseStart(start, "NOT_PICKABLE", "cli.pick.err.axUnavailable.error"); return }
        let finish: (PickSnapshot?) -> Void = { [self] latest in
            guard active?.token == start.token else { return }
            guard let latest else { refuseStart(start, "STALE_ELEMENT", "cli.pick.err.windowStale.error"); return }
            let updated = refreshAXSnapshot(base: snapshot, fresh: latest)
            cached = updated
            rematchAndStart(start, in: updated)
        }
        ax.refresh(screens: screens()) { [self] refreshed in
            onMain { [self] in
                guard active?.token == start.token else { return }
                if let refreshed { finish(refreshed); return }
                ax.open(pid: snapshot.pid, bundle: snapshot.bundle, screens: screens()) { [self] opened in
                    onMain { finish(opened) }
                }
            }
        }
    }
}
