import Foundation

/// The section that opens a reply when the person changed something since the Agent's last call ("same page"): what
/// the person did through DS Control, how much they used the mouse and keyboard and where, a front app change, and what
/// changed on screen against the Agent's last snapshot (the post-action delta's own lines).
extension PickDescriber {
    /// `reply` with the person's section in front of its lines and as `personChanges` data. Nil changes: `reply` as is.
    package static func withPerson(_ changes: CLIPickPersonChanges?, _ reply: CLIReply) -> CLIReply {
        guard let changes else { return reply }
        var out = reply
        let head = min(reply.pinnedHead, reply.lines.count)
        let section = person(changes)
        out.lines = Array(reply.lines.prefix(head)) + section + Array(reply.lines.dropFirst(head))
        if let at = reply.statusAt, at >= head { out.statusAt = at + section.count }
        out.data["personChanges"] = json(changes)
        return out
    }

    /// The section's lines.
    static func person(_ changes: CLIPickPersonChanges) -> [String] {
        var lines = [L10n.t("cli.pick.person.title.status")]
        lines += changes.actions.map(personAction)
        if changes.actionsTotal > changes.actions.count {
            lines.append("  " + L10n.t("cli.pick.person.more.status", ["count": changes.actionsTotal - changes.actions.count]))
        }
        if changes.inputCount > 0 {
            let apps = changes.inputApps.isEmpty ? L10n.t("cli.pick.appUnnamed.label") : changes.inputApps.joined(separator: ", ")
            lines.append("  " + L10n.t("cli.pick.person.input.status", ["count": changes.inputCount, "apps": apps]))
        }
        if changes.frontChanged, let to = changes.frontAfter {
            let from = changes.frontBefore ?? L10n.t("cli.pick.appUnnamed.label")
            lines.append("  " + L10n.t("cli.pick.person.front.status", ["from": from, "to": to]))
        }
        if let failure = changes.readFailure {
            lines.append("  " + L10n.t("cli.pick.person.readFailed.status", ["reason": failure]))
        } else if let delta = changes.delta {
            lines += personScreen(delta)
        }
        return lines
    }

    private static func personAction(_ action: CLIPickPersonAction) -> String {
        let values: [String: Any] = [
            "what": L10n.of("cli.pick.person.kind", action.kind + ".label"),
            "label": PickFacts.name(action.label ?? ""),
            "target": action.target ?? L10n.t("cli.pick.appUnnamed.label"),
        ]
        var line = "  " + L10n.t(action.label == nil ? "cli.pick.person.actionBare.status" : "cli.pick.person.action.status", values)
        if action.count > 1 { line += L10n.t("cli.pick.person.times.label", ["count": action.count]) }
        return line
    }

    /// The screen against the Agent's last snapshot: a new page or app with its first elements, or the same page's
    /// changes (the post-action delta's lines).
    private static func personScreen(_ delta: CLIPickDelta) -> [String] {
        guard delta.pageChanged, let snap = delta.snapshot else { return samePage(delta) }
        let target = PickFacts.target(app: delta.appName, bundle: nil, domain: delta.domain, title: delta.pageTitle)
        return [L10n.t("cli.pick.delta.pageChanged.status", ["target": target])]
            + CLIText.columns(PickFacts.rows(Array(snap.elements.prefix(PickRegistry.maxDeltaAdded))), indent: "  ")
    }

    static func json(_ changes: CLIPickPersonChanges) -> [String: Any] {
        var o: [String: Any] = [
            "actor": "person",
            "actions": changes.actions.map { a -> [String: Any] in
                var item: [String: Any] = ["kind": a.kind, "count": a.count]
                item["label"] = a.label
                item["target"] = a.target
                return item
            },
            "actionsTotal": changes.actionsTotal, "inputCount": changes.inputCount, "inputApps": changes.inputApps,
        ]
        if changes.frontChanged {
            o["frontBefore"] = changes.frontBefore
            o["frontAfter"] = changes.frontAfter
        }
        o["delta"] = changes.delta.map(json)
        o["readFailure"] = changes.readFailure
        return o
    }
}
