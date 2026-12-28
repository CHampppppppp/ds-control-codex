// PICK-EGO state/adapters/web: reading a browser page into a snapshot (status, element list, text). An item the page
// did not describe fully is left out and counted, never filled in with a made-up id, kind or size; what the reader
// skipped or guessed (frames, the listener hook) becomes a read note.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// The page of a browser app, when its extension is connected.
    package func webPage(pid: ProcessID, appName: String?, tabId: Int? = nil) -> PickWebPage? {
        guard let web = webBridge, let peer = web.peer(forApp: pid) else { return nil }
        return PickWebPage(bridge: web, peer: peer, pid: pid, tabId: tabId, appName: appName, log: log)
    }

    /// The page a web snapshot was read from (its tab rides on every element command).
    package func webPage(for snapshot: LoadedSnapshot) -> PickWebPage? {
        guard snapshot.source == "web", let web = webBridge, let peer = snapshot.webPeer else { return nil }
        return PickWebPage(bridge: web, peer: peer, pid: snapshot.pid, tabId: snapshot.webTabId,
                           appName: snapshot.appName, log: log)
    }

    package static func webDisconnected(_ appName: String?) -> CLIPickListError {
        PickWebError.classify(nil, appName: appName, fallbackKey: "cli.pick.err.extDisconnected.error")
    }

    /// `page.status` then `elements.list`; the snapshot is cached.
    package func captureWeb(front: AppRef, forceRefresh: Bool, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) {
        guard let page = webPage(pid: front.pid, appName: front.name) else { done(.failure(Self.webDisconnected(front.name))); return }
        page.read("page.status", fallbackKey: "cli.pick.err.tabReadFailed.error") { [self] status in
            switch status {
            case .failure(let err): onMain { done(.failure(err)) }
            case .success(let status):
                page.read("elements.list", ["refresh": forceRefresh], fallbackKey: "cli.pick.err.webListFailed.error") { [self] listed in
                    onMain { [self] in
                        switch listed.flatMap({ buildWebSnapshot(front: front, peer: page.peer, status: status, listed: $0) }) {
                        case .failure(let err): done(.failure(err))
                        case .success(let loaded):
                            cached = loaded
                            done(.success(toCLISnapshot(loaded)))
                        }
                    }
                }
            }
        }
    }

    /// A cached web snapshot is reused only while the page still shows the same URL; any other answer reads afresh.
    package func reuseWebIfSameURL(_ cached: LoadedSnapshot, target: AppRef,
                           _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) -> Bool {
        guard let page = webPage(pid: target.pid, appName: target.name) else { return false }
        page.read("page.status", fallbackKey: "cli.pick.err.tabReadFailed.error") { [self] reply in
            onMain { [self] in
                if case .success(let status) = reply, (status["url"] as? String) == cached.pageURL {
                    done(.success(toCLISnapshot(cached)))
                } else {
                    captureFresh(front: target, forceRefresh: true, done)
                }
            }
        }
        return true
    }

    /// `page.read` as a text result.
    package func readWebText(target: AppRef, pinned: Bool, _ done: @escaping (Result<CLIPickReadResult, CLIPickListError>) -> Void) {
        guard let page = webPage(pid: target.pid, appName: target.name) else { done(.failure(Self.webDisconnected(target.name))); return }
        page.read("page.read", fallbackKey: "cli.pick.err.webReadFailed.error") { [self] reply in
            onMain { done(reply.map { Self.webReadResult($0, target: target, pinned: pinned) }) }
        }
    }

    package static func webReadResult(_ dict: [String: Any], target: AppRef, pinned: Bool) -> CLIPickReadResult {
        let url = dict["url"] as? String
        let lines: [CLIPickTextLine] = (dict["lines"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let text = raw["text"] as? String, !text.isEmpty else { return nil }
            let direction = (raw["areaDirection"] as? String).flatMap { PickRegistry.scrollDirections.contains($0) ? $0 : nil }
            return CLIPickTextLine(kind: raw["kind"] as? String ?? "text", text: text, inPanel: raw["inPanel"] as? Bool ?? false,
                                   area: (raw["area"] as? String).flatMap { PickVocabulary.isElementID($0) ? $0 : nil }, areaDirection: direction)
        }
        var result = CLIPickReadResult(
            source: "web", appBundle: target.bundle, appName: target.name,
            domain: Configuration.Agent.host(fromPageURL: url), pageTitle: dict["title"] as? String, pageURL: url,
            pinnedTarget: pinned, lines: lines,
            panelLines: (dict["panelLines"] as? NSNumber)?.intValue ?? lines.filter(\.inPanel).count,
            scroll: parseWebScrollHint(dict["scroll"]))
        result.readNotes = webFrameNotes(dict)
        result.scrollAreas = webScrollAreas(dict["scrollAreas"])
        return result
    }

    /// `skippedFrames`, `guessedFrames` and `listenerHook`, in words.
    package static func webFrameNotes(_ reply: [String: Any]) -> [String] {
        var notes: [String] = []
        if let skipped = reply["skippedFrames"] as? [[String: Any]], !skipped.isEmpty {
            let reasons = Set(skipped.compactMap { ($0["reason"] as? String).map(PickFacts.pageReason) }).sorted().joined(separator: ", ")
            notes.append(cliMsg("cli.pick.read.skippedFrames.status", ["count": skipped.count, "reasons": reasons]))
        }
        if let guessed = reply["guessedFrames"] as? [[String: Any]], !guessed.isEmpty {
            notes.append(cliMsg("cli.pick.read.guessedFrames.status", ["count": guessed.count]))
        }
        // Text a page draws itself (a terminal or an editor on a canvas) is not in the page: said, with the way round.
        if let canvases = (reply["canvasAreas"] as? NSNumber)?.intValue, canvases > 0 {
            notes.append(cliMsg("cli.pick.read.canvas.status", ["count": canvases]))
            notes.append(cliMsg("cli.pick.read.canvas.hint"))
        }
        if let hook = reply["listenerHook"] as? String, !hook.isEmpty {
            notes.append(cliMsg("cli.pick.read.listenerHook.status", ["reason": hook]))
        }
        return notes
    }

    /// The page's viewport size, or a refusal: element positions mean nothing without it.
    package static func webViewportSize(status: [String: Any], listed: [String: Any], appName: String?) -> Result<CGSize, CLIPickListError> {
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        let frame = (listed["frame"] as? [String: Any]) ?? (status["frame"] as? [String: Any]) ?? [:]
        let viewport = (listed["viewport"] as? [String: Any]) ?? (status["viewport"] as? [String: Any]) ?? [:]
        guard let w = num(viewport["width"]) ?? num(frame["innerWidth"]), let h = num(viewport["height"]) ?? num(frame["innerHeight"]),
              w >= 1, h >= 1 else {
            return .failure(CLIPickListError(code: "NOT_PICKABLE",
                                             reason: cliMsg("cli.pick.err.webGeometryMissing.error", ["app": appName ?? "Browser"])))
        }
        return .success(CGSize(width: w, height: h))
    }

    /// The browser's own bars above a page, and its borders beside it, are never larger than this (points). A page that
    /// is zoomed, or shares its window with a side panel or docked tools, does not say so: it is told by a rest that is
    /// larger, or negative.
    package static let maxBrowserBars = 220.0
    package static let maxBrowserSide = 10.0

    /// The part of a page's box that is in view, as global screen points: the system's own answer where there is one
    /// (`PickWebActivation.place`), else worked out from the window as the page tells it, the way the extension places a
    /// real click. Nil when that does not add up: then its place is not known.
    package static func webScreenBox(_ rect: PickRect, in snapshot: LoadedSnapshot) -> CGRect? {
        let size = snapshot.window.size
        let seen = rect.cgRect.intersection(CGRect(origin: .zero, size: size))
        guard !seen.isNull, !seen.isEmpty else { return nil }
        if let place = PickWebActivation.place {
            guard let from = place(CGPoint(x: seen.minX, y: seen.minY), size), let to = place(CGPoint(x: seen.maxX, y: seen.maxY), size) else { return nil }
            return CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y)
        }
        let frame = snapshot.webFrame
        guard let left = frame["screenX"], let top = frame["screenY"], let outerWidth = frame["outerWidth"], let outerHeight = frame["outerHeight"],
              let innerWidth = frame["innerWidth"], let innerHeight = frame["innerHeight"], innerWidth > 0, innerHeight > 0 else { return nil }
        let side = (outerWidth - innerWidth) / 2, bars = outerHeight - innerHeight - side
        guard (0...maxBrowserSide).contains(side), (0...maxBrowserBars).contains(bars) else { return nil }
        return seen.offsetBy(dx: left + side, dy: top + bars)
    }

    package func buildWebSnapshot(front: AppRef, peer: Int, status: [String: Any], listed: [String: Any]) -> Result<LoadedSnapshot, CLIPickListError> {
        let size: CGSize
        switch Self.webViewportSize(status: status, listed: listed, appName: front.name) {
        case .failure(let err): return .failure(err)
        case .success(let s): size = s
        }
        let url = status["url"] as? String
        let rawItems = listed["items"] as? [[String: Any]] ?? []
        let entries = rawItems.compactMap { Self.webEntry($0, viewport: size) }
        var notes = Self.webFrameNotes(listed)
        if entries.count < rawItems.count {
            notes.insert(Self.cliMsg("cli.pick.read.unreadableItems.status", ["count": rawItems.count - entries.count]), at: 0)
        }
        var loaded = LoadedSnapshot(
            pid: front.pid, bundle: front.bundle, appName: front.name, source: "web", webPeer: peer,
            webTabId: (listed["tabId"] as? NSNumber)?.intValue ?? (status["tabId"] as? NSNumber)?.intValue,
            webViewport: (listed["viewport"] as? [String: Any]) ?? (status["viewport"] as? [String: Any]),
            domain: Configuration.Agent.host(fromPageURL: url), pageTitle: status["title"] as? String, pageURL: url,
            generation: (listed["generation"] as? NSNumber)?.intValue ?? 1,
            window: CGRect(origin: .zero, size: size), entries: entries,
            scroll: Self.parseWebScrollHint(listed["scroll"]) ?? Self.parseWebScrollHint(status["scroll"]),
            notices: (listed["notices"] as? [String] ?? []).filter { !$0.isEmpty },
            domMutating: listed["domMutating"] as? Bool ?? false, capturedAt: now())
        loaded.webFrame = ((listed["frame"] ?? status["frame"]) as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
        loaded.readNotes = notes
        loaded.scrollAreas = Self.webScrollAreas(listed["scrollAreas"])
        return .success(loaded)
    }

    /// The page's scroll areas (`elements.list` / `page.read` `scrollAreas`), at most `PickRegistry.maxScrollAreas`; an
    /// area without an id or a visible part is left out (an older extension sends none: empty).
    package static func webScrollAreas(_ raw: Any?) -> [CLIPickScrollArea] {
        func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
        let areas = (raw as? [[String: Any]] ?? []).compactMap { area -> CLIPickScrollArea? in
            guard let id = area["id"] as? String, PickVocabulary.isElementID(id), let r = area["rect"] as? [String: Any],
                  num(r["width"]) > 0, num(r["height"]) > 0 else { return nil }
            return CLIPickScrollArea(
                id: id, label: PickElement.clip(area["label"] as? String ?? ""),
                rect: [num(r["left"]), num(r["top"]), num(r["width"]), num(r["height"])],
                pagesAbove: num(area["pagesAbove"]), pagesBelow: num(area["pagesBelow"]),
                pagesLeft: num(area["pagesLeft"]), pagesRight: num(area["pagesRight"]))
        }
        return Array(areas.prefix(PickRegistry.maxScrollAreas))
    }

    /// One listed page element; nil when the page left out its id, kind or rect.
    package static func webEntry(_ raw: [String: Any], viewport: CGSize) -> TargetEntry? {
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        guard let id = raw["id"] as? String, !id.isEmpty, let kind = raw["kind"] as? String, !kind.isEmpty,
              let r = raw["rect"] as? [String: Any], let x = num(r["left"]), let y = num(r["top"]),
              let rw = num(r["width"]), let rh = num(r["height"]) else { return nil }
        let w = max(1, rw), h = max(1, rh)
        let href = raw["href"] as? String
        let editable = raw["editable"] as? Bool ?? (kind == "input")
        var actions: [String] = kind == "input" ? ["focus", "press", "fill", "insert"] : (editable ? ["press", "fill"] : ["press"])
        if href != nil { actions.append("new-tab") }
        let nodeId = (raw["nodeId"] as? NSNumber)?.intValue
        let pos = CLIPickElement.position(midX: x + w / 2, midY: y + h / 2, windowX: 0, windowY: 0,
                                          windowWidth: Double(viewport.width), windowHeight: Double(viewport.height))
        var cli = CLIPickElement(
            id: id, kind: kind, label: PickElement.clip(raw["label"] as? String ?? ""), position: pos, rect: [x, y, w, h],
            actions: actions, focused: raw["focused"] as? Bool ?? false, href: href,
            valuePreview: raw["valuePreview"] as? String, fullValue: raw["fullValue"] as? String ?? (raw["valuePreview"] as? String),
            state: raw["state"] as? String, nodeIdentity: nodeId)
        cli.context = (raw["context"] as? String).map(PickElement.clip).flatMap { $0.isEmpty ? nil : $0 }
        return TargetEntry(cli: cli, rect: PickRect(left: x, top: y, width: w, height: h), axIdentity: nodeId)
    }

    /// `element.input` / `page.scroll` extras, in words: matched option, read-back, how a fallback went.
    package static func webActionNotes(_ reply: [String: Any]) -> [String] {
        var notes: [String] = []
        if let option = reply["matchedOption"] as? String, !option.isEmpty {
            notes.append(cliMsg("cli.pick.act.matchedOption.status", ["option": option]))
        }
        if reply["elementGone"] as? Bool == true {
            notes.append(cliMsg("cli.pick.pageFallback.elementGone.status"))
        }
        return notes
    }
}
