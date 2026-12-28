import Foundation

/// AC-COVER B3 (supplement §四 5, 9): each function's voice-coil feel and each trigger's resting effect in `dsctl`:
/// `feel`, `bind … --feel`, `try feel`, `trigger rest`, what `key` and `keys` say about them, and their change lines.
/// The rules are the page's (`ui/src/core/feels.ts`, `Configuration+Feels.swift`).

/// What only the App can do with a feel: play it on the controller.
package protocol CLIHapticTrying {
    /// Plays `sound` on the voice coils now (USB or Bluetooth); false when nothing played (no controller, the voice
    /// coils off, another Mac drives the controller).
    func playFeel(_ sound: Configuration.FeelSound) -> Bool
}

package enum CLIFeels {
    static let commands: [CLICommand] = [
        .read("try feel", "dsctl try feel <input> [--app A]", options: ["--app"]) { c in try tryFeel(c.rest, app: try c.app(), call: c) },
        .edit("feel", "dsctl feel <input> <cue|none|unset> [--gain G] [--app A] [--check]", options: ["--app", "--gain"]) { c, draft in
            try feel(c.rest, gain: c.args.values["--gain"], app: try c.app(), draft: &draft)
        },
        .edit("trigger rest", "dsctl trigger rest <l2|r2> <effect|off|unset> [--app A] [--check]", options: ["--app"]) { c, draft in
            try rest(c.rest, app: try c.app(), draft: &draft)
        },
    ]

    // MARK: Places and words

    /// Where a place's feel is written: Global's table, or the App's.
    package static func path(_ place: String, app: String?) -> [String] {
        app.map { ["haptics", "appBindings", $0, place] } ?? ["haptics", "bindings", place]
    }
    /// Where a trigger's resting effect is written: Global's, or the App's.
    package static func restPath(_ side: String, app: String?) -> [String] {
        (app.map { ["triggerEffects", "apps", $0] } ?? ["triggerEffects", "global"]) + [side]
    }
    /// A place's key in the feel tables (`base.cross`, `macro.up`, `triggers.double:circle`); nil for a system gesture.
    static func key(_ place: CLIPlace) -> String? {
        switch place {
        case .base(let slot): return "base." + slot
        case .macro(let slot): return "macro." + slot
        case .trigger(let t): return "triggers." + t.key
        case .gesture: return nil
        }
    }
    /// A place key as an input pattern is written (`hold l1 then cross`).
    static func phrase(_ key: String) -> String {
        CLIPlace.at(Configuration.placePath(key))?.place.phrase ?? key
    }
    /// The place a pattern names, as a feel can have one: not a system gesture (those sound their own feedback).
    static func place(_ trigger: Bindings.Trigger, current: Configuration) throws -> (place: CLIPlace, key: String, phrase: String) {
        let phrase = CLISpell.phrase(trigger), place = CLIPlace.of(trigger)
        guard current.input.gestures[trigger] == nil, let raw = key(place), let key = Configuration.bindingPlace(raw) else {
            throw CLIProblem("SYSTEM_GESTURE", subject: phrase, [L10n.t("cli.feel.system.error", ["input": phrase]), L10n.t("cli.feel.system.hint")])
        }
        return (place, key, phrase)
    }

    /// A feel as a reply says it: `click`, `click ×0.8`, `default ×0.5`, `none`.
    static func words(_ feel: HapticEventSetting) -> String {
        if feel.enabled == false { return L10n.t("cli.feel.none.status") }
        let gain = feel.gain.map { $0 == 1 ? "" : " ×" + CLIText.number($0) } ?? ""
        return (feel.cue ?? L10n.t("cli.feel.default.status")) + gain
    }
    /// The feel a place has in a scope, as a change line says it: its own, Global's (an App that does what Global does
    /// there), or the default (the light tap, or the action's own cue).
    static func said(_ key: String, app: String?, in c: Configuration) -> String {
        if let own = c.ownFeel(key, app: app) { return words(own) }
        if let app, let global = c.bindingFeel(key, app: app) { return L10n.t("cli.feel.global.status", ["feel": words(global)]) }
        return L10n.t("cli.feel.default.status")
    }
    /// ` · feel click ×0.8 (own)` after what a place does in `key` / `keys`; empty when nothing is chosen.
    static func note(_ place: CLIPlace?, app: String?, in c: Configuration) -> String {
        guard let place, let key = key(place) else { return "" }
        if let own = c.ownFeel(key, app: app) {
            return " · " + L10n.t("cli.feel.row.status", ["feel": words(own)]) + (app == nil ? "" : " (" + L10n.t("cli.keys.own.status") + ")")
        }
        if let app, let global = c.bindingFeel(key, app: app) {
            return " · " + L10n.t("cli.feel.row.status", ["feel": words(global)]) + " (" + L10n.t("cli.source.global.status") + ")"
        }
        return ""
    }

    /// A resting effect as a reply says it. Global's off is "not set"; an App's own off wins over Global's effect.
    static func restSaid(_ side: String, app: String?, in c: Configuration) -> String {
        if let own = c.ownResting(side, app: app) {
            return app != nil && own == "off" ? L10n.t("cli.rest.ownOff.status") : own
        }
        if app != nil { return L10n.t("cli.rest.global.status", ["effect": c.ownResting(side, app: nil) ?? "off"]) }
        return L10n.t("cli.rest.off.status")
    }
    /// What `side` rests at in `app`'s view, for `key` and `keys`: the effect and where it comes from.
    static func resting(_ side: String, app: String?, in c: Configuration) -> (effect: String, from: String?) {
        if let own = c.ownResting(side, app: app) { return (own, app == nil ? nil : L10n.t("cli.keys.own.status")) }
        if let global = c.ownResting(side, app: nil) { return (global, app == nil ? nil : L10n.t("cli.source.global.status")) }
        return ("off", nil)
    }

    // MARK: feel

    /// Only what differs from the plain default: off, a cue, a strength other than 1.
    static func trimmed(_ feel: HapticEventSetting?) -> HapticEventSetting? {
        guard let feel else { return nil }
        if feel.enabled == false { return HapticEventSetting(cue: nil, enabled: false, gain: nil) }
        let next = HapticEventSetting(cue: feel.cue, enabled: nil, gain: feel.gain == 1 ? nil : feel.gain)
        return next.cue == nil && next.gain == nil ? nil : next
    }
    static func gain(_ text: String) throws -> Double {
        let percent = text.hasSuffix("%")
        let number = Double(percent ? String(text.dropLast()) : text).map { percent ? $0 / 100 : $0 }
        let range = HapticLimits.eventGain
        guard let number, range.contains(number) else {
            throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.feel.gain.error", ["value": text, "min": CLIText.number(range.lowerBound), "max": CLIText.number(range.upperBound)])])
        }
        return (number * 100).rounded() / 100
    }
    /// A few cues to start from: the user's own, then the plain built-in ones.
    static func someCues(_ c: Configuration) -> String {
        let own = c.haptics.cues.keys.sorted(), plain = ["click", "tick", "toggle-on", "toggle-off", "dismiss", "summon", "haptic-nudge"]
        let list = (own + plain.filter(c.haptics.cueNames.contains)).prefix(10)
        return L10n.t("cli.feel.cues.hint", ["list": list.joined(separator: " · "), "count": c.haptics.cueNames.count])
    }
    static func checkCue(_ cue: String, in c: Configuration) throws {
        let cues = c.haptics.cueNames
        guard !cues.contains(cue) else { return }
        if ConfigNames.shipped.cues.contains(cue) {
            throw CLIProblem("BAD_VALUE", subject: cue, [L10n.t("cli.feel.triggerCue.error", ["cue": cue]), someCues(c)])
        }
        var lines = [L10n.t("cli.feel.noCue.error", ["cue": cue])]
        if let near = CLISpell.nearest(cue, in: cues + ["none", "unset"]) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(someCues(c))
        throw CLIProblem("NO_CUE", subject: cue, lines)
    }

    /// `feel <input> <cue|none|unset> [--gain G] [--app A]`, or `feel <input> --gain G` to change only the strength.
    package static func feel(_ words: [String], gain: String?, app: CLISpell.App, draft: inout CLIDraft) throws {
        guard !words.isEmpty else { throw CLIProblem.usage("feel") }
        var input = words, value: String?
        if (try? CLISpell.gesture(words)) != nil {
            guard gain != nil else { throw CLIProblem("USAGE", subject: "feel", [L10n.t("cli.feel.noValue.error"), CLIHelp.usageLine("feel")]) }
        } else {
            if words.count == 1 { _ = try CLISpell.gesture(words) }
            value = input.removeLast()
        }
        try set(try CLISpell.gesture(input), value: value, gain: gain, app: app, draft: &draft)
    }

    /// Sets the feel at a pattern's place: a cue (with a strength), `none` (silent), `unset` (the default again), or
    /// with `value` nil only the strength.
    package static func set(_ trigger: Bindings.Trigger, value: String?, gain: String?, app: CLISpell.App, draft: inout CLIDraft) throws {
        let current = draft.configuration, scope = app.isGlobal ? "Global" : app.name, option = app.isGlobal ? "" : " " + app.option
        let (place, key, phrase) = try Self.place(trigger, current: current)
        if let value, value != "none", value != "unset" { try checkCue(value, in: current) }
        if let value, gain != nil, value == "none" || value == "unset" {
            throw CLIProblem("USAGE", subject: "--gain", [L10n.t("cli.feel.gainWith.error", ["value": value]), CLIHelp.usageLine("feel")])
        }
        let level = try gain.map(Self.gain)
        guard place.action(in: current.effective(for: app.id)) != nil else {
            throw CLIProblem("NOTHING_BOUND", subject: phrase, [L10n.t("cli.feel.nothing.error", ["app": scope, "input": phrase]),
                                                                L10n.t("cli.feel.bindFirst.hint", ["command": "dsctl bind " + phrase + " <action> --feel <cue>" + option])])
        }
        let old = current.ownFeel(key, app: app.id)
        var row: HapticEventSetting?
        switch value {
        case "none"?: row = HapticEventSetting(cue: nil, enabled: false, gain: nil)
        case "unset"?: row = nil
        case let cue?: row = HapticEventSetting(cue: cue, enabled: nil, gain: level ?? (old?.enabled == false ? nil : old?.gain))
        case nil:
            guard old?.enabled != false else {
                throw CLIProblem("BAD_VALUE", subject: phrase, [L10n.t("cli.feel.silentGain.error", ["input": phrase]),
                                                                L10n.t("cli.feel.silentGain.hint", ["command": "dsctl feel " + phrase + " <cue> --gain " + gain! + option])])
            }
            row = HapticEventSetting(cue: old?.cue, enabled: nil, gain: level)
        }
        row = trimmed(row)
        guard row != old else {
            throw CLIProblem("UNCHANGED", subject: phrase, [L10n.t("cli.unchanged.status"),
                                                            "  " + scope + "  " + L10n.t("cli.feel.line.status", ["input": phrase, "feel": said(key, app: app.id, in: current)])])
        }
        try draft.change { doc in doc.set(path(key, app: app.id), row.map(HapticCueJSON.event)) }
    }

    // MARK: try feel

    /// `try feel <input> [--app A]`: plays what the place sounds when its function fires, as it is set now.
    static func tryFeel(_ words: [String], app: CLISpell.App, call: CLICall) throws -> CLIReply {
        guard !words.isEmpty else { throw CLIProblem.usage("try feel") }
        let current = call.current, scope = app.isGlobal ? "Global" : app.name
        let (place, key, phrase) = try Self.place(try CLISpell.gesture(words), current: current)
        let action = current.effective(for: app.id).action(atPlace: key)
        let row = current.bindingFeel(key, app: app.id)
        let defaultOff = current.haptics.events[Configuration.defaultFeelEvent]?.enabled == false
        let values: [String: Any] = ["app": scope, "input": phrase]
        let silent: String?
        switch current.feelSound(key, action: action, app: app.id) {
        case nil where row?.enabled == false: silent = L10n.t("cli.feel.try.none.status", values)
        case nil where action == nil || action == Configuration.Action.none: silent = L10n.t("cli.feel.try.nothing.status", values)
        case nil: silent = L10n.t("cli.feel.try.ownCue.status", values.merging(["does": CLIKeys.describe(place.action(in: current.effective(for: app.id)), in: current.effective(for: app.id))]) { $1 })
        case .event? where defaultOff: silent = L10n.t("cli.feel.try.defaultOff.status", values)
        default: silent = nil
        }
        if let silent { return CLIReply(lines: [silent], data: ["input": phrase, "app": app.id ?? "global", "played": false]) }
        let sound = current.feelSound(key, action: action, app: app.id)!
        let player = try call.service(CLIHapticTrying.self, for: L10n.t("cli.feel.try.label"))
        guard player.playFeel(sound) else {
            throw CLIProblem("NOT_PLAYED", subject: phrase, [L10n.t("cli.feel.try.notPlayed.error"), L10n.t("cli.feel.try.notPlayed.hint")])
        }
        let feel: String
        switch sound {
        case .event: feel = L10n.t("cli.feel.try.default.status", ["cue": current.defaultFeelCue])
        case .cue(let cue, let gain): feel = cue + (gain == 1 ? "" : " ×" + CLIText.number(gain))
                + (current.ownFeel(key, app: app.id) == nil && app.id != nil ? " (" + L10n.t("cli.source.global.status") + ")" : "")
        }
        return CLIReply(lines: [L10n.t("cli.feel.try.played.status", values.merging(["feel": feel]) { $1 }),
                                L10n.t("cli.feel.try.next.hint", ["command": "dsctl feel " + phrase + " <cue>" + (app.isGlobal ? "" : " " + app.option)])],
                        data: ["input": phrase, "app": app.id ?? "global", "played": true, "feel": feel])
    }

    // MARK: trigger rest

    /// `trigger rest <l2|r2> <effect|off|unset> [--app A]`: what the trigger rests at between uses. Global's `off` and
    /// `unset` both leave it unset; an App's `off` is its own (ahead of Global's), its `unset` follows Global again.
    static func rest(_ words: [String], app: CLISpell.App, draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("trigger rest") }
        let side = words[0].lowercased(), value = words[1], c = draft.configuration, scope = app.isGlobal ? "Global" : app.name
        guard ["l2", "r2"].contains(side) else {
            throw CLIProblem("BAD_INPUT", subject: words[0], [L10n.t("cli.rest.side.error", ["input": words[0]]), CLIHelp.usageLine("trigger rest")])
        }
        guard value == "off" || value == "unset" || c.triggerEffects.knows(value) else {
            let names = ["off", "unset"] + ConfigNames.shipped.triggerPresets + c.triggerEffects.library.keys.sorted()
            var lines = [L10n.t("cli.rest.noEffect.error", ["effect": value])]
            if let near = CLISpell.nearest(value, in: names) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(L10n.t("cli.rest.effects.hint", ["list": names.joined(separator: " · ")]))
            throw CLIProblem("NO_EFFECT", subject: value, lines)
        }
        let new: String? = value == "unset" || (app.isGlobal && value == "off") ? nil : value
        guard new != c.ownResting(side, app: app.id) else {
            throw CLIProblem("UNCHANGED", subject: side, [L10n.t("cli.unchanged.status"),
                                                          "  " + scope + "  " + L10n.t("cli.rest.line.status", ["side": side.uppercased(), "effect": restSaid(side, app: app.id, in: c)])])
        }
        let path = restPath(side, app: app.id), table = Array(path.dropLast())
        try draft.change { doc in
            doc.set(path, new)
            // An App with neither side left drops out of the trigger page's list; Global with none is not written.
            if (doc.value(at: table) as? [String: Any])?.isEmpty == true { doc.set(table, nil) }
        }
        // Global's effect does not reach the Apps that rest at their own.
        if app.isGlobal {
            let own = draft.configuration.triggerEffects.apps.filter { (side == "l2" ? $0.value.l2 : $0.value.r2) != nil }.keys.sorted()
            if !own.isEmpty {
                draft.notes.append(L10n.t("cli.rest.ownApps.status", ["side": side.uppercased(), "apps": own.map(CLISpell.appName).joined(separator: " · ")]))
            }
        }
    }

    // MARK: What a write says

    /// The notes for feels that went with their function in one write; a feel chosen again before the write ends
    /// (`bind … --feel`) is not one.
    static func notes(_ cleared: [Configuration.FeelCleared], in c: Configuration) -> [String] {
        var seen = Set<String>(), out: [String] = [], profiles: [String: Int] = [:], changed = false
        for item in cleared.reversed() where seen.insert((item.app ?? "") + "\u{1}" + item.place).inserted {
            guard c.ownFeel(item.place, app: item.app) == nil else { continue }
            let values: [String: Any] = ["app": CLIChanges.scope(item.app), "input": phrase(item.place)]
            switch item.why {
            case .changed: out.append(L10n.t("cli.feel.went.changed.status", values)); changed = true
            case .removed: out.append(L10n.t("cli.feel.went.removed.status", values))
            case .backToGlobal: out.append(L10n.t("cli.feel.went.global.status", values))
            case .profileRemoved: profiles[item.app ?? "", default: 0] += 1
            }
        }
        out.reverse()
        for (app, count) in profiles.sorted(by: { $0.key < $1.key }) {
            out.append(L10n.t("cli.feel.went.profile.status", ["app": CLISpell.appName(app), "count": count]))
        }
        if changed { out.append(L10n.t("cli.feel.went.hint", ["command": "dsctl feel <input> <cue>"])) }
        return out
    }

    /// The notes for resting effects that went with the last function on their trigger; one set again before the write
    /// ends is not one.
    static func notes(_ cleared: [Configuration.RestCleared], in c: Configuration) -> [String] {
        cleared.filter { c.ownResting($0.side, app: $0.app) == nil }.map {
            L10n.t("cli.rest.went.status", ["app": CLIChanges.scope($0.app), "side": $0.side.uppercased()])
        }
    }

    /// The change lines of feels and resting effects: `Google Chrome  double circle feel: Global's (click) → none`.
    package static let describer = CLIChanges.Describer(claims: { path in
        guard path.count >= 2 else { return false }
        return (path[0] == "haptics" && ["bindings", "appBindings"].contains(path[1])) || (path[0] == "triggerEffects" && ["global", "apps"].contains(path[1]))
    }, lines: { changes, a, b in
        var feels: [(app: String?, key: String)] = [], sides: [(app: String?, side: String)] = []
        func add<T>(_ list: inout [T], _ item: T, same: (T) -> Bool) { if !list.contains(where: same) { list.append(item) } }
        for (_, path, _) in changes {
            switch (path[0], path[1]) {
            case ("haptics", "bindings") where path.count >= 3: add(&feels, (nil, path[2])) { $0.app == nil && $0.key == path[2] }
            case ("haptics", "appBindings") where path.count >= 4: add(&feels, (path[2], path[3])) { $0.app == path[2] && $0.key == path[3] }
            case ("triggerEffects", "global") where path.count >= 3: add(&sides, (nil, path[2])) { $0.app == nil && $0.side == path[2] }
            case ("triggerEffects", "apps") where path.count >= 4: add(&sides, (path[2], path[3])) { $0.app == path[2] && $0.side == path[3] }
            default: break
            }
        }
        var out: [String] = []
        for (app, key) in feels {
            let before = said(key, app: app, in: a), after = said(key, app: app, in: b)
            if before != after { out.append(CLIChanges.scope(app) + "  " + L10n.t("cli.feel.change.status", ["input": phrase(key), "before": before, "after": after])) }
        }
        for (app, side) in sides {
            let before = restSaid(side, app: app, in: a), after = restSaid(side, app: app, in: b)
            if before != after { out.append(CLIChanges.scope(app) + "  " + L10n.t("cli.rest.change.status", ["side": side.uppercased(), "before": before, "after": after])) }
        }
        return out
    })
}
