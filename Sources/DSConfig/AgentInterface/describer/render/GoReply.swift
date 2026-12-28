import Foundation

/// GO-3: the `dsctl go` reply and the status line every `pick` / `go` reply ends
/// with. Short, and where the run got to first:
///
/// ```
/// go 6/9 · stopped at line 7
/// ✓ 1-6
/// ✗ 7  f 12 报告  → STALE_ELEMENT: …
///   next step
/// · 8-9 not run
/// @ 812.40 Chrome "收件箱" · focus 3:5 · held none
/// Δ +2 ~1 -1
///   + 3:21 button "撤销"
/// ```
extension PickDescriber {
    // MARK: The status line

    /// `reply` with the status line (at `statusAt`, else last) and its `state` data; the unlocked notice before it.
    package static func withState(_ state: CLIPickState?, _ reply: CLIReply, unlocked: Bool = false) -> CLIReply {
        guard let state else { return reply }
        var out = reply
        var lines = unlocked ? [L10n.t("cli.go.unlocked.status")] : []
        lines.append(stateLine(state))
        let at = min(max(reply.statusAt ?? reply.lines.count, 0), reply.lines.count)
        out.lines.insert(contentsOf: lines, at: at)
        out.data["state"] = json(state)
        if unlocked { out.data["unlocked"] = true }
        return out
    }

    static func stateLine(_ state: CLIPickState) -> String {
        let none = L10n.t("cli.go.state.none.label")
        var front = state.app ?? L10n.t("cli.pick.appUnnamed.label")
        if let window = state.window, !window.isEmpty, window != state.app {
            front += " \"\(CLIText.middleEllipsis(window, maxColumns: PickRegistry.maxTitleColumns))\""
        }
        return L10n.t("cli.go.state.status", [
            "time": String(format: "%.2f", state.time), "front": front, "focus": state.focus ?? none,
            "held": state.held.isEmpty ? none : state.held.joined(separator: "+"),
        ])
    }

    static func json(_ state: CLIPickState) -> [String: Any] {
        var o: [String: Any] = ["t": (state.time * 100).rounded() / 100, "held": state.held]
        o["app"] = state.app
        o["window"] = state.window
        o["focus"] = state.focus
        return o
    }

    // MARK: `dsctl go`

    /// The run's reply. `steps` are the lines sent (`CLIGo.steps`), so a step number maps back to its line.
    package static func go(_ outcome: CLIPickOutcome, plan: CLIGoPlan, steps: [CLIPickRunStep]) -> CLIReply {
        switch outcome {
        case .ran(let report):
            let stopLine = report.failure.flatMap { f in steps.indices.contains(f.step - 1) ? steps[f.step - 1].line : nil }
            return go(plan: plan, detail: report.go ?? CLIGoDetail(), failure: report.failure.map { f in
                GoLineFailure(line: stopLine ?? 0, raw: f.raw, code: f.code, reason: f.reason, hint: f.hint, candidates: f.candidates)
            }, delta: report.delta)
        case let .refused(code, reason, _, delta):
            // Refused before the first line ran (busy, the controller away, the app not readable, a locked screen).
            let first = steps.first
            return go(plan: plan, detail: CLIGoDetail(), failure: GoLineFailure(
                line: first?.line ?? plan.writtenLines.first ?? 0, raw: first?.raw ?? "", code: code, reason: reason, hint: nil,
                candidates: []), delta: delta)
        default:
            let first = steps.first
            return go(plan: plan, detail: CLIGoDetail(), failure: GoLineFailure(
                line: first?.line ?? 0, raw: first?.raw ?? "", code: "NOT_PICKABLE", reason: L10n.t("cli.go.err.unexpected.error"),
                hint: nil, candidates: []), delta: nil)
        }
    }

    /// A refusal before anything was sent (the screen locked), in the run's shape.
    package static func goRefused(_ problem: CLIProblem, plan: CLIGoPlan, steps: [CLIPickRunStep]) -> CLIReply {
        let first = steps.first
        return go(plan: plan, detail: CLIGoDetail(), failure: GoLineFailure(
            line: first?.line ?? plan.writtenLines.first ?? 0, raw: first?.raw ?? "", code: problem.code,
            reason: problem.lines.first ?? problem.code, hint: problem.lines.dropFirst().first, candidates: []), delta: nil)
    }

    struct GoLineFailure {
        var line: Int
        var raw: String
        var code: String
        var reason: String
        var hint: String?
        var candidates: [CLIPickElement]
    }

    static func go(plan: CLIGoPlan, detail: CLIGoDetail, failure: GoLineFailure?, delta: CLIPickDelta?) -> CLIReply {
        let written = plan.writtenLines
        // Where the run ended: the failing line, the `stop` line, or past the end. Inside a rule's body (GO-4), the
        // program stood at the line the rule fired before: that line and the rest did not run.
        let resume = detail.trace?.resumeLine
        let endLine = resume ?? failure?.line ?? detail.stoppedByProgram.map { $0 + 1 } ?? Int.max
        let before = written.filter { $0 < endLine }
        let notRun = resume.map { at in written.filter { $0 >= at && $0 != failure?.line && $0 != detail.stoppedByProgram } }
            ?? written.filter { $0 > (failure?.line ?? detail.stoppedByProgram ?? Int.max) }
        let skippedLines = Set(detail.skipped.map(\.line))
        let ok = before.filter { !skippedLines.contains($0) }

        var lines: [String] = []
        let counts: [String: Any] = ["ran": before.count, "total": plan.total]
        if let failure {
            lines.append(L10n.t("cli.go.head.stopped.status", counts.merging(["line": failure.line]) { $1 }))
        } else if let stop = detail.stoppedByProgram {
            lines.append(L10n.t("cli.go.head.ended.status", counts.merging(["line": stop]) { $1 }))
        } else {
            lines.append(L10n.t("cli.go.head.done.status", counts))
        }
        if let trace = detail.trace {
            lines.append(traceLine(trace, ended: ended(failure: failure, detail: detail)))
        }
        if !ok.isEmpty { lines.append(L10n.t("cli.go.done.status", ["lines": ranges(ok, in: written)])) }
        for skip in detail.skipped {
            lines.append(L10n.t("cli.go.skipped.status", ["line": skip.line, "code": skip.code, "reason": skip.reason]))
        }
        if let text = detail.stopText, !text.isEmpty { lines.append(L10n.t("cli.go.stopText.status", ["text": text])) }
        if let failure {
            lines.append(L10n.t("cli.go.failed.status", [
                "line": failure.line, "raw": failure.raw, "code": failure.code, "reason": failure.reason,
            ]))
            if let hint = failure.hint ?? nextStep(for: failure.code, requestedIds: ["go"]) { lines.append("  " + hint) }
        }
        if let resume { lines.append(L10n.t("cli.go.inRule.status", ["line": resume])) }
        if !notRun.isEmpty { lines.append(L10n.t("cli.go.notRun.status", ["lines": ranges(notRun, in: written)])) }
        for look in detail.looks { lines += lookLines(look) }
        let statusAt = lines.count
        lines += deltaLines(delta)

        var data: [String: Any] = [
            "ran": before.count, "total": plan.total, "done": ok, "notRun": notRun,
            "skipped": detail.skipped.map { ["line": $0.line, "raw": $0.raw, "code": $0.code, "reason": $0.reason] as [String: Any] },
            "looks": detail.looks.map { look -> [String: Any] in
                var o: [String: Any] = ["line": look.line]
                o["delta"] = look.delta.map(json)
                o["failure"] = look.failure
                return o
            },
        ]
        if let failure {
            data["stoppedAt"] = failure.line
            var f: [String: Any] = ["line": failure.line, "raw": failure.raw, "code": failure.code, "reason": failure.reason]
            f["hint"] = failure.hint ?? nextStep(for: failure.code, requestedIds: ["go"])
            if !failure.candidates.isEmpty { f["candidates"] = failure.candidates.map(json) }
            data["failure"] = f
        }
        if let stop = detail.stoppedByProgram {
            data["endedAt"] = stop
            data["stopText"] = detail.stopText
        }
        if let trace = detail.trace {
            var t: [String: Any] = [
                "actions": trace.actions, "ended": ended(failure: failure, detail: detail),
                "loops": trace.loops.map { ["line": $0.line, "word": $0.word, "rounds": $0.rounds, "met": $0.met] as [String: Any] },
                "rules": trace.rules.map { ["line": $0.line, "raw": $0.raw, "fires": $0.fires] as [String: Any] },
            ]
            t["resumeLine"] = trace.resumeLine
            data["trace"] = t
        }
        if let delta {
            if let failure = delta.readBackFailure { data["readBackFailure"] = failure } else { data["delta"] = json(delta) }
        }
        var reply = CLIReply(code: failure?.code ?? "OK", lines: lines, data: data, subject: "go")
        reply.pinnedHead = detail.trace == nil ? 1 : 2
        reply.statusAt = statusAt
        return reply
    }

    /// GO-4: how the program went, `go 37 actions · until ×12 · on "允许通知" ×2 · ended: done`.
    static func traceLine(_ trace: CLIGoTrace, ended: String) -> String {
        var parts = trace.loops.map { L10n.t("cli.go.trace.loop.label", ["word": $0.word, "rounds": $0.rounds]) }
        parts += trace.rules.map { L10n.t("cli.go.trace.rule.label", ["rule": $0.raw, "fires": $0.fires]) }
        return L10n.t("cli.go.trace.status", [
            "actions": trace.actions, "parts": parts.map { " · " + $0 }.joined(), "ended": ended,
        ])
    }

    /// How the program ended, in ASCII: `done`, `stop`, `fail`, or the code it stopped with.
    static func ended(failure: GoLineFailure?, detail: CLIGoDetail) -> String {
        if let failure { return failure.code == "PROGRAM_FAILED" ? "fail" : failure.code }
        return detail.stoppedByProgram == nil ? "done" : "stop"
    }

    /// Written lines as ranges over the written order (`1-6, 9`): a comment or blank line between two lines that
    /// both ran does not break the range.
    static func ranges(_ chosen: [Int], in written: [Int]) -> String {
        let wanted = Set(chosen)
        var parts: [String] = []
        var start: Int?, last: Int?
        func close() {
            guard let s = start, let l = last else { return }
            parts.append(s == l ? "\(s)" : "\(s)-\(l)")
            start = nil; last = nil
        }
        for line in written {
            if wanted.contains(line) {
                if start == nil { start = line }
                last = line
            } else {
                close()
            }
        }
        close()
        return parts.joined(separator: ", ")
    }

    static func lookLines(_ look: CLIGoLook) -> [String] {
        guard let delta = look.delta else {
            return [L10n.t("cli.go.lookFailed.status", ["line": look.line, "reason": look.failure ?? ""])]
        }
        return [L10n.t("cli.go.look.status", deltaCounts(delta).merging(["line": look.line]) { $1 })] + deltaItems(delta)
    }

    /// The closing `Δ`: what changed from the start of the run, at most `GoRegistry.maxDeltaLines` items.
    static func deltaLines(_ delta: CLIPickDelta?) -> [String] {
        guard let delta else { return [] }
        if let failure = delta.readBackFailure { return [L10n.t("cli.go.deltaNotRead.status", ["reason": failure])] }
        if delta.pageChanged {
            let target = PickFacts.target(app: delta.appName, bundle: nil, domain: delta.domain, title: delta.pageTitle)
            return [L10n.t("cli.go.deltaPage.status", ["target": target])] + delta.notices.map { "  ! " + $0 }
        }
        return [L10n.t("cli.go.delta.status", deltaCounts(delta))] + deltaItems(delta)
    }

    static func deltaCounts(_ delta: CLIPickDelta) -> [String: Any] {
        ["added": delta.addedTotal, "changed": delta.changed.count, "removed": delta.removedCount]
    }

    static func deltaItems(_ delta: CLIPickDelta) -> [String] {
        var items = delta.notices.map { "  ! " + $0 }
        items += delta.added.map { el in
            L10n.t("cli.go.delta.added.status", ["id": el.id, "kind": el.kind, "label": goName(el.label)])
        }
        items += delta.changed.map { ch in
            L10n.t("cli.go.delta.changed.status", [
                "id": ch.id, "kind": ch.kind, "label": goName(ch.label),
                "after": ch.after.map { "\"\(CLIText.middleEllipsis($0, maxColumns: 40))\"" } ?? L10n.t("cli.pick.value.empty.label"),
            ])
        }
        items += delta.removed.map { el in
            L10n.t("cli.go.delta.removed.status", ["id": el.id, "kind": el.kind, "label": goName(el.label)])
        }
        let max = GoRegistry.maxDeltaLines
        let listedTotal = delta.addedTotal + delta.changed.count + delta.removedCount + delta.notices.count
        guard items.count > max || listedTotal > items.count else { return items }
        let shown = Array(items.prefix(max))
        return shown + [L10n.t("cli.go.delta.more.status", ["count": listedTotal - shown.count])]
    }

    static func goName(_ label: String) -> String {
        "\"" + CLIText.middleEllipsis(PickFacts.name(label), maxColumns: 40) + "\""
    }
}
