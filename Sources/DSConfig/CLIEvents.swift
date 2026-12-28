import Foundation

/// AC-COVER B4: the event table in `dsctl` — what each of DS Control's events plays on the voice coils (another cue,
/// off, a strength), and `try event`, which plays it before it is saved. `binding-fired` is the feel every function
/// without its own plays (`dsctl feel` gives one its own).
package enum CLIEvents {
    static let commands: [CLICommand] = [
        .read("events", "dsctl events [word] [--page N]", options: ["--page"]) { c in events(c.text, page: c.args.page, in: c.current) },
        .read("event", "dsctl event <event>", most: 1) { c in try event(c.rest.first, in: c.current) },
        .read("try event", "dsctl try event <event> [<cue>] [--gain G]", options: ["--gain"], most: 2) { c in try tryEvent(c) },
        .edit("event set", "dsctl event set <event> <cue|on|off|unset> [--gain G] [--check]", options: ["--gain"], most: 2) { c, draft in
            try set(c.rest, gain: c.args.values["--gain"], draft: &draft)
        },
    ]

    /// What an event plays now: its cue, its strength, whether it is off.
    struct Row: Equatable {
        var cue: String, gain: Double, off: Bool, changed: Bool
    }
    static func row(_ event: String, in c: Configuration) -> Row {
        let setting = c.haptics.events[event]
        return Row(cue: setting?.cue ?? ConfigNames.shipped.events[event] ?? "-", gain: setting?.gain ?? 1, off: setting?.enabled == false,
                   changed: setting.map { $0 != HapticEventSetting() } ?? false)
    }
    /// `click ×0.8`, `click (off)`.
    static func words(_ row: Row) -> String {
        row.cue + (row.gain == 1 ? "" : " ×" + CLIText.number(row.gain)) + (row.off ? " " + L10n.t("cli.event.off.status") : "")
    }

    static func find(_ name: String?, command: String, in c: Configuration) throws -> String {
        guard let name, !name.isEmpty else { throw CLIProblem.usage(command) }
        guard ConfigNames.shipped.events[name] != nil else {
            var lines = [L10n.t("cli.event.none.error", ["event": name])]
            if let near = CLISpell.nearest(name, in: ConfigNames.shipped.events.keys.sorted()) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(L10n.t("cli.event.list.hint"))
            throw CLIProblem("NO_EVENT", subject: name, lines)
        }
        return name
    }

    // MARK: Reads

    static func events(_ word: String, page: Int?, in c: Configuration) -> CLIReply {
        let all = ConfigNames.shipped.events.keys.sorted()
        let found = all.filter { CLILists.matches(word, [$0, row($0, in: c).cue]) }
        let command = "dsctl events" + (word.isEmpty ? "" : " " + CLISpell.quoted(word))
        let (slice, more) = CLIText.page(found, page: page, command: command)
        let rows = slice.map { event -> [String] in
            let r = row(event, in: c)
            var tags: [String] = []
            if r.changed { tags.append(L10n.t("cli.event.changed.status")) }
            if Configuration.Haptics.alwaysOn.contains(event) { tags.append(L10n.t("cli.event.alwaysOn.status")) }
            if event == Configuration.defaultFeelEvent { tags.append(L10n.t("cli.event.defaultFeel.status")) }
            return [event, words(r), tags.joined(separator: " · ")]
        }
        let changed = all.filter { row($0, in: c).changed }.count
        var lines = [L10n.t("cli.events.title.status", ["count": all.count, "changed": changed]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines += CLILists.footer(found.count, shown: slice.count, word: word, command: "dsctl events", page: page, footer: more)
        lines.append(L10n.t("cli.events.use.hint"))
        return CLIReply(lines: lines, data: ["events": slice.map { e -> [String: Any] in
            let r = row(e, in: c)
            return ["event": e, "cue": r.cue, "gain": r.gain, "off": r.off]
        }, "count": found.count])
    }

    static func event(_ name: String?, in c: Configuration) throws -> CLIReply {
        guard name != nil else { throw CLIProblem("USAGE", subject: "event", [L10n.t("cli.event.which.error"), CLIHelp.usageLine("event"), L10n.t("cli.event.list.hint")]) }
        let event = try find(name, command: "event", in: c)
        let r = row(event, in: c), shipped = ConfigNames.shipped.events[event] ?? "-"
        var lines = [L10n.t("cli.event.line.status", ["event": event, "plays": words(r)])]
        if r.cue != shipped || r.gain != 1 || r.off { lines.append("  " + L10n.t("cli.event.shipped.status", ["cue": shipped])) }
        if Configuration.Haptics.alwaysOn.contains(event) { lines.append("  " + L10n.t("cli.event.alwaysOnLine.status")) }
        if event == Configuration.defaultFeelEvent { lines.append("  " + L10n.t("cli.event.defaultFeelLine.status")) }
        lines.append(L10n.t("cli.event.change.hint", ["event": event]))
        lines.append(L10n.t("cli.cue.try.hint", ["command": "dsctl try event " + event]))
        return CLIReply(lines: lines, data: ["event": event, "cue": r.cue, "gain": r.gain, "off": r.off, "shipped": shipped])
    }

    // MARK: event set

    static func set(_ words: [String], gain: String?, draft: inout CLIDraft) throws {
        let c = draft.configuration
        let event = try find(words.first, command: "event set", in: c)
        guard words.count == 2 || gain != nil else {
            throw CLIProblem("USAGE", subject: "event set", [L10n.t("cli.event.setWhat.error"), CLIHelp.usageLine("event set")])
        }
        let old = c.haptics.events[event] ?? HapticEventSetting()
        var row = old
        if words.count == 2 {
            let value = words[1]
            switch value.lowercased() {
            case "on": row.enabled = nil
            case "off":
                guard !Configuration.Haptics.alwaysOn.contains(event) else {
                    throw CLIProblem("ALWAYS_ON", subject: event, [L10n.t("cli.event.alwaysOn.error", ["event": event]), L10n.t("cli.event.alwaysOn.hint", ["event": event])])
                }
                row.enabled = false
            case "unset": row = HapticEventSetting()
            default:
                try CLIFeels.checkCue(value, in: c)
                row.cue = value == ConfigNames.shipped.events[event] ? nil : value
                if row.enabled == false { row.enabled = nil; draft.notes.append(L10n.t("cli.event.nowOn.status", ["event": event])) }
            }
        }
        if let gain {
            let g = try CLIFeels.gain(gain)
            row.gain = g == 1 ? nil : g
        }
        if row.enabled == true { row.enabled = nil }
        guard row != old else {
            throw CLIProblem("UNCHANGED", subject: event, [L10n.t("cli.unchanged.status"), "  " + L10n.t("cli.event.line.status", ["event": event, "plays": self.words(self.row(event, in: c))])])
        }
        try draft.change { doc in
            doc.set(["haptics", "events", event], row == HapticEventSetting() ? nil : HapticCueJSON.event(row))
            if (doc.value(at: ["haptics", "events"]) as? [String: Any])?.isEmpty == true { doc.set(["haptics", "events"], nil) }
        }
    }

    // MARK: try event

    static func tryEvent(_ call: CLICall) throws -> CLIReply {
        let words = call.rest
        let event = try find(words.first, command: "try event", in: call.current)
        var draft = CLIDraft(call.current)
        if words.count == 2 { try set(words, gain: nil, draft: &draft) }
        let r = row(event, in: draft.configuration)
        let gain = try call.args.values["--gain"].map(CLIFeels.gain) ?? r.gain
        let player = try call.service(CLICueTrying.self, for: L10n.t("cli.cue.try.label"))
        guard player.playCue(r.cue, gain: gain, haptics: draft.configuration.haptics) else {
            throw CLIProblem("NOT_PLAYED", subject: event, [L10n.t("cli.feel.try.notPlayed.error"), L10n.t("cli.feel.try.notPlayed.hint")])
        }
        var lines = [L10n.t("cli.event.try.played.status", ["event": event, "plays": r.cue + (gain == 1 ? "" : " ×" + CLIText.number(gain))])]
        if r.off { lines.append("  " + L10n.t("cli.event.tryOff.status")) }
        if words.count == 2 {
            var save = "dsctl event set " + event + " " + CLISpell.quoted(words[1])
            if let g = call.args.values["--gain"] { save += " --gain " + g }
            lines.append(L10n.t("cli.haptic.notSaved.status", ["command": save]))
        } else {
            lines.append(L10n.t("cli.event.change.hint", ["event": event]))
        }
        return CLIReply(lines: lines, data: ["event": event, "cue": r.cue, "gain": gain, "played": true, "saved": false])
    }

    // MARK: What a write says

    /// `event toggle-on: toggle-on → click ×0.8`.
    package static let describer = CLIChanges.Describer(claims: { path in
        path.count >= 2 && path[0] == "haptics" && path[1] == "events"
    }, lines: { changes, a, b in
        let events = Set(changes.compactMap { $0.path.count >= 3 ? $0.path[2] : nil })
        let all = events.isEmpty ? Set(a.haptics.events.keys).union(b.haptics.events.keys) : events
        return all.sorted().compactMap { event in
            let x = words(row(event, in: a)), y = words(row(event, in: b))
            // Storing the default the short way (cue nil, gain nil) is not a change anyone hears.
            guard x != y else { return nil }
            return L10n.t("cli.event.changedLine.status", ["event": event, "before": x, "after": y])
        }
    })
}
