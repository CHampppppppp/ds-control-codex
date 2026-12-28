import Foundation

/// Issue 32: an app's own settings (its Profile) turned off and on again without deleting them, as a reminder is. While
/// off, Global applies in that app; the Profile keeps everything and can still be edited.
package enum CLIProfile {
    static let commands: [CLICommand] = [
        .edit("profile on", "dsctl profile on <app> [--check]", most: 1) { c, draft in try turn(c, on: true, &draft) },
        .edit("profile off", "dsctl profile off <app> [--check]", most: 1) { c, draft in try turn(c, on: false, &draft) },
    ]

    static func turn(_ c: CLICall, on: Bool, _ draft: inout CLIDraft) throws {
        let command = on ? "profile on" : "profile off"
        guard let word = c.rest.first else { throw CLIProblem.usage(command) }
        let app = try CLISpell.app(word, in: draft.configuration)
        guard let id = app.id, id != Configuration.selfApp else {
            throw CLIProblem("BAD_APP", subject: word, [L10n.t("cli.profile.always.error", ["app": app.name]), CLIHelp.usageLine(command)])
        }
        guard let own = draft.configuration.apps[id] else {
            throw CLIProblem("NO_PROFILE", subject: app.name, [L10n.t("cli.keys.noProfile.status", ["app": app.name])])
        }
        guard own.enabled != on else { throw CLIProblem("UNCHANGED", subject: app.name, [L10n.t("cli.unchanged.status")]) }
        try draft.change { doc in doc.set(["apps", id, "enabled"], on ? nil : false) }
    }

    /// Said wherever the Profile of an app that is off is shown or changed.
    static func offNote(_ app: CLISpell.App) -> String {
        L10n.t("cli.profile.off.status", ["command": "dsctl profile on " + CLISpell.quoted(app.name)])
    }

    /// A write to a Profile that is off says that nothing of it applies yet.
    static func notes(_ diff: [ConfigChange], in c: Configuration) -> [String] {
        Set(diff.filter { $0.path.count > 2 && $0.path[0] == "apps" && $0.path[2] != "enabled" }.map { $0.path[1] })
            .filter { c.profileOff($0) }.sorted().map { offNote(CLISpell.App(id: $0, name: CLISpell.appName($0))) }
    }

    /// `Google Chrome  own settings: on → off`.
    static let describer = CLIChanges.Describer(claims: { $0 == ["enabled"] }) { changes, a, b in
        func said(_ c: Configuration, _ id: String) -> String { c.profileOff(id) ? "off" : "on" }
        return changes.compactMap(\.app).filter { a.apps[$0] != nil && b.apps[$0] != nil }.sorted()
            .map { CLIChanges.scope($0) + "  " + L10n.t("cli.profile.change.label") + ": " + said(a, $0) + " → " + said(b, $0) }
    }
}
