import Foundation

/// Replies after acting: what was done, any fallback, what changed on screen, and for a refusal the reason and the
/// next step (`PickRegistry.refusalHints`).
extension PickDescriber {
    package static func outcome(_ outcome: CLIPickOutcome, requestedIds: [String], app: String? = nil) -> CLIReply {
        switch outcome {
        case let .acted(tier, el, action, text, fallback, fallbackReason, focused, delta):
            var lines = acted(tier: tier, el: el, action: action, text: text, focused: focused) + el.actionNotes.map(note)
            var data: [String: Any] = ["tier": tier.rawValue, "action": action, "element": json(el), "focused": focused, "fallback": fallback]
            if fallback {
                lines.append(L10n.t("cli.pick.fallback.status", ["reason": fallbackReason.map(PickFacts.pageReason) ?? L10n.t("cli.pick.fallbackNoReason.label")]))
                data["fallbackReason"] = fallbackReason
            }
            if let text, tier != .guide {
                data["enteredLength"] = text.count
                data["fillStatus"] = el.fillStatus
            }
            after(delta, lines: &lines, data: &data, hintWhenNone: true)
            return CLIReply(lines: lines, data: data, subject: el.id)
        case let .scrolled(tier, direction, pages, dx, dy, atEdge, snap):
            return scrolled(tier: tier, direction: direction, pages: pages, dx: dx, dy: dy, atEdge: atEdge, snap: snap)
        case let .scrolledInterrupted(report):
            return scrolledInterrupted(report)
        case let .sent(tier, input, sent, delta):
            return self.sent(tier: tier, input: input, sent: sent, delta: delta)
        case let .ran(report):
            return ran(report)
        case let .refused(code, reason, other, delta):
            return refused(code: code, reason: reason, other: other, delta: delta, requestedIds: requestedIds, app: app)
        }
    }

    /// The first line after acting: what happened to which element.
    private static func acted(tier: AgentTier, el: CLIPickElement, action: String, text: String?, focused: Bool) -> [String] {
        let name = PickFacts.name(el.label)
        let values: [String: Any] = ["id": el.id, "kind": el.kind, "label": name, "action": action]
        if tier == .guide {
            return [L10n.t("cli.pick.acted.guide.status", values)] + (text != nil ? [L10n.t("cli.pick.guideInputFocused.hint")] : [])
        }
        if let text, PickRegistry.textActions.contains(action) {
            let value = el.valuePreview.flatMap { $0.isEmpty ? nil : $0 }
            if el.fillStatus == "unverified" {
                return [L10n.t("cli.pick.acted.inputUnverified.status", values.merging(["count": text.count]) { $1 })]
            }
            if el.fillStatus == "unchanged" {
                return [L10n.t("cli.pick.acted.inputUnchanged.status", values.merging(["value": value ?? L10n.t("cli.pick.value.empty.label")]) { $1 })]
            }
            if let value { return [L10n.t("cli.pick.acted.inputValue.status", values.merging(["value": value]) { $1 })] }
            return [L10n.t("cli.pick.acted.inputCount.status", values.merging(["count": text.count]) { $1 })]
        }
        let key: String
        if action == "menu" { key = "cli.pick.acted.menu.status" }
        else if action == "focus" || focused { key = "cli.pick.acted.focus.status" }
        else if action == "press" { key = "cli.pick.acted.press.status" }
        else { key = "cli.pick.acted.step.status" }
        return [L10n.t(key, values)] + echo(el)
    }

    /// What was acted on, beyond its name: its value and its surroundings, so a neighbour picked by mistake shows at
    /// once (a dropdown's current value, the group it sits in).
    private static func echo(_ el: CLIPickElement) -> [String] {
        var lines: [String] = []
        if let value = el.valuePreview, !value.isEmpty, value != el.label { lines.append(L10n.t("cli.pick.acted.value.status", ["value": value])) }
        if let context = el.context, !context.isEmpty { lines.append(L10n.t("cli.pick.acted.context.status", ["context": context])) }
        return lines
    }

    /// Keys, typed text or clipboard text: what went out (the keys by name, text by its length only), and for keys
    /// stopped part way, how many were sent.
    private static func sent(tier: AgentTier, input: CLIPickInput, sent: Int, delta: CLIPickDelta?) -> CLIReply {
        var lines: [String]
        var data: [String: Any] = ["tier": tier.rawValue, "action": input.word]
        switch input {
        case .keys:
            let combos = input.combos
            data["keys"] = combos
            data["sent"] = sent
            lines = sent < combos.count
                ? [L10n.t("cli.pick.sent.keysPartial.status", ["tier": tier.rawValue, "keys": combos.prefix(sent).joined(separator: " "),
                                                               "sent": sent, "count": combos.count])]
                : [L10n.t("cli.pick.sent.keys.status", ["tier": tier.rawValue, "keys": combos.joined(separator: " ")])]
            // A copy leaves its result on the clipboard: say how to read it.
            if input.copies { lines.append(L10n.t("cli.pick.sent.copied.hint")) }
        case .type(let text):
            data["enteredLength"] = text.count
            lines = [L10n.t("cli.pick.sent.type.status", ["tier": tier.rawValue, "count": text.count])]
        case .clipboard(let text):
            data["enteredLength"] = text.count
            lines = [L10n.t("cli.pick.sent.clipboard.status", ["tier": tier.rawValue, "count": text.count]), L10n.t("cli.pick.sent.paste.hint")]
        }
        after(delta, lines: &lines, data: &data, hintWhenNone: true)
        return CLIReply(lines: lines, data: data, subject: input.word)
    }

    private static func scrolled(tier: AgentTier, direction: String, pages: Int, dx: Double, dy: Double, atEdge: Bool, snap: CLIPickSnapshot?) -> CLIReply {
        var lines = [L10n.t("cli.pick.scrolled.direct.status", ["direction": direction, "pages": pages])]
        if atEdge { lines.append(L10n.t("cli.pick.scrolledEdge.hint")) }
        var data: [String: Any] = [
            "tier": tier.rawValue, "action": "scroll", "direction": direction, "pages": pages, "dx": dx, "dy": dy, "atEdge": atEdge,
        ]
        if let snap {
            let listed = list(snap, query: nil, kinds: nil, page: 1)
            lines += listed.lines
            data.merge(listed.data) { mine, _ in mine }
        } else {
            lines.append(L10n.t("cli.pick.afterAct.hint"))
        }
        return CLIReply(lines: lines, data: data, subject: "scroll")
    }

    /// A scroll that happened, but stopped part way, was not read back, or was not measured: says each as it is.
    private static func scrolledInterrupted(_ r: CLIPickScrollReport) -> CLIReply {
        var lines = [L10n.t("cli.pick.scrolled.partial.status", ["direction": r.direction, "done": r.pagesDone, "asked": r.pagesAsked])]
        if let stopped = r.stoppedBy { lines.append(L10n.t("cli.pick.scrolled.stopped.status", ["reason": stopped])) }
        if r.dx == nil || r.dy == nil { lines.append(L10n.t("cli.pick.scrolled.unmeasured.status")) }
        if let failure = r.readBackFailure { lines.append(L10n.t("cli.pick.scrolled.notReadBack.status", ["reason": failure])) }
        var data: [String: Any] = [
            "tier": r.tier.rawValue, "action": "scroll", "direction": r.direction, "pages": r.pagesDone,
            "pagesAsked": r.pagesAsked, "measured": r.dx != nil && r.dy != nil, "atEdge": false,
        ]
        data["dx"] = r.dx
        data["dy"] = r.dy
        data["stoppedBy"] = r.stoppedBy
        data["readBackFailure"] = r.readBackFailure
        if let snap = r.snapshot {
            let listed = list(snap, query: nil, kinds: nil, page: 1)
            lines += listed.lines
            data.merge(listed.data) { mine, _ in mine }
        } else {
            lines.append(L10n.t("cli.pick.afterAct.hint"))
        }
        return CLIReply(code: r.stopCode ?? "OK", lines: lines, data: data, subject: "scroll")
    }

    private static func ran(_ report: CLIPickRunReport) -> CLIReply {
        var lines: [String] = []
        var data: [String: Any] = [
            "totalSteps": report.totalSteps, "completedCount": report.completed.count, "remaining": report.remaining,
            "completed": report.completed.map { item -> [String: Any] in
                var row: [String: Any] = ["step": item.step, "raw": item.raw, "tier": item.tier.rawValue, "action": item.action]
                row["element"] = item.element.map(json)
                return row
            },
        ]
        guard let fail = report.failure else {
            lines.append(L10n.t("cli.pick.run.done.status", ["count": report.completed.count]))
            after(report.delta, lines: &lines, data: &data, hintWhenNone: true)
            return CLIReply(lines: lines, data: data, subject: "run")
        }
        lines.append(L10n.t("cli.pick.run.stopped.status", ["step": fail.step, "total": report.totalSteps, "reason": fail.reason]))
        if !report.completed.isEmpty { lines.append(L10n.t("cli.pick.run.completed.status", ["count": report.completed.count])) }
        if !report.remaining.isEmpty {
            lines.append(L10n.t("cli.pick.run.remaining.status", ["count": report.remaining.count]))
            lines += report.remaining.map { "  " + $0 }
        }
        var failure: [String: Any] = ["step": fail.step, "raw": fail.raw, "code": fail.code, "reason": fail.reason]
        failure["chosenElement"] = fail.otherElement.map(json)
        if !fail.candidates.isEmpty { failure["candidates"] = fail.candidates.map(json) }
        data["failedStep"] = failure
        after(report.delta, lines: &lines, data: &data, hintWhenNone: false)
        return CLIReply(code: fail.code, lines: lines, data: data, subject: "run")
    }

    /// The reason, then either what the person chose instead or the next step.
    private static func refused(code: String, reason: String, other: CLIPickElement?, delta: CLIPickDelta?,
                                requestedIds: [String], app: String?) -> CLIReply {
        var data: [String: Any] = ["reason": reason]
        var lines: [String]
        if let other {
            lines = [reason, L10n.t("cli.pick.choseOther.status", [
                "id": other.id, "kind": other.kind, "label": PickFacts.name(other.label), "position": other.position,
            ]), L10n.t("cli.pick.choseOther.hint")]
            data["chosenElement"] = json(other)
        } else {
            lines = [L10n.t("cli.pick.noActionTaken.status", ["reason": reason])]
            if let hint = nextStep(for: code, requestedIds: requestedIds, app: app) { lines.append(hint) }
        }
        after(delta, lines: &lines, data: &data, hintWhenNone: false)
        return CLIReply(code: code, lines: lines, data: data, subject: requestedIds.first)
    }

    /// The next step after a refusal: the registry's table, else the few hints that depend on the request.
    package static func nextStep(for code: String, requestedIds: [String] = [], app: String? = nil) -> String? {
        if let key = PickRegistry.refusalHints[code] { return L10n.t(key) }
        switch code {
        case "MENU_NOT_OPENED":
            let id = requestedIds.first.flatMap { $0.hasPrefix("scroll:") ? nil : $0 } ?? "<id>"
            return L10n.t("cli.pick.menuUsePress.hint", ["id": id])
        case "ACTIVATE_FAILED":
            guard let app, !app.isEmpty else { return L10n.t("cli.pick.activateFailed.hint") }
            return L10n.t("cli.pick.activateFailedApp.hint", ["command": "open -a " + CLISpell.quoted(app)])
        case "NOT_FOUND", "AMBIGUOUS_TARGET":
            return L10n.t(requestedIds.isEmpty ? "cli.pick.target.usage.hint" : "cli.pick.stale.hint")
        case "BAD_ACTION": return L10n.t("cli.pick.actions.hint", ["list": PickRegistry.listed(PickRegistry.actions)])
        case "UNSUPPORTED_ACTION": return nil
        case "USAGE": return CLIHelp.usageLine("pick")
        default: return L10n.t(PickRegistry.fallbackRefusalHint)
        }
    }
}
