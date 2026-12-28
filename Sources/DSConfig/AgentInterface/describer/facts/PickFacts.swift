import Foundation

/// Facts about the screen, in the words every `pick` reply uses: the target's title line, an element's name, the rows of
/// an element list, the scroll position, and what changed after an action. Each is written once, here.
package enum PickFacts {
    // MARK: Names

    /// An element's name as the reply shows it; one word for an element without a name.
    package static func name(_ label: String) -> String {
        label.isEmpty ? L10n.t("cli.pick.unnamed.label") : label
    }

    /// The target title line: `App [pinned] · domain — "page title"`; the title shortened in the middle when long.
    package static func target(app: String?, bundle: String?, pinned: Bool = false, domain: String?, title: String?) -> String {
        let appTitle = app ?? bundle ?? L10n.t("cli.pick.app.label")
        var line = appTitle
        if pinned { line += " " + L10n.t("cli.pick.badge.pinned.label") }
        if let domain { line += " · \(domain)" }
        if let title, !title.isEmpty, title != appTitle {
            line += " — \"\(CLIText.middleEllipsis(title, maxColumns: PickRegistry.maxTitleColumns))\""
        }
        return line
    }

    package static func target(_ snap: CLIPickSnapshot, pinned: Bool) -> String {
        target(app: snap.appName, bundle: snap.appBundle, pinned: pinned && snap.pinnedTarget, domain: snap.domain, title: snap.pageTitle)
    }

    // MARK: Page codes

    /// The codes the browser extension sends for a fallback or a refused write (`PROTOCOL.md`), each with its locale
    /// sentence. The page sends `code` or `code:value`; only the App turns them into words.
    package static let pageCodes: [String: String] = [
        "no-native-setter": "cli.pick.pageFallback.noNativeSetter.status",
        "scroll-box-stuck": "cli.pick.pageFallback.scrollBoxStuck.status",
        "no-exec-command": "cli.pick.pageFallback.noExecCommand.status",
        "no-selection-api": "cli.pick.pageFallback.noSelectionApi.status",
        "exec-command-refused": "cli.pick.pageFallback.execRefused.status",
        "exec-command-threw": "cli.pick.pageFallback.execThrew.status",
        "reverted": "cli.pick.pageFallback.reverted.status",
        "element-left-page": "cli.pick.pageFallback.elementGone.status",
    ]

    /// A page fallback or refusal in words: each `; `-separated `code[:value]` from `pageCodes` becomes its sentence
    /// (the value fills `{value}`); anything else (an App-side diagnostic, an older extension's text) stays as it is.
    package static func pageReason(_ raw: String) -> String {
        raw.components(separatedBy: "; ").map { part in
            let pieces = part.split(separator: ":", maxSplits: 1).map(String.init)
            guard let code = pieces.first?.trimmingCharacters(in: .whitespaces), let key = pageCodes[code] else { return part }
            return L10n.t(key, ["value": pieces.count > 1 ? pieces[1] : ""])
        }.joined(separator: L10n.t("cli.pick.pageFallback.separator.label"))
    }

    // MARK: Lists

    /// Elements matching a search word (label, value, link, kind or position) and any of `kinds`.
    package static func filter(_ elements: [CLIPickElement], query: String?, kinds: Set<String>?) -> [CLIPickElement] {
        var out = elements
        if let kinds, !kinds.isEmpty { out = out.filter { kinds.contains($0.kind.lowercased()) } }
        guard let q = query?.lowercased(), !q.isEmpty else { return out }
        return out.filter { el in
            [el.label, el.valuePreview ?? "", el.context ?? "", el.href ?? "", el.kind, el.position].contains { $0.lowercased().contains(q) }
        }
    }

    /// One row per element: id, kind, `name = value`, position, actions with state badges.
    package static func rows(_ elements: [CLIPickElement]) -> [[String]] {
        let names = CLIText.compactSiblingLabels(elements.map(listName), maxColumns: 60)
        return zip(elements, names).map { el, compact in
            var name = compact
            if let value = el.valuePreview, !value.isEmpty, value != name { name += " = \(value)" }
            if let context = el.context, !context.isEmpty { name = L10n.t("cli.pick.row.inContext.label", ["name": name, "context": context]) }
            var acts = el.actions.joined(separator: ",")
            if let state = el.state, !state.isEmpty { acts += " [\(state)]" }
            if el.focused { acts += " [focused]" }
            return [el.id, el.kind, name, el.position, acts]
        }
    }

    /// A clipped label of a non-field element is replaced by its whole text, so siblings stay told apart.
    private static func listName(_ el: CLIPickElement) -> String {
        if el.kind != "input", el.kind != "select", el.label.hasSuffix("…"),
           let full = el.fullValue?.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !full.isEmpty, full.count <= 400 {
            return full
        }
        return name(el.label)
    }

    /// `dsctl pick [list] [word] [--kind …] --page N`, written so it can be run as it stands.
    package static func listCommand(query: String?, kinds: [String], page: Int) -> String {
        var parts = ["dsctl", "pick"]
        if let q = query, !q.isEmpty {
            if PickRegistry.isSubcommand(q) || PickVocabulary.isElementID(q) || PickVocabulary.isMalformedElementID(q) { parts.append("list") }
            parts.append(CLISpell.quoted(q))
        }
        if !kinds.isEmpty { parts += ["--kind", kinds.joined(separator: ",")] }
        return (parts + ["--page", String(page)]).joined(separator: " ")
    }

    package static func readCommand(query: String?, app: String?, page: Int) -> String {
        var parts = ["dsctl", "pick", "read"]
        if let q = query, !q.isEmpty { parts.append(CLISpell.quoted(q)) }
        if let app, !app.isEmpty { parts += ["--app", CLISpell.quoted(app)] }
        return (parts + ["--page", String(page)]).joined(separator: " ")
    }

    /// `pick read` line marks: open panel first, then the kind of line.
    package static func readLine(_ line: CLIPickTextLine) -> String {
        let tags = ["heading": "# ", "item": "- ", "row": "| ", "field": L10n.t("cli.pick.badge.field.label") + " ", "alert": "! "]
        let hidden = line.area.map {
            " " + L10n.t("cli.pick.read.hiddenIn.label", ["id": $0, "direction": line.areaDirection ?? PickRegistry.scrollDirections[0],
                                                          "option": PickRegistry.scrollAreaOption])
        } ?? ""
        return "  " + (line.inPanel ? L10n.t("cli.pick.badge.panel.label") + " " : "") + (tags[line.kind] ?? "") + line.text + hidden
    }

    // MARK: Scroll

    /// Where the view is scrolled and whether there is more; nil when everything is in view or nothing is known.
    package static func scrollLine(_ scroll: CLIPickScrollHint?) -> String? {
        guard let scroll, scroll.moreAbove || scroll.moreBelow else { return nil }
        let overflow = L10n.t(scroll.moreAbove && scroll.moreBelow ? "cli.pick.scroll.moreBoth.label"
            : scroll.moreAbove ? "cli.pick.scroll.moreAbove.label" : "cli.pick.scroll.moreBelow.label")
        if let y = scroll.scrollY, let total = scroll.contentHeight {
            return L10n.t("cli.pick.scroll.web.status", ["y": y, "total": total, "overflow": overflow])
        }
        if let fraction = scroll.verticalFraction {
            let percent = Int((min(1.0, max(0.0, fraction)) * 100.0).rounded())
            return L10n.t("cli.pick.scroll.app.status", ["percent": percent, "overflow": overflow])
        }
        return nil
    }

    // MARK: Scroll areas

    /// The scroll areas section: a title, then one row per area (`id name (about N pages below, …)`), then how to
    /// scroll one. Empty when there are none.
    package static func scrollAreaLines(_ areas: [CLIPickScrollArea]) -> [String] {
        guard !areas.isEmpty else { return [] }
        let rows = areas.prefix(PickRegistry.maxScrollAreas).map { area in
            "  " + L10n.t("cli.pick.scrollArea.row.label", ["id": area.id, "label": name(area.label), "more": areaMore(area)])
        }
        return [L10n.t("cli.pick.scrollAreas.title")] + rows + [L10n.t("cli.pick.scrollAreas.hint", ["option": PickRegistry.scrollAreaOption])]
    }

    /// What an area has left, in words: `about 2 pages below, about 1 page right`.
    package static func areaMore(_ area: CLIPickScrollArea) -> String {
        let parts: [(Double, String)] = [(area.pagesAbove, "cli.pick.scrollArea.above.label"), (area.pagesBelow, "cli.pick.scrollArea.below.label"),
                                         (area.pagesLeft, "cli.pick.scrollArea.left.label"), (area.pagesRight, "cli.pick.scrollArea.right.label")]
        return parts.filter { $0.0 > 0 }
            .map { L10n.t($0.1, ["pages": max(1, Int($0.0.rounded()))]) }
            .joined(separator: L10n.t("cli.pick.scrollArea.separator.label"))
    }

    /// The `Scroll:` line when the page itself does not scroll but areas in it do; nil otherwise.
    package static func pageStillLine(_ scroll: CLIPickScrollHint?, areas: [CLIPickScrollArea]) -> String? {
        guard !areas.isEmpty, scrollLine(scroll) == nil else { return nil }
        return L10n.t("cli.pick.scroll.pageStill.status", ["option": PickRegistry.scrollAreaOption])
    }

    /// A search found nothing listed, but the text is in the hidden part of a scroll area: which area, and the command
    /// that brings it into view. Nil when no read line with an area holds the word.
    package static func hiddenMatch(_ query: String?, lines: [CLIPickTextLine], areas: [CLIPickScrollArea]) -> String? {
        guard let q = query?.lowercased(), !q.isEmpty,
              let line = lines.first(where: { $0.area != nil && $0.text.lowercased().contains(q) }), let id = line.area else { return nil }
        let label = areas.first { $0.id == id }.map { name($0.label) } ?? ""
        return L10n.t("cli.pick.hiddenInArea.status", [
            "query": query ?? "", "id": id, "label": label, "direction": line.areaDirection ?? PickRegistry.scrollDirections[0],
            "option": PickRegistry.scrollAreaOption,
        ])
    }

    // MARK: Changes

    /// One changed element, in words: no field names, and a word for "nothing" instead of a placeholder.
    package static func change(_ ch: CLIPickElementChange) -> String {
        let label = name(CLIText.middleEllipsis(ch.label, maxColumns: 44))
        let none = L10n.t(ch.field == .state ? "cli.pick.delta.noState.label" : "cli.pick.value.empty.label")
        let before = ch.before ?? (ch.field == .label ? name("") : none)
        let after = ch.after ?? (ch.field == .label ? name("") : none)
        let key: String
        switch ch.field {
        case .label: key = "cli.pick.delta.renamed.status"
        case .value where !ch.directTarget: key = "cli.pick.delta.viewValue.status"
        case .state, .value: key = "cli.pick.delta.changedTo.status"
        }
        return "  " + L10n.t(key, ["id": ch.id, "kind": ch.kind, "label": label, "before": before, "after": after])
    }

    /// Removed elements by name, at most the delta's list, then `+N` for the rest.
    package static func removedNames(_ delta: CLIPickDelta) -> String {
        var names = delta.removed.map { "\"\(CLIText.middleEllipsis(name($0.label), maxColumns: 36))\"" }
        let extra = delta.removedCount - delta.removed.count
        if extra > 0 { names.append("+\(extra)") }
        return names.joined(separator: ", ")
    }
}
