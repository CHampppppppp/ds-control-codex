// PICK-EGO state: what the person sees and feels before an Agent action (highlight, bar, bubble, cue, pan).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    // MARK: Unified Visual Rendering (In-Page Shadow DOM for Web · Shared `PickOverlay` for AX)

    package func showQueueBanner(snapshot: LoadedSnapshot) {
        let text = L10n.t("app.agentPick.queued.status")
        if let page = webPage(for: snapshot) {
            page.upkeep("hints.banner", ["text": text, "color": highlightColor()])
        } else {
            overlay?.setBanner(PickBanner(text: text, anchor: snapshot.window))
        }
    }

    package func clearQueueBanner(snapshot: LoadedSnapshot) {
        if let page = webPage(for: snapshot) {
            page.upkeep("hints.banner", ["text": NSNull()])
        } else {
            overlay?.setBanner(nil)
        }
    }

    package func payloadLabel(for action: String, text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        switch action {
        case "fill": return L10n.t("app.agentPick.bubble.fill.label")
        case "insert": return L10n.t("app.agentPick.bubble.insert.label")
        default: return nil
        }
    }

    /// What the bubble of a tier is headed with, the same words as its bar: `confirm` asks, `guide` suggests. `direct`
    /// asks nothing, so its bubble (only ever the text about to be entered) has no heading.
    package static func bubbleTitle(guide: Bool) -> String {
        L10n.t(guide ? "app.agentPick.bar.guide.title" : "app.agentPick.bar.confirm.title")
    }

    /// `title` nil: none.
    package func webBubbleDict(title: String?, why: String?, action: String, text: String?, targetId: String?) -> [String: Any]? {
        let cleanWhy = why ?? ""
        let pLabel = payloadLabel(for: action, text: text)
        let pText = (pLabel != nil) ? text : nil
        guard !cleanWhy.isEmpty || pText != nil else { return nil }
        var dict: [String: Any] = ["text": cleanWhy]
        if let title { dict["title"] = title }
        if let targetId { dict["targetId"] = targetId }
        if let pLabel { dict["payloadLabel"] = pLabel }
        if let pText { dict["payload"] = pText }
        return dict
    }

    package func nativeBubble(title: String?, why: String?, action: String, text: String?, target: PickRect, pulse: Bool = false) -> PickBubble? {
        let cleanWhy = why ?? ""
        let pLabel = payloadLabel(for: action, text: text)
        let pText = (pLabel != nil) ? text : nil
        guard !cleanWhy.isEmpty || pText != nil else { return nil }
        return PickBubble(
            title: title ?? "",
            text: cleanWhy,
            target: target,
            payloadLabel: pLabel,
            payload: pText,
            pulse: pulse
        )
    }

    /// The header's step line for an act on `entry` (N1): the same name and kind the reply uses.
    package static func actStep(_ entry: TargetEntry, action: String, text: String?) -> PickStepFact {
        .act(action: action, kind: entry.cli.kind, label: entry.cli.label, text: text)
    }

    /// The header's step line for a scroll: its direction, and the area when it is not the page.
    package static func scrollStep(_ request: CLIPickScrollRequest, area: TargetEntry?) -> PickStepFact {
        .scroll(direction: request.direction, area: area.map { $0.cli.label.isEmpty ? $0.cli.id : $0.cli.label })
    }

    /// `--in`: the page's markers show the scroll area alone (selected), instead of none. A gone area fails the
    /// announcement (nothing scrolls).
    package static func areaHighlight(_ area: TargetEntry?) -> [String: Any] {
        guard let area else { return [:] }
        return ["keepGeneration": true, "onlyIds": [area.cli.id], "selectedId": area.cli.id, "allowEmpty": false]
    }

    package func titled(_ base: String, stepProgress: (step: Int, total: Int)?) -> String {
        guard let p = stepProgress else { return base }
        let tag = L10n.t("app.agentPick.bar.step.title", ["step": p.step, "total": p.total])
        return "\(tag) · \(base)"
    }

    /// `direct` scroll: no question; the area that is about to move is marked, and the strip says which way and why.
    package func showDirectScroll(token: Int, snapshot: LoadedSnapshot, request: CLIPickScrollRequest, why: String?, cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil) {
        let area = scrollArea(for: request, in: snapshot)
        var args: [String: Any] = [
            "onlyIds": [String](), "allowEmpty": true, "hideBar": true, "color": highlightColor(),
        ]
        args.merge(Self.areaHighlight(area)) { _, new in new }
        let color = highlightColor()
        let rects = area.map { [$0.rect] } ?? []
        let what = PickAnnouncement(token: token, kind: .scroll, pid: snapshot.pid, source: snapshot.source, target: area?.rect,
                                    step: Self.scrollStep(request, area: area), why: why)
        announce(what, snapshot: snapshot, cue: cue, web: args,
                 native: { $0.show(rects, selected: rects.isEmpty ? nil : 0, color: color, bar: nil, bubble: nil) },
                 settleAnnouncement(token, then: then))
    }

    /// `direct`: the element is marked; what is done and why is on the strip. Text about to be entered is still shown
    /// in full, by the element, before it goes in.
    package func showDirect(token: Int, snapshot: LoadedSnapshot, entry: TargetEntry, action: String, text: String?, why: String?,
                    stepProgress: (step: Int, total: Int)? = nil, cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil) {
        var args: [String: Any] = [
            "keepGeneration": true,
            "onlyIds": [entry.cli.id],
            "selectedId": entry.cli.id,
            "hideBar": true,
            "color": highlightColor(),
        ]
        if let bubble = webBubbleDict(title: nil, why: nil, action: action, text: text, targetId: entry.cli.id) {
            args["bubble"] = bubble
        }
        let bubble = nativeBubble(title: nil, why: nil, action: action, text: text, target: entry.rect)
        let color = highlightColor()
        let what = PickAnnouncement(token: token, kind: .act, pid: snapshot.pid, source: snapshot.source, target: entry.rect,
                                    step: Self.actStep(entry, action: action, text: text), why: why)
        announce(what, snapshot: snapshot, cue: cue, web: args, native: { $0.show([entry.rect], selected: 0, color: color, bar: nil, bubble: bubble) },
                 settleAnnouncement(token, then: then))
    }

    package func showConfirm(token: Int, snapshot: LoadedSnapshot, entry: TargetEntry, action: String, text: String?, why: String?,
                     stepProgress: (step: Int, total: Int)? = nil, cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil) {
        let (approveKey, denyKey) = choiceKeyIds()
        let barTitle = titled(L10n.t("app.agentPick.bar.confirm.title"), stepProgress: stepProgress)

            var args: [String: Any] = [
                "keepGeneration": true,
                "onlyIds": [entry.cli.id],
                "selectedId": entry.cli.id,
                "bar": [
                    "title": barTitle,
                    "hints": [
                        [approveKey, L10n.t("app.agentPick.bar.approve.action")],
                        [denyKey, L10n.t("app.agentPick.bar.deny.action")],
                    ],
                ],
                "pulse": true,
                "color": highlightColor(),
            ]
            if let bubble = webBubbleDict(title: Self.bubbleTitle(guide: false), why: why, action: action, text: text, targetId: entry.cli.id) {
                args["bubble"] = bubble
            }

        let bar = PickBar(
            title: barTitle,
            hints: [
                .init(role: .confirm, word: L10n.t("app.agentPick.bar.approve.action")),
                .init(role: .back, word: L10n.t("app.agentPick.bar.deny.action")),
            ],
            label: entry.cli.label.isEmpty ? entry.cli.kind : entry.cli.label,
            labelTitle: L10n.t("app.agentPick.bar.target.label"),
            anchor: snapshot.window,
            swapConfirm: swapConfirm()
        )
        let bubble = nativeBubble(title: Self.bubbleTitle(guide: false), why: why, action: action, text: text, target: entry.rect, pulse: true)
        let color = highlightColor()
        let what = PickAnnouncement(token: token, kind: .act, pid: snapshot.pid, source: snapshot.source, target: entry.rect,
                                    asks: true, step: Self.actStep(entry, action: action, text: text), why: why)
        announce(what, snapshot: snapshot, cue: cue, web: args,
                 native: { $0.show([entry.rect], selected: 0, color: color, bar: bar, bubble: bubble, pulse: true) },
                 settleAnnouncement(token, then: then))
    }

    package func drawGuide(
        token: Int,
        snapshot: LoadedSnapshot,
        candidates: [String],
        action: String,
        text: String?,
        why: String,
        selectedIndex: Int,
        openWeb: Bool,
        stepProgress: (step: Int, total: Int)? = nil,
        cue: (AgentPickCue, Double)? = nil, then: ((Announced) -> Void)? = nil
    ) {
        let currentEntry = snapshot.entries[selectedIndex]
        // The bubble stays on a candidate while the selection wanders off them.
        let bubbleAnchorEntry = candidates.contains(currentEntry.cli.id) ? currentEntry
            : snapshot.entries.first(where: { candidates.contains($0.cli.id) }) ?? currentEntry
        let (chooseKey, exitKey) = choiceKeyIds()
        let barTitle = titled(L10n.t("app.agentPick.bar.guide.title"), stepProgress: stepProgress)

        var args: [String: Any] = [:]
        if snapshot.source == "web" {
            guard openWeb else {
                webPage(for: snapshot)?.upkeep("hints.select", ["id": currentEntry.cli.id, "bubbleTargetId": bubbleAnchorEntry.cli.id])
                return
            }
            args = webGuideArgs(selected: currentEntry, candidates: candidates, title: barTitle, keys: (chooseKey, exitKey))
            if let bubble = webBubbleDict(title: Self.bubbleTitle(guide: true), why: why, action: action, text: text, targetId: bubbleAnchorEntry.cli.id) {
                args["bubble"] = bubble
            }
        }

        let bubble = nativeBubble(title: Self.bubbleTitle(guide: true), why: why, action: action, text: text, target: bubbleAnchorEntry.rect, pulse: true)
            ?? PickBubble(title: Self.bubbleTitle(guide: true), text: why, target: bubbleAnchorEntry.rect, pulse: true)
        let bar = PickBar(
            title: barTitle,
            hints: [
                .init(role: .confirm, word: L10n.t("app.agentPick.bar.choose.action")),
                .init(role: .back, word: L10n.t("app.agentPick.bar.exit.action")),
            ],
            label: currentEntry.cli.label.isEmpty ? currentEntry.cli.kind : currentEntry.cli.label,
            labelTitle: L10n.t("app.pick.selected.label"),
            anchor: snapshot.window,
            swapConfirm: swapConfirm()
        )
        let candidateSet = Set(candidates)
        let secondaryCandidates = snapshot.entries.enumerated().compactMap { idx, entry in
            idx != selectedIndex && candidateSet.contains(entry.cli.id) ? entry.rect : nil
        }
        let color = highlightColor()
        // The strip names what the Agent suggests, as the bubble does, not whatever the selection passes over.
        let what = PickAnnouncement(token: token, kind: .act, pid: snapshot.pid, source: snapshot.source, target: currentEntry.rect,
                                    asks: true, step: Self.actStep(bubbleAnchorEntry, action: action, text: text), why: why)
        announce(what, snapshot: snapshot, cue: cue, web: args, native: {
            $0.show(snapshot.entries.map(\.rect), selected: selectedIndex, color: color, bar: bar, bubble: bubble,
                    candidates: secondaryCandidates, pulse: true)
        }, settleAnnouncement(token, then: then))
    }

    package func webGuideArgs(selected: TargetEntry, candidates: [String], title: String, keys: (String, String)) -> [String: Any] {
        [
            "keepGeneration": true,
            "selectedId": selected.cli.id,
            "candidates": candidates,
            "bar": [
                "title": title,
                "hints": [[keys.0, L10n.t("app.agentPick.bar.choose.action")], [keys.1, L10n.t("app.agentPick.bar.exit.action")]],
            ],
            "pulse": true,
            "color": highlightColor(),
        ]
    }

    package func panForScroll(_ direction: String) -> Double {
        switch direction {
        case "left": return -0.45
        case "right": return 0.45
        default: return 0
        }
    }

    package func panForEntry(_ entry: TargetEntry, in snapshot: LoadedSnapshot) -> Double {
        if snapshot.source == "web" {
            let payload: [String: Any] = [
                "selected": ["rect": ["left": entry.rect.left, "width": entry.rect.width]],
                "viewport": snapshot.webViewport ?? [:],
            ]
            return PickWebPan.of(payload)
        }
        return panOf(entry.rect, in: snapshot.window)
    }

    package func panOf(_ rect: PickRect, in window: CGRect) -> Double {
        let midX = rect.left + rect.width / 2
        let screensList = screens()
        if let screen = screensList.first(where: { $0.contains(CGPoint(x: midX, y: rect.top + rect.height / 2)) }), screen.width > 0 {
            let across = (midX - Double(screen.minX)) / Double(screen.width)
            return max(-1, min(1, across * 2 - 1))
        }
        guard window.width > 0 else { return 0 }
        let across = (midX - Double(window.minX)) / Double(window.width)
        return max(-1, min(1, across * 2 - 1))
    }
}
