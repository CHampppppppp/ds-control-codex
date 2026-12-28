import Foundation

/// Replies for reading the screen: `pick` / `pick list`, `pick read`, `pick show`, `pick target`. Text first; the
/// same facts as data for `--json`.
package enum PickDescriber {
    // MARK: `pick` / `pick list`

    /// `hidden`: for a search that lists nothing, the line saying which scroll area hides the word (`PickFacts.hiddenMatch`).
    package static func list(_ snap: CLIPickSnapshot, query: String?, kinds: Set<String>?, kindOrder: [String] = [], page: Int,
                             hidden: String? = nil) -> CLIReply {
        let found = PickFacts.filter(snap.elements, query: query, kinds: kinds)
        let shown = PickPage(found, page: page, size: PickRegistry.pageSize)
        let kindWords = kindOrder.isEmpty ? (kinds.map { $0.sorted() } ?? []) : kindOrder
        func command(_ p: Int) -> String { PickFacts.listCommand(query: query, kinds: kindWords, page: p) }

        var lines = [L10n.t("cli.pick.header.status", [
            "target": PickFacts.target(snap, pinned: true),
            "tier": snap.effectiveTier.rawValue,
            "source": sourceWords(snap.ruleSource),
        ])]
        if let prev = snap.previousAppName, !prev.isEmpty { lines.append(L10n.t("cli.pick.previousTarget.hint", ["app": prev])) }
        if snap.unconfirmed { lines.append(L10n.t("cli.pick.unconfirmedActive.hint", ["configured": snap.configuredTier.rawValue])) }
        if let scroll = PickFacts.scrollLine(snap.scroll) ?? PickFacts.pageStillLine(snap.scroll, areas: snap.scrollAreas) { lines.append(scroll) }
        lines += snap.readNotes.map(note)
        lines += PickFacts.scrollAreaLines(snap.scrollAreas)

        let filtered = query?.isEmpty == false || kinds?.isEmpty == false
        if snap.contentPending && !filtered {
            lines += [L10n.t("cli.pick.contentPending.status"), L10n.t("cli.pick.contentPending.hint")]
        } else if let pageLines = pageLines(shown, command: command) {
            lines += pageLines
        } else if shown.items.isEmpty {
            lines += [L10n.t("cli.pick.empty.status")] + [hidden].compactMap { $0 } + [L10n.t("cli.pick.emptyNext.hint")]
        } else {
            lines.append(showing(shown))
            lines += CLIText.columns(PickFacts.rows(shown.items), indent: "  ")
            if shown.hasNext { lines.append(L10n.t("cli.pick.nextPage.hint", ["command": command(shown.page + 1)])) }
            switch snap.effectiveTier {
            case .direct, .confirm: lines.append(L10n.t(snap.source == "web" ? "cli.pick.actNext.web.hint" : "cli.pick.actNext.app.hint"))
            case .guide: lines.append(L10n.t("cli.pick.guideNext.hint"))
            }
        }

        var data: [String: Any] = [
            "source": snap.source, "generation": snap.generation, "pinnedTarget": snap.pinnedTarget,
            "effectiveTier": snap.effectiveTier.rawValue, "configuredTier": snap.configuredTier.rawValue,
            "ruleSource": source(snap.ruleSource), "unconfirmedLooser": snap.unconfirmed, "contentPending": snap.contentPending,
            "total": shown.total, "page": shown.page, "pages": shown.pages, "elements": shown.items.map(json),
        ]
        data["bundle"] = snap.appBundle
        data["appName"] = snap.appName
        data["windowTitle"] = snap.pageTitle
        data["domain"] = snap.domain
        data["url"] = snap.pageURL
        data["previousAppName"] = snap.previousAppName
        data["scroll"] = json(snap.scroll)
        if !snap.scrollAreas.isEmpty { data["scrollAreas"] = snap.scrollAreas.map(json) }
        if !snap.notices.isEmpty { data["notices"] = snap.notices }
        if !snap.readNotes.isEmpty { data["readNotes"] = snap.readNotes }
        return CLIReply(lines: lines, data: data)
    }

    // MARK: `pick read`

    package static func read(_ read: CLIPickReadResult, query: String?, page: Int, app: String? = nil) -> CLIReply {
        var found = read.lines
        if let q = query?.lowercased(), !q.isEmpty {
            found = found.filter { $0.text.lowercased().contains(q) || $0.kind.lowercased().contains(q) }
        }
        let shown = PickPage(found, page: page, size: PickRegistry.readPageSize)
        func command(_ p: Int) -> String { PickFacts.readCommand(query: query, app: app, page: p) }
        let target = PickFacts.target(app: read.appName, bundle: read.appBundle, pinned: read.pinnedTarget, domain: read.domain, title: read.pageTitle)

        var lines = [L10n.t("cli.pick.read.header.status", ["target": target, "count": shown.total])]
        if read.panelLines > 0 { lines.append(L10n.t("cli.pick.read.panelCount.status", ["count": read.panelLines])) }
        if let scroll = PickFacts.scrollLine(read.scroll) ?? PickFacts.pageStillLine(read.scroll, areas: read.scrollAreas) { lines.append(scroll) }
        lines += read.readNotes.map(note)
        lines += PickFacts.scrollAreaLines(read.scrollAreas)
        if let pageLines = pageLines(shown, command: command) {
            lines += pageLines
        } else if shown.items.isEmpty {
            lines.append(L10n.t("cli.pick.read.empty.status"))
        } else {
            lines.append(showing(shown))
            lines += shown.items.map(PickFacts.readLine)
            if shown.hasNext { lines.append(L10n.t("cli.pick.nextPage.hint", ["command": command(shown.page + 1)])) }
        }

        var data: [String: Any] = [
            "source": read.source, "pinnedTarget": read.pinnedTarget, "total": shown.total, "panelLines": read.panelLines,
            "page": shown.page, "pages": shown.pages,
            "lines": shown.items.map(json),
        ]
        data["bundle"] = read.appBundle
        data["appName"] = read.appName
        data["domain"] = read.domain
        data["windowTitle"] = read.pageTitle
        data["url"] = read.pageURL
        data["scroll"] = json(read.scroll)
        if !read.scrollAreas.isEmpty { data["scrollAreas"] = read.scrollAreas.map(json) }
        if !read.readNotes.isEmpty { data["readNotes"] = read.readNotes }
        return CLIReply(lines: lines, data: data)
    }

    /// `dsctl pick clipboard`: the clipboard's text as lines (a word keeps the lines that hold it), or what else it holds.
    package static func clipboard(_ board: CLIPickClipboard, query: String?, page: Int) -> CLIReply {
        var data: [String: Any] = ["chars": board.chars, "concealed": board.concealed, "truncated": board.truncated]
        if !board.files.isEmpty { data["files"] = board.files }
        if !board.kinds.isEmpty { data["kinds"] = board.kinds }
        if board.concealed {
            return CLIReply(lines: [L10n.t("cli.pick.clipboard.concealed.status"), L10n.t("cli.pick.clipboard.concealed.hint")], data: data)
        }
        guard let text = board.text, !text.isEmpty else {
            if !board.files.isEmpty {
                return CLIReply(lines: [L10n.t("cli.pick.clipboard.files.status", ["count": board.files.count])] + board.files.map { "  " + $0 }, data: data)
            }
            let line = board.kinds.isEmpty ? L10n.t("cli.pick.clipboard.empty.status")
                : L10n.t("cli.pick.clipboard.noText.status", ["kinds": board.kinds.joined(separator: ", ")])
            return CLIReply(lines: [line, L10n.t("cli.pick.clipboard.copy.hint")], data: data)
        }
        data["text"] = text
        let all = text.components(separatedBy: "\n")
        var found = Array(all.enumerated())
        if let q = query?.lowercased(), !q.isEmpty { found = found.filter { $0.element.lowercased().contains(q) } }
        let shown = PickPage(found, page: page, size: PickRegistry.readPageSize)
        func command(_ p: Int) -> String {
            (["dsctl pick clipboard"] + (query.map { [CLISpell.quoted($0)] } ?? []) + (p > 1 ? ["--page \(p)"] : [])).joined(separator: " ")
        }
        var lines = [L10n.t("cli.pick.clipboard.header.status", ["chars": board.chars, "lines": all.count])]
        if board.truncated { lines.append(L10n.t("cli.pick.clipboard.truncated.status", ["max": PickRegistry.maxClipboardChars])) }
        if let pageLines = pageLines(shown, command: command) {
            lines += pageLines
        } else if shown.items.isEmpty {
            lines.append(L10n.t("cli.pick.read.empty.status"))
        } else {
            if shown.pages > 1 || shown.total != all.count { lines.append(showing(shown)) }
            lines += shown.items.map { "  " + CLIText.middleEllipsis($0.element, maxColumns: PickRegistry.maxClipboardLineChars) }
            if shown.hasNext {
                lines.append(L10n.t("cli.pick.nextPage.hint", ["command": command(shown.page + 1)]))
                lines.append(L10n.t("cli.pick.clipboard.lastPage.hint", ["command": command(shown.pages)]))
            }
        }
        data["lines"] = all.count
        data["page"] = shown.page
        data["pages"] = shown.pages
        return CLIReply(lines: lines, data: data)
    }

    /// One adapter note (what was not seen, guessed, or done another way), as its own line.
    static func note(_ text: String) -> String { L10n.t("cli.pick.note.status", ["note": text]) }

    // MARK: Pages

    /// The two lines for a page past the end; nil otherwise.
    private static func pageLines<T>(_ shown: PickPage<T>, command: (Int) -> String) -> [String]? {
        guard shown.outOfRange else { return nil }
        return [L10n.t("cli.pick.pageOutOfRange.status", ["page": shown.page, "pages": shown.pages]),
                L10n.t("cli.pick.pageOutOfRange.hint", ["command": command(shown.pages)])]
    }

    private static func showing<T>(_ shown: PickPage<T>) -> String {
        L10n.t("cli.pick.showing.status", [
            "from": shown.start + 1, "to": shown.start + shown.items.count, "total": shown.total,
            "page": shown.page, "pages": shown.pages,
        ])
    }

    // MARK: `pick show`

    package static func show(_ el: CLIPickElement, in snap: CLIPickSnapshot) -> CLIReply {
        var lines = [
            L10n.t("cli.pick.show.header.status", ["id": el.id, "kind": el.kind, "label": PickFacts.name(el.label)]),
            L10n.t("cli.pick.show.target.status", ["target": PickFacts.target(snap, pinned: false)]),
        ]
        let states = [el.state ?? "", el.focused ? "focused" : ""].filter { !$0.isEmpty }
        if !states.isEmpty { lines.append(L10n.t("cli.pick.show.state.status", ["state": states.joined(separator: ", ")])) }
        let rect = el.rect.map { String(Int($0.rounded())) }.joined(separator: ", ")
        lines.append(L10n.t("cli.pick.show.position.status", ["position": el.position, "rect": rect]))
        lines.append(L10n.t("cli.pick.show.actions.status", ["actions": el.actions.joined(separator: ", ")]))
        if let href = el.href, !href.isEmpty { lines.append(L10n.t("cli.pick.show.link.status", ["href": href])) }
        let full = (el.fullValue ?? el.valuePreview).flatMap { $0.isEmpty ? nil : $0 }
        if let full {
            lines.append(L10n.t("cli.pick.show.value.status", ["count": full.count, "value": full]))
        } else if el.kind == "input" || el.kind == "select" {
            lines.append(L10n.t("cli.pick.show.valueEmpty.status"))
        }

        var element = json(el)
        if let full { element["value"] = full; element["fullValue"] = full }
        var data: [String: Any] = ["source": snap.source, "generation": snap.generation, "element": element]
        data["appName"] = snap.appName
        data["appBundle"] = snap.appBundle
        data["domain"] = snap.domain
        data["windowTitle"] = snap.pageTitle
        return CLIReply(lines: lines, data: data, subject: el.id)
    }

    // MARK: `pick target`

    package static func target(_ info: CLIPickTargetInfo, action: String) -> CLIReply {
        func name(_ app: CLIPickAppRef) -> String {
            var s = app.name
            if let b = app.bundle, b != app.name { s += " (\(b))" }
            return app.isWebBridge ? s + " " + L10n.t("cli.pick.badge.web.label") : s
        }
        var lines: [String] = []
        if action == "cleared" {
            lines.append(L10n.t("cli.pick.target.cleared.status"))
        } else {
            lines.append(info.pinned.map { L10n.t("cli.pick.target.pinned.status", ["app": name($0)]) } ?? L10n.t("cli.pick.target.unpinned.status"))
        }
        if let prepared = info.prepared { lines.append(preparedLine(prepared)) }
        if let front = info.frontmost { lines.append(L10n.t("cli.pick.target.front.status", ["app": name(front)])) }
        if let prev = info.previous { lines.append(L10n.t("cli.pick.target.previous.status", ["app": name(prev)])) }
        if !info.running.isEmpty {
            let names = info.running.prefix(12).map { $0.isWebBridge ? $0.name + " " + L10n.t("cli.pick.badge.web.label") : $0.name }
            lines.append(L10n.t("cli.pick.target.running.status", ["apps": PickRegistry.listed(names)]))
        }
        lines.append(L10n.t(info.pinned != nil ? "cli.pick.target.pinned.hint" : "cli.pick.target.usage.hint"))

        func json(_ app: CLIPickAppRef) -> [String: Any] {
            var d: [String: Any] = ["pid": Int(app.pid), "name": app.name, "webBridge": app.isWebBridge]
            d["bundle"] = app.bundle
            return d
        }
        var data: [String: Any] = ["action": action, "running": info.running.map(json)]
        data["pinned"] = info.pinned.map(json)
        data["frontmost"] = info.frontmost.map(json)
        data["previous"] = info.previous.map(json)
        data["prepared"] = info.prepared?.rawValue
        return CLIReply(lines: lines, data: data)
    }

    /// What binding the target did to its accessibility tree.
    package static func preparedLine(_ prepared: CLIPickPrepared) -> String {
        switch prepared {
        case .notNeeded: return L10n.t("cli.pick.target.prepare.notNeeded.status")
        case .alreadyDone: return L10n.t("cli.pick.target.prepare.alreadyDone.status")
        case .switched: return L10n.t("cli.pick.target.prepare.switched.status")
        case .refused: return L10n.t("cli.pick.target.prepare.refused.status")
        }
    }

    // MARK: Shared

    /// Where a tier comes from, in the reply's words (the data keeps `source(_:)`).
    package static func sourceWords(_ source: Configuration.Agent.RuleSource) -> String {
        switch source {
        case .global: return L10n.t("cli.pick.source.global.label")
        case .app(let b): return L10n.t("cli.pick.source.app.label", ["bundle": b])
        case .domain(let d): return L10n.t("cli.pick.source.domain.label", ["domain": d])
        }
    }

    /// Where a tier comes from, as the reply's data says it.
    package static func source(_ source: Configuration.Agent.RuleSource) -> String {
        switch source {
        case .global: return "global"
        case .app(let b): return "app \(b)"
        case .domain(let d): return "domain \(d)"
        }
    }

    package static func json(_ el: CLIPickElement) -> [String: Any] {
        var o: [String: Any] = [
            "id": el.id, "kind": el.kind, "label": el.label, "position": el.position,
            "rect": el.rect, "actions": el.actions, "focused": el.focused,
        ]
        o["href"] = el.href
        o["state"] = el.state
        o["value"] = el.valuePreview
        o["context"] = el.context
        if let full = el.fullValue, full != el.label, full != el.valuePreview { o["valueTruncated"] = true }
        if !el.actionNotes.isEmpty { o["notes"] = el.actionNotes }
        return o
    }

    static func json(_ line: CLIPickTextLine) -> [String: Any] {
        var o: [String: Any] = ["kind": line.kind, "text": line.text, "inPanel": line.inPanel]
        o["area"] = line.area
        o["areaDirection"] = line.areaDirection
        return o
    }

    static func json(_ area: CLIPickScrollArea) -> [String: Any] {
        [
            "id": area.id, "label": area.label, "rect": area.rect,
            "moreAbove": area.moreAbove, "moreBelow": area.moreBelow, "moreLeft": area.moreLeft, "moreRight": area.moreRight,
            "pagesAbove": area.pagesAbove, "pagesBelow": area.pagesBelow, "pagesLeft": area.pagesLeft, "pagesRight": area.pagesRight,
        ]
    }

    static func json(_ scroll: CLIPickScrollHint?) -> [String: Any]? {
        guard let scroll else { return nil }
        var o: [String: Any] = ["moreAbove": scroll.moreAbove, "moreBelow": scroll.moreBelow]
        o["scrollY"] = scroll.scrollY
        o["viewportHeight"] = scroll.viewportHeight
        o["contentHeight"] = scroll.contentHeight
        o["verticalFraction"] = scroll.verticalFraction
        return o
    }
}
