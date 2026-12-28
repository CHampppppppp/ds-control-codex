import Foundation

/// `dsctl agent`: the Agent tiers in force, read only (changing them is the person's, on the controller).
extension PickDescriber {
    package static func agentStatus(_ snap: CLIAgentStatusSnapshot, offline: Bool = false, version: String) -> CLIReply {
        let global = PickEffectiveTier.global(snap)
        var lines: [String] = []
        if let global {
            lines.append(global == snap.configured.tier
                ? L10n.t("cli.agent.global.status", ["tier": global.rawValue])
                : L10n.t("cli.agent.globalPending.status", ["effective": global.rawValue, "configured": snap.configured.tier.rawValue]))
        } else {
            lines.append(L10n.t("cli.agent.globalConfigured.status", ["tier": snap.configured.tier.rawValue]))
        }
        lines.append(L10n.t(snap.configured.speech ? "cli.agent.speechOn.status" : "cli.agent.speechOff.status"))
        switch PickEffectiveTier.stillness(snap) {
        case .off: lines.append(L10n.t("cli.agent.stillnessOff.error"))
        case .pending: lines.append(L10n.t("cli.agent.stillnessPending.status"))
        case .on: lines.append(L10n.t("cli.agent.stillnessOn.status"))
        }
        lines += rules(snap, snap.configured.apps, none: "cli.agent.noApps.status", title: "cli.agent.apps.title") { bundle in
            (CLISpell.appName(bundle) + " (\(bundle))", PickEffectiveTier.rule(snap, bundle: bundle))
        }
        lines += rules(snap, snap.configured.domains, none: "cli.agent.noDomains.status", title: "cli.agent.domains.title") { domain in
            (domain, PickEffectiveTier.rule(snap, domain: domain))
        }
        lines += agentFooter(snap, offline: offline)
        return CLIReply(lines: lines, data: agentJSON(snap, global: global), version: version)
    }

    /// One block of app or domain rules: each with its configured tier, and the tier in force when that differs.
    private static func rules(_ snap: CLIAgentStatusSnapshot, _ rules: [String: AgentTier], none: String, title: String,
                              row: (String) -> (name: String, effective: AgentTier?)) -> [String] {
        guard !rules.isEmpty else { return [L10n.t(none)] }
        let rows: [[String]] = rules.keys.sorted().map { key in
            let configured = rules[key]!
            let (name, effective) = row(key)
            guard let effective, effective != configured else { return [name, configured.rawValue] }
            return [name, L10n.t("cli.agent.overridePending.status", ["effective": effective.rawValue, "configured": configured.rawValue])]
        }
        return [L10n.t(title)] + CLIText.columns(rows, indent: "  ")
    }

    private static func agentFooter(_ snap: CLIAgentStatusSnapshot, offline: Bool) -> [String] {
        var lines: [String] = []
        if let name = snap.frontName ?? snap.frontBundle {
            if !snap.frontPickable {
                lines.append(L10n.t("cli.agent.frontSelf.status", ["target": name]))
            } else {
                lines.append(L10n.t(snap.confirmedKnown ? "cli.agent.front.status" : "cli.agent.frontConfigured.status", [
                    "target": snap.frontDomain.map { "\(name) · \($0)" } ?? name,
                    "tier": snap.frontEffective.rawValue,
                    "source": sourceWords(snap.frontSource),
                ]))
            }
            if let note = snap.frontNote { lines.append(note) }
        }
        if !snap.confirmedKnown {
            lines.append(L10n.t("cli.agent.offlineUnverified.hint"))
        } else if !snap.looser.isEmpty && !offline {
            lines.append(L10n.t("cli.agent.unconfirmed.hint", ["count": snap.looser.count]))
        }
        if offline {
            lines.append(L10n.t("cli.offline.hint"))
        } else if snap.confirmedKnown {
            lines.append(L10n.t(snap.frontPickable ? "cli.agent.next.hint" : "cli.agent.frontSelf.hint"))
        }
        return lines
    }

    private static func agentJSON(_ snap: CLIAgentStatusSnapshot, global: AgentTier?) -> [String: Any] {
        var globalObj: [String: Any] = ["configured": snap.configured.tier.rawValue]
        globalObj["effective"] = global?.rawValue
        var data: [String: Any] = [
            "confirmedKnown": snap.confirmedKnown, "global": globalObj, "speech": snap.configured.speech,
            "stillnessGuard": PickEffectiveTier.stillnessGuard(snap),
            "apps": snap.configured.apps.mapValues(\.rawValue), "domains": snap.configured.domains.mapValues(\.rawValue),
        ]
        if snap.confirmedKnown { data["unconfirmedCount"] = snap.looser.count }
        guard let bundle = snap.frontBundle else { return data }
        var front: [String: Any] = ["bundle": bundle, "name": snap.frontName ?? bundle, "pickable": snap.frontPickable]
        if snap.frontPickable {
            front["source"] = source(snap.frontSource)
            front[snap.confirmedKnown ? "effectiveTier" : "configuredTier"] = snap.frontEffective.rawValue
        }
        front["domain"] = snap.frontDomain
        front["note"] = snap.frontNote
        data["front"] = front
        return data
    }
}
