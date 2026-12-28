import Foundation

/// AC-TEXT: what a change did, one line per thing, in the words a command uses: `Google Chrome  l2: (free) →
/// 上一个标签页 (cmd+shift+[)`. Read from the difference of the two file contents, so every write, undo and
/// history line is described the same way, whoever made it.
package enum CLIChanges {
    /// Words for the changes of one kind of thing (a feel, a cue's curve) that a line per path would not say well.
    /// Each claims the paths it describes (below `apps.<id>` for an app's); what no describer claims is said path by
    /// path below. AC-COVER B0: each area adds its own.
    package struct Describer {
        /// Whether it describes this path (an app's: below `apps.<id>`).
        package let claims: (_ path: [String]) -> Bool
        /// Its lines for all the changes it claimed at once.
        package let lines: (_ changes: [(app: String?, path: [String], change: ConfigChange)], _ a: Configuration, _ b: Configuration) -> [String]
        package init(claims: @escaping ([String]) -> Bool,
                     lines: @escaping ([(app: String?, path: [String], change: ConfigChange)], Configuration, Configuration) -> [String]) {
            self.claims = claims; self.lines = lines
        }
    }
    package static let describers: [Describer] = [CLIVoiceKeys.describer, CLIFeels.describer, CLICues.describer, CLIEvents.describer, CLITriggerEffects.describer, CLIAlarms.describer, CLILight.describer, CLIWheels.describer, CLIHandBack.describer, CLIProfile.describer, CLITheme.describer, CLIFilter.describer]

    package static func lines(from a: Configuration, to b: Configuration) -> [String] {
        var diff = ConfigTransaction.diff(a.fileObject, b.fileObject)
        var claimed: [[(app: String?, path: [String], change: ConfigChange)]] = describers.map { _ in [] }
        diff.removeAll { change in
            var path = change.path, app: String? = nil
            if path.first == "apps", path.count > 2 { app = path[1]; path = Array(path.dropFirst(2)) }
            guard let index = describers.firstIndex(where: { $0.claims(path) }) else { return false }
            claimed[index].append((app, path, change)); return true
        }
        var out: [String] = []
        // Profiles made or removed whole.
        let made = Set(b.apps.keys).subtracting(a.apps.keys).sorted(), gone = Set(a.apps.keys).subtracting(b.apps.keys).sorted()
        for id in made { out.append(L10n.t("cli.change.profileMade.status", ["app": CLISpell.appName(id)])) }
        for id in gone { out.append(L10n.t("cli.change.profileRemoved.status", ["app": CLISpell.appName(id)])) }
        // User macros: made, removed, renamed (one gone and one made with the same content).
        let before = Set(CLISpell.userMacros(a)), after = Set(CLISpell.userMacros(b))
        var removed = before.subtracting(after), added = after.subtracting(before)
        for old in removed.sorted() {
            let content = ConfigDocument(a).value(at: ["macros", "user:" + old]).map(CanonicalJSON.encode)
            if let new = added.sorted().first(where: { ConfigDocument(b).value(at: ["macros", "user:" + $0]).map(CanonicalJSON.encode) == content }) {
                out.append(L10n.t("cli.change.macroRenamed.status", ["old": old, "new": new])); removed.remove(old); added.remove(new)
            }
        }
        for name in added.sorted() { out.append(L10n.t("cli.change.macroMade.status", ["name": name, "does": CLIKeys.macroSummary("user:" + name, in: b)])) }
        for name in removed.sorted() { out.append(L10n.t("cli.change.macroRemoved.status", ["name": name])) }
        let changedMacros = Set(CLISpell.userMacros(a)).intersection(CLISpell.userMacros(b)).filter {
            ConfigDocument(a).value(at: ["macros", "user:" + $0]).map(CanonicalJSON.encode) != ConfigDocument(b).value(at: ["macros", "user:" + $0]).map(CanonicalJSON.encode)
        }
        for name in changedMacros.sorted() {
            out.append(L10n.t("cli.change.macroChanged.status", ["name": name, "before": CLIKeys.macroSummary("user:" + name, in: a), "after": CLIKeys.macroSummary("user:" + name, in: b)]))
        }
        var seen = Set(out)
        for change in diff {
            var path = change.path
            guard let first = path.first, !["macros", "editedAt", "trash"].contains(first) else { continue }
            var app: String? = nil
            if first == "apps", path.count >= 2 {
                app = path[1]
                if gone.contains(path[1]) || path.count == 2 { continue }
                path = Array(path.dropFirst(2))
            }
            guard let line = describe(path: path, app: app, change: change, a, b) else { continue }
            if seen.insert(line).inserted { out.append(line) }
        }
        for (describer, changes) in zip(describers, claimed) where !changes.isEmpty {
            for line in describer.lines(changes, a, b) where seen.insert(line).inserted { out.append(line) }
        }
        return out
    }

    static func scope(_ app: String?) -> String { app.map(CLISpell.appName) ?? "Global" }

    /// One line for a change; nil when a place reads the same before and after (AC-COVER B7: the first `bind` of a
    /// gesture writes every built-in gesture into the file, as it was).
    static func describe(path: [String], app: String?, change: ConfigChange, _ a: Configuration, _ b: Configuration) -> String? {
        let scope = Self.scope(app)
        if let (place, _) = CLIPlace.at(path) {
            func said(_ c: Configuration) -> String {
                let effective = c.effective(for: app)
                let text = CLIKeys.describe(place.action(in: effective), in: effective)
                guard let app, place.action(in: effective) != nil else { return text }
                let own = c.apps[app].map { place.action(in: $0) != place.action(in: c.appStart(app)) } ?? false
                return own ? text : text + " (" + L10n.t("cli.source.global.status") + ")"
            }
            let before = said(a), after = said(b)
            return before == after ? nil : scope + "  " + place.phrase + ": " + before + " → " + after
        }
        if let s = CLISettings.setting(at: path) {
            let x = ConfigDocument(a.effective(for: app)).value(at: s.path), y = ConfigDocument(b.effective(for: app)).value(at: s.path)
            let fromGlobal = app != nil && change.before == nil ? " (" + L10n.t("cli.source.global.status") + ")" : ""
            let backToGlobal = app != nil && change.after == nil ? " (" + L10n.t("cli.source.global.status") + ")" : ""
            return scope + "  " + s.name + ": " + CLISettings.show(x, s, in: a.effective(for: app)) + fromGlobal + " → " + CLISettings.show(y, s, in: b.effective(for: app)) + backToGlobal
        }
        func value(_ v: Any?) -> String {
            guard let v else { return "-" }
            let text = v as? String ?? CanonicalJSON.encode(v)
            return text.count > 60 ? String(text.prefix(57)) + "…" : text
        }
        return scope + "  " + path.joined(separator: ".") + ": " + value(change.before) + " → " + value(change.after)
    }
}
