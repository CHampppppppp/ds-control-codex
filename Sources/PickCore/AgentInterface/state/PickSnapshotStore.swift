// PICK-EGO state: the snapshot cache, element ids and the one mapping of ids across refreshes.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package struct TargetEntry {
        package var cli: CLIPickElement
        package var rect: PickRect
        package var axIdentity: Int?
    }

    package struct LoadedSnapshot {
        package var pid: ProcessID
        package var bundle: String?
        package var appName: String?
        package var source: String // "app" | "web"
        package var webPeer: Int?
        package var webTabId: Int? = nil
        package var webViewport: [String: Any]?
        /// Web: the browser window as the page tells it (`frame`: screenX, screenY, outerWidth, …).
        package var webFrame: [String: Double] = [:]
        package var domain: String?
        package var pageTitle: String?
        package var pageURL: String?
        package var generation: Int
        package var window: CGRect
        package var entries: [TargetEntry]
        package var nextHandleSuffix: Int = 0
        package var scroll: CLIPickScrollHint? = nil
        package var notices: [String] = []
        package var contentPending: Bool = false
        package var domMutating: Bool = false
        package var capturedAt: Date
        /// What the reader skipped or guessed, in words (`CLIPickSnapshot.readNotes`).
        package var readNotes: [String] = []
        /// Web: the boxes other than the page with more content (`CLIPickSnapshot.scrollAreas`).
        package var scrollAreas: [CLIPickScrollArea] = []
        /// App reads: every id this session has handed out, by AX identity, so an element that left the list (a sheet
        /// or popover covered it, the window changed) gets its id back when it returns (`PickIdCarry`).
        package var idByIdentity: [Int: String] = [:]
    }

    // MARK: Status & Snapshot Reading

    package func agentStatusSnapshot(_ done: @escaping (CLIAgentStatusSnapshot) -> Void) {
        onMain { [self] in
            let configured = permissions.environment.read()
            let (confirmed, looser) = permissions.sync(with: configured, emitCue: false)
            let front = frontmost()
            guard let front, front.pid != ownPid, front.bundle != Configuration.selfApp else {
                let res = configured.effective(confirmed: confirmed, bundle: nil, domain: nil)
                done(CLIAgentStatusSnapshot(
                    configured: configured, confirmed: confirmed, looser: looser,
                    frontBundle: front?.bundle, frontName: front?.name, frontDomain: nil,
                    frontEffective: res.effective, frontSource: res.effectiveSource,
                    frontPickable: false
                ))
                return
            }
            if isBrowser(front.bundle), let page = webPage(pid: front.pid, appName: front.name) {
                page.read("page.status", fallbackKey: "cli.pick.err.tabReadFailed.error") { [self] reply in
                    onMain {
                        let domain: String?, note: String?
                        switch reply {
                        case .success(let status): domain = Configuration.Agent.host(fromPageURL: status["url"] as? String); note = nil
                        case .failure(let err): domain = nil; note = err.reason
                        }
                        let res = configured.effective(confirmed: confirmed, bundle: front.bundle, domain: domain)
                        var snap = CLIAgentStatusSnapshot(
                            configured: configured, confirmed: confirmed, looser: looser,
                            frontBundle: front.bundle, frontName: front.name, frontDomain: domain,
                            frontEffective: res.effective, frontSource: res.effectiveSource,
                            frontPickable: true
                        )
                        snap.frontNote = note
                        done(snap)
                    }
                }
            } else {
                let res = configured.effective(confirmed: confirmed, bundle: front.bundle, domain: nil)
                done(CLIAgentStatusSnapshot(
                    configured: configured, confirmed: confirmed, looser: looser,
                    frontBundle: front.bundle, frontName: front.name, frontDomain: nil,
                    frontEffective: res.effective, frontSource: res.effectiveSource,
                    frontPickable: true
                ))
            }
        }
    }

    package func pickList(refresh: Bool, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) {
        pickList(refresh: refresh, app: nil, done)
    }

    package func pickList(refresh: Bool, app: String?, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) {
        onMain { [self] in
            stillnessGuard?.noteAgentActivity()
            let target: AppRef
            switch resolveTarget(appQuery: app) {
            case .failure(let err):
                done(.failure(err))
                return
            case .success(let resolved):
                target = resolved.app
            }
            if !refresh, let cached, cached.pid == target.pid, cached.bundle == target.bundle,
               now().timeIntervalSince(cached.capturedAt) <= timing.snapshotTTL {
                if cached.source == "web", reuseWebIfSameURL(cached, target: target, done) { return }
                done(.success(toCLISnapshot(cached)))
                return
            }
            captureFresh(front: target, forceRefresh: refresh, done)
        }
    }

    package func pickRead(app: String?, _ done: @escaping (Result<CLIPickReadResult, CLIPickListError>) -> Void) {
        onMain { [self] in
            stillnessGuard?.noteAgentActivity()
            let target: AppRef
            let isPinned: Bool
            switch resolveTarget(appQuery: app) {
            case .failure(let err):
                done(.failure(err))
                return
            case .success(let resolved):
                target = resolved.app
                isPinned = resolved.pinned
            }
            if isBrowser(target.bundle) {
                readWebText(target: target, pinned: isPinned, done)
                return
            }

            guard let ax = axSource else {
                done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.axUnavailable.error"))))
                return
            }
            ax.readTextWithScroll(pid: target.pid, screens: screens()) { [self] result in
                self.onMain {
                    guard let (lines, panelLines, scrollVertical) = result else {
                        done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.axNoWindow.error"))))
                        return
                    }
                    done(.success(CLIPickReadResult(
                        source: "app",
                        appBundle: target.bundle,
                        appName: target.name,
                        domain: nil,
                        pageTitle: nil,
                        pageURL: nil,
                        pinnedTarget: isPinned,
                        lines: lines,
                        panelLines: panelLines,
                        scroll: Self.makeAXScrollHint(scrollVertical)
                    )))
                }
            }
        }
    }

    package func captureFresh(
        front: (pid: ProcessID, bundle: String?, name: String?),
        forceRefresh: Bool,
        _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void
    ) {
        if isBrowser(front.bundle) {
            captureWeb(front: front, forceRefresh: forceRefresh, done)
            return
        }

        guard let ax = axSource else {
            done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.axUnavailable.error"))))
            return
        }
        let finishAX: (PickSnapshot?) -> Void = { [self] snap in
            self.onMain {
                guard let snap else {
                    done(.failure(CLIPickListError(code: "NOT_PICKABLE", reason: Self.cliMsg("cli.pick.err.axNoWindow.error"))))
                    return
                }
                let loaded: LoadedSnapshot
                if let prev = self.cached, prev.source == "app", prev.pid == front.pid, prev.bundle == front.bundle {
                    loaded = self.refreshAXSnapshot(base: prev, fresh: snap)
                } else {
                    loaded = self.buildAXSnapshot(front: front, snap: snap)
                }
                self.cached = loaded
                done(.success(self.toCLISnapshot(loaded)))
            }
        }
        if forceRefresh, cached?.source == "app", cached?.pid == front.pid {
            ax.refresh(screens: screens()) { [self] snap in
                if let snap {
                    finishAX(snap)
                } else {
                    ax.open(pid: front.pid, bundle: front.bundle, screens: self.screens(), finishAX)
                }
            }
        } else {
            ax.open(pid: front.pid, bundle: front.bundle, screens: screens(), finishAX)
        }
    }

    package static func axActionStrings(for el: PickElement) -> [String] {
        var list = el.actions.map(\.rawValue)
        if el.kind == .input {
            if !list.contains("fill") { list.append("fill") }
            if !list.contains("insert") { list.append("insert") }
        }
        return list
    }

    package static func parseWebScrollHint(_ raw: Any?) -> CLIPickScrollHint? {
        guard let dict = raw as? [String: Any] else { return nil }
        let sy = (dict["scrollY"] as? NSNumber)?.intValue
        let vh = (dict["viewportHeight"] as? NSNumber)?.intValue
        let ch = (dict["contentHeight"] as? NSNumber)?.intValue
        let moreAbove = dict["moreAbove"] as? Bool ?? ((sy ?? 0) > 4)
        let moreBelow = dict["moreBelow"] as? Bool ?? {
            if let sy, let vh, let ch { return sy + vh < ch - 4 }
            return false
        }()
        return CLIPickScrollHint(
            scrollY: sy,
            viewportHeight: vh,
            contentHeight: ch,
            verticalFraction: nil,
            moreAbove: moreAbove,
            moreBelow: moreBelow
        )
    }

    package static func makeAXScrollHint(_ vertical: Double?) -> CLIPickScrollHint? {
        guard let v = vertical, v.isFinite else { return nil }
        return CLIPickScrollHint(
            scrollY: nil,
            viewportHeight: nil,
            contentHeight: nil,
            verticalFraction: v,
            moreAbove: v > 0.01,
            moreBelow: v < 0.99
        )
    }

    package static func makeAXTargetEntry(
        id: String,
        element el: PickElement,
        window w: CGRect,
        focused: Bool,
        identity: Int?
    ) -> TargetEntry {
        let r = el.rect
        let pos = CLIPickElement.position(
            midX: r.left + r.width / 2,
            midY: r.top + r.height / 2,
            windowX: Double(w.minX),
            windowY: Double(w.minY),
            windowWidth: Double(w.width),
            windowHeight: Double(w.height)
        )
        let cli = CLIPickElement(
            id: id,
            kind: el.kind.rawValue,
            label: el.label,
            position: pos,
            rect: [r.left, r.top, r.width, r.height],
            actions: axActionStrings(for: el),
            focused: focused,
            href: nil,
            valuePreview: el.valuePreview,
            fullValue: el.fullValue,
            state: el.state,
            nodeIdentity: identity
        )
        return TargetEntry(cli: cli, rect: r, axIdentity: identity)
    }

    package func buildAXSnapshot(front: (pid: ProcessID, bundle: String?, name: String?), snap: PickSnapshot) -> LoadedSnapshot {
        let entries: [TargetEntry] = snap.elements.enumerated().map { idx, el in
            let identity = snap.identities.indices.contains(idx) ? snap.identities[idx] : nil
            return Self.makeAXTargetEntry(id: el.id, element: el, window: snap.window, focused: snap.focused == idx, identity: identity)
        }
        var loaded = LoadedSnapshot(
            pid: front.pid,
            bundle: front.bundle,
            appName: front.name,
            source: "app",
            webPeer: nil,
            webViewport: nil,
            domain: nil,
            pageTitle: nil,
            pageURL: nil,
            generation: snap.generation,
            window: snap.window,
            entries: entries,
            nextHandleSuffix: entries.count,
            scroll: Self.makeAXScrollHint(snap.scrollVertical),
            notices: snap.notices,
            contentPending: snap.contentPending,
            domMutating: axSource?.isMutating ?? false,
            capturedAt: now()
        )
        loaded.readNotes = Self.axReadNotes(snap.stats)
        for entry in entries { if let identity = entry.axIdentity { loaded.idByIdentity[identity] = entry.cli.id } }
        // F5: the one write a read may bring (switching a web engine's tree on, once per app) is never silent.
        if snap.stats.switched || snap.stats.switchRefused {
            log(L10n.t(snap.stats.switched ? "pick.log.axSwitched.status" : "pick.log.axSwitchRefused.status",
                       ["app": front.name ?? front.bundle ?? "\(front.pid)"]))
        }
        return loaded
    }

    /// Re-projects a live `PickSnapshot` onto an earlier `LoadedSnapshot`, keeping ids (`PickIdCarry`: an identity
    /// seen before keeps its id, a re-created element of the same unique fingerprint inherits one) while updating
    /// every element's `rect`, `label`, `actions`, `focused`, and `window` to the window's current geometry.
    package func refreshAXSnapshot(base: LoadedSnapshot, fresh: PickSnapshot) -> LoadedSnapshot {
        var known = base.idByIdentity
        for entry in base.entries { if let identity = entry.axIdentity { known[identity] = entry.cli.id } }
        var used = Set(known.values).union(base.entries.map(\.cli.id))
        var nextSuffix = max(base.nextHandleSuffix, base.entries.count)
        for id in used { if let num = id.split(separator: ":").last.flatMap({ Int($0) }) { nextSuffix = max(nextSuffix, num + 1) } }
        let mint: () -> String = {
            var candidate = "\(base.generation):\(nextSuffix)"
            while used.contains(candidate) { nextSuffix += 1; candidate = "\(base.generation):\(nextSuffix)" }
            nextSuffix += 1
            used.insert(candidate)
            return candidate
        }
        let identities = fresh.elements.indices.map { fresh.identities.indices.contains($0) ? fresh.identities[$0] : nil }
        let carried = PickIdCarry.assign(
            fresh: zip(fresh.elements, identities).map { PickIdCarry.Item(id: nil, identity: $1, kind: $0.kind.rawValue, label: $0.label) },
            base: base.entries.map { PickIdCarry.Item(id: $0.cli.id, identity: $0.axIdentity, kind: $0.cli.kind, label: $0.cli.label) },
            known: &known, mint: mint)
        var updated = base
        updated.entries = fresh.elements.enumerated().map { idx, el in
            Self.makeAXTargetEntry(id: carried[idx], element: el, window: fresh.window, focused: fresh.focused == idx, identity: identities[idx])
        }
        updated.idByIdentity = known
        updated.window = fresh.window
        updated.nextHandleSuffix = nextSuffix
        updated.scroll = Self.makeAXScrollHint(fresh.scrollVertical)
        updated.notices = fresh.notices
        updated.contentPending = fresh.contentPending
        updated.domMutating = axSource?.isMutating ?? false
        updated.readNotes = Self.axReadNotes(fresh.stats)
        updated.capturedAt = now()
        return updated
    }

    package func toCLISnapshot(_ s: LoadedSnapshot) -> CLIPickSnapshot {
        let resolved = permissions.peek(bundle: s.bundle, domain: s.domain)
        let isPinned = pinnedApp?.pid == s.pid
        let prevHint: String? = (!isPinned && previousApp?.pid != s.pid && previousApp.map(isAppStillRunning) == true)
            ? (previousApp?.name ?? previousApp?.bundle)
            : nil
        var out = CLIPickSnapshot(
            source: s.source,
            appBundle: s.bundle,
            appName: s.appName,
            domain: s.domain,
            pageTitle: s.pageTitle,
            pageURL: s.pageURL,
            generation: s.generation,
            effectiveTier: resolved.effective,
            configuredTier: resolved.configured.tier,
            ruleSource: resolved.effectiveSource,
            unconfirmed: resolved.unconfirmed,
            elements: s.entries.map(\.cli),
            pinnedTarget: isPinned,
            previousAppName: prevHint,
            scroll: s.scroll,
            notices: s.notices,
            contentPending: s.contentPending
        )
        out.readNotes = s.readNotes
        out.scrollAreas = s.scrollAreas
        return out
    }
}
