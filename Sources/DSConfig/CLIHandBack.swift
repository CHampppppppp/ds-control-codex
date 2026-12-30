import Foundation

/// AC-COVER B8: which front apps get the controller back (design 4.2). DS Control holds the controller everywhere
/// except while a game is in front: an app on the user's list decides for itself (`handBack`: give, or keep it even
/// though it looks like a game); any other app is a game when one of the three rules (`hand-back-steam` …) says so.
package enum CLIHandBack {
    static let commands: [CLICommand] = [
        .read("hand-back", "dsctl hand-back", most: 0) { c in show(c) },
        .edit("hand-back set", "dsctl hand-back set <app> give|keep|auto [--check]", most: 2) { c, draft in try set(c, &draft) },
    ]

    static let rules: [(setting: String, key: String)] = [
        ("hand-back-steam", "cli.handBack.rule.steam.label"), ("hand-back-game-category", "cli.handBack.rule.category.label"),
        ("hand-back-steam-path", "cli.handBack.rule.path.label"),
    ]

    static func show(_ c: CLICall) -> CLIReply {
        let list = c.current.handBack
        var lines = [L10n.t("cli.handBack.title")]
        if list.isEmpty { lines.append("  " + L10n.t("cli.handBack.empty.status")) }
        else {
            lines += CLIText.columns(list.keys.sorted { CLISpell.appName($0) < CLISpell.appName($1) }.map {
                [CLISpell.appName($0), list[$0]! ? L10n.t("cli.handBack.giveRow.status") : L10n.t("cli.handBack.keepRow.status")]
            }, indent: "  ")
        }
        let doc = ConfigDocument(c.current)
        let on = rules.filter { CLISettings.setting($0.setting).map { doc.value(at: $0.path) as? Bool ?? true } ?? true }
        let off = rules.filter { r in !on.contains { $0.setting == r.setting } }
        lines.append(on.isEmpty ? L10n.t("cli.handBack.noRules.status")
                     : L10n.t("cli.handBack.rules.status", ["rules": on.map { L10n.t($0.key) }.joined(separator: " · ")]))
        if !off.isEmpty { lines.append("  " + L10n.t("cli.handBack.rulesOff.status", ["settings": off.map(\.setting).joined(separator: ", ")])) }
        let runtime = c.host.runtime
        if runtime.running, let front = runtime.frontApp {
            lines.append(L10n.t(runtime.handedBack ? "cli.handBack.frontGiven.status" : "cli.handBack.frontKept.status", ["app": CLISpell.appName(front)]))
        }
        lines.append(L10n.t("cli.handBack.change.hint"))
        return CLIReply(lines: lines, data: ["apps": list, "handedBack": runtime.handedBack, "connected": runtime.controller != nil, "rules": Dictionary(uniqueKeysWithValues: rules.map { r in (r.setting, on.contains { $0.setting == r.setting }) })])
    }

    /// `hand-back set <app> give|keep|auto`: `auto` takes it off the list, so the rules decide.
    static func set(_ c: CLICall, _ draft: inout CLIDraft) throws {
        guard c.rest.count == 2 else { throw CLIProblem.usage("hand-back set") }
        let app = try CLISpell.app(c.rest[0], in: draft.configuration)
        guard let id = app.id else { throw CLIProblem("BAD_APP", subject: c.rest[0], [L10n.t("cli.handBack.global.error"), CLIHelp.usageLine("hand-back set")]) }
        guard id != Configuration.selfApp else { throw CLIProblem("BAD_APP", subject: c.rest[0], [L10n.t("cli.handBack.self.error")]) }
        let value: Bool?
        switch c.rest[1].lowercased() {
        case "give": value = true
        case "keep": value = false
        case "auto": value = nil
        default: throw CLIProblem("BAD_VALUE", subject: c.rest[1], [L10n.t("cli.handBack.value.error", ["value": c.rest[1]]), CLIHelp.usageLine("hand-back set")])
        }
        if value != nil, draft.configuration.handBack[id] == nil, draft.configuration.handBack.count >= 64 {
            throw CLIProblem("FULL", subject: app.name, [L10n.t("cli.handBack.full.error"), L10n.t("cli.handBack.full.hint")])
        }
        try draft.change { doc in doc.set(["handBack", id], value) }
    }

    /// `Global  hand back Steam: (rules) → give`.
    static let describer = CLIChanges.Describer(claims: { $0.first == "handBack" }) { changes, a, b in
        func said(_ v: Bool?) -> String {
            v.map { $0 ? L10n.t("cli.handBack.give.status") : L10n.t("cli.handBack.keep.status") } ?? L10n.t("cli.handBack.auto.status")
        }
        let ids = Set(a.handBack.keys).union(b.handBack.keys).filter { a.handBack[$0] != b.handBack[$0] }
        return ids.sorted().map { CLIChanges.scope(nil) + "  " + L10n.t("cli.handBack.change.label", ["app": CLISpell.appName($0)]) + ": " + said(a.handBack[$0]) + " → " + said(b.handBack[$0]) }
    }
}
