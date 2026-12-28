import Foundation

/// What changed on screen after an action (`CLIPickDelta`), as lines and as `delta` data.
extension PickDescriber {
    /// Adds the delta; without one, the hint to re-read when `hintWhenNone`.
    static func after(_ delta: CLIPickDelta?, lines: inout [String], data: inout [String: Any], hintWhenNone: Bool) {
        guard let delta else {
            if hintWhenNone { lines.append(L10n.t("cli.pick.afterAct.hint")) }
            return
        }
        if let failure = delta.readBackFailure {
            lines += [L10n.t("cli.pick.notReadBack.status", ["reason": failure]), L10n.t("cli.pick.afterAct.hint")]
            data["readBack"] = "failed"
            data["readBackFailure"] = failure
            return
        }
        data["generation"] = delta.generation
        data["delta"] = json(delta)
        if delta.pageChanged, let snap = delta.snapshot {
            let target = PickFacts.target(app: delta.appName, bundle: nil, domain: delta.domain, title: delta.pageTitle)
            lines.append(L10n.t("cli.pick.delta.pageChanged.status", ["target": target]))
            let top = Array(snap.elements.prefix(PickRegistry.maxDeltaAdded))
            lines += CLIText.columns(PickFacts.rows(top), indent: "  ")
            data["elements"] = top.map(json)
        } else {
            lines += samePage(delta)
        }
        lines.append(L10n.t("cli.pick.delta.next.hint"))
    }

    static func samePage(_ delta: CLIPickDelta) -> [String] {
        var lines: [String] = []
        if let focus = delta.focus {
            var label = PickFacts.name(focus.label)
            if let value = focus.valuePreview, !value.isEmpty, value != label { label += " = \(value)" }
            lines.append(L10n.t("cli.pick.delta.focus.status", ["id": focus.id, "kind": focus.kind, "label": label]))
        }
        if !delta.notices.isEmpty {
            lines.append(L10n.t("cli.pick.delta.notices.status", ["count": delta.notices.count]))
            lines += delta.notices.map { "  ! " + $0 }
        }
        if !delta.changed.isEmpty {
            lines.append(L10n.t("cli.pick.delta.changed.status", ["count": delta.changed.count]))
            lines += delta.changed.map(PickFacts.change)
        }
        if !delta.added.isEmpty {
            lines.append(delta.addedTotal > delta.added.count
                ? L10n.t("cli.pick.delta.addedMany.status", ["shown": delta.added.count, "total": delta.addedTotal])
                : L10n.t("cli.pick.delta.added.status", ["count": delta.addedTotal]))
            lines += CLIText.columns(PickFacts.rows(delta.added), indent: "  ")
        }
        if delta.removedCount > 0 {
            lines.append(delta.removed.isEmpty
                ? L10n.t("cli.pick.delta.removed.status", ["count": delta.removedCount])
                : L10n.t("cli.pick.delta.removedList.status", ["count": delta.removedCount, "items": PickFacts.removedNames(delta)]))
        }
        if delta.added.isEmpty && delta.changed.isEmpty && delta.removedCount == 0 && delta.notices.isEmpty {
            lines.append(L10n.t(delta.targetAlreadySelected ? "cli.pick.delta.alreadySelected.status" : "cli.pick.delta.unchanged.status"))
        }
        return lines
    }

    static func json(_ delta: CLIPickDelta) -> [String: Any] {
        var o: [String: Any] = [
            "generation": delta.generation, "pageChanged": delta.pageChanged,
            "added": delta.added.map(json), "addedTotal": delta.addedTotal,
            "removed": delta.removed.map(json), "removedCount": delta.removedCount,
            "changed": delta.changed.map { ch -> [String: Any] in
                var c: [String: Any] = ["id": ch.id, "kind": ch.kind, "label": ch.label, "field": ch.field.rawValue, "directTarget": ch.directTarget]
                c["before"] = ch.before
                c["after"] = ch.after
                return c
            },
            "targetAlreadySelected": delta.targetAlreadySelected,
        ]
        o["focus"] = delta.focus.map(json)
        if !delta.notices.isEmpty { o["notices"] = delta.notices }
        o["appName"] = delta.appName
        o["domain"] = delta.domain
        o["windowTitle"] = delta.pageTitle
        return o
    }
}
