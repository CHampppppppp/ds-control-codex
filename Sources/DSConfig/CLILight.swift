import Foundation

/// AC-COVER B6: what only the App can do with the light bar: show a look on the controller now.
package protocol CLILightTrying {
    /// Shows `look` (its colour, effect and player pattern set) on the light bar for `seconds`, over the real state;
    /// false when nothing showed (no controller, another Mac drives it).
    func tryLight(_ look: LightLook, seconds: Double) -> Bool
}

/// AC-COVER B6 (coverage.md §二 1): the light bar (`light`). Each state (`normal`, `listening`, `agent-done` …) has a
/// look: a colour, an effect and the numbers that effect uses, how long a notice shows, and a pattern on the player
/// lights. Of the states that are on, the first in order gives the colour, the first the effect and the first the
/// player pattern (`inherit`: the next state's). One spelling for each part (`colour red`, `period 4s`, `min 20%`,
/// `player 00100`); replies print the same spellings. What the whole bar shares are settings (`dsctl settings light`).
package enum CLILight {
    static let commands: [CLICommand] = [
        .read("light", "dsctl light [<state>] [--app A]", options: ["--app"], most: 1) { c in
            c.rest.isEmpty ? try overview(c) : try show(c)
        },
        .read("light apps", "dsctl light apps", most: 0) { c in apps(c.current) },
        .edit("light set", "dsctl light set <state> <part> <value> [<part> <value>…] | <state> default [--app A] [--check]", options: ["--app"]) { c, draft in
            try set(c.rest, app: try c.app(), &draft)
        },
        .edit("light change", "dsctl light change <state> slower|faster|dimmer|brighter [--check]", most: 2) { c, draft in try change(c.rest, &draft) },
        .edit("light order", "dsctl light order <state> above|below <state> | <state> first|last | default [--check]", most: 3) { c, draft in
            try order(c.rest, &draft)
        },
        .edit("light agent", "dsctl light agent done|approval|error <state>|default [--check]", most: 2) { c, draft in try agent(c.rest, &draft) },
        .read("try light", "dsctl try light <state> [--for 5s] [set <part> <value>… | change <word>]", options: ["--for"]) { c in try tryLight(c) },
    ]

    /// What `light set` changes, in the order a look is shown.
    static let parts = ["colour", "effect", "period", "min", "max", "curve", "duty", "duration", "player"]
    static let changeWords = ["slower", "faster", "dimmer", "brighter"]

    /// The colours a look may be written with: the light page's swatches, then six more. Any other is `#rrggbb`.
    package static let colours: [(name: String, hex: String)] = [
        ("red", "#ff0000"), ("orange", "#ff7300"), ("yellow", "#ffff00"), ("green", "#00ff00"), ("cyan", "#00ffff"),
        ("blue", "#004dff"), ("violet", "#8c00ff"), ("magenta", "#ff00ff"), ("white", "#ffffff"),
        ("pink", "#ff4da6"), ("amber", "#ffb000"), ("lime", "#9dff00"), ("teal", "#00ffb3"), ("sky", "#00a2ff"), ("warm-white", "#ffd9a0"),
    ]

    // MARK: States and looks

    static var names: [String] { ConfigNames.shipped.lightPriority }
    /// What DS Control's window calls a state.
    static func label(_ name: String) -> String { L10n.using(L10n.appLanguage) { LightNames.label(name) } }
    static func shipped(_ name: String) -> LightLook { ConfigNames.shipped.lightStates[name]?.look ?? .init() }
    static func timed(_ name: String) -> Bool { ConfigNames.shipped.lightStates[name]?.timed ?? false }
    /// The look kept for a state (the user's or the shipped one): what `light set` changes.
    static func stored(_ name: String, in c: Configuration) -> LightLook { c.light.states[name] ?? shipped(name) }
    /// The Agent notice a state is (`agent-done` → `.done`).
    static func kind(_ name: String) -> AgentKind? { AgentKind.allCases.first { $0.event == name } }

    static func state(_ word: String?, command: String) throws -> String {
        guard let word, !word.isEmpty else { throw CLIProblem.usage(command) }
        if ConfigNames.shipped.lightStates[word.lowercased()] != nil { return word.lowercased() }
        if let named = names.first(where: { label($0) == word }) { return named }
        var lines = [L10n.t("cli.light.none.error", ["state": word])]
        if let near = CLISpell.nearest(word, in: names) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.light.states.hint", ["list": names.joined(separator: " · ")]))
        throw CLIProblem("NO_STATE", subject: word, lines)
    }

    /// Two looks the file stores the same (colours by their hex, as the file has them).
    static func same(_ a: LightLook, _ b: LightLook) -> Bool {
        CanonicalJSON.encode(LightNames.json(a)) == CanonicalJSON.encode(LightNames.json(b))
    }

    // MARK: Spellings

    static func percent(_ v: Double) -> String { CLIText.number((v * 100 * 100).rounded() / 100) + "%" }
    static func seconds(_ v: Double) -> String { CLIText.number(v) + "s" }
    /// A colour as a command takes it: its name when it has one, else `#rrggbb`.
    package static func colourWord(_ c: LightRGB?) -> String {
        guard let c else { return "inherit" }
        let hex = LightNames.hex(c)
        return colours.first { $0.hex == hex }?.name ?? hex
    }
    static func colour(_ text: String, inherit: Bool = true) throws -> LightRGB? {
        let t = text.lowercased()
        if inherit, t == "inherit" { return nil }
        if let named = colours.first(where: { $0.name == t }) { return LightNames.rgb(named.hex) }
        if t.range(of: "^#[0-9a-f]{6}$", options: .regularExpression) != nil { return LightNames.rgb(t) }
        var lines = [L10n.t("cli.light.colour.error", ["value": text])]
        if let near = CLISpell.nearest(t, in: colours.map(\.name)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.light.colours.hint", ["list": colours.map(\.name).joined(separator: " ") + (inherit ? " inherit" : "")]))
        throw CLIProblem("BAD_VALUE", subject: text, lines)
    }
    static func bad(_ part: String, _ text: String, takes: String) -> CLIProblem {
        CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.light.value.error", ["part": part, "value": text]),
                                                L10n.t("cli.light.takes.hint", ["part": part, "values": takes])])
    }
    /// `4`, `4s`, `400ms`.
    static func time(_ text: String, _ part: String, _ range: ClosedRange<Double>) throws -> Double {
        let t = text.lowercased()
        let v = t.hasSuffix("ms") ? Double(t.dropLast(2)).map { $0 / 1000 } : Double(t.hasSuffix("s") ? String(t.dropLast()) : t)
        guard let v, v.isFinite, range.contains(v) else { throw bad(part, text, takes: seconds(range.lowerBound) + "–" + seconds(range.upperBound)) }
        return (v * 1000).rounded() / 1000
    }
    /// `20%` or `20`: a share of full brightness.
    static func share(_ text: String, _ part: String, _ range: ClosedRange<Double>) throws -> Double {
        let body = text.hasSuffix("%") ? String(text.dropLast()) : text
        guard let n = Double(body), n.isFinite, range.contains(n / 100) else { throw bad(part, text, takes: percent(range.lowerBound) + "–" + percent(range.upperBound)) }
        return (n * 100).rounded() / 10_000
    }
    static func number(_ text: String, _ part: String, _ range: ClosedRange<Double>) throws -> Double {
        guard let n = Double(text), n.isFinite, range.contains(n) else { throw bad(part, text, takes: CLIText.number(range.lowerBound) + "–" + CLIText.number(range.upperBound)) }
        return (n * 100).rounded() / 100
    }

    /// `blue · breathe 4s 20%–100% · player 00100`.
    static func summary(_ look: LightLook, timed: Bool) -> String {
        var parts = [colourWord(look.color)]
        switch look.effect {
        case nil: parts.append(L10n.t("cli.light.inheritEffect.status"))
        case .solid?: parts.append("solid " + percent(look.max))
        case .breathe?: parts.append("breathe " + seconds(look.period) + " " + percent(look.min) + "–" + percent(look.max))
        case .reactive?: parts.append("reactive " + percent(look.min) + "–" + percent(look.max))
        case .blink?: parts.append("blink " + seconds(look.period) + " " + percent(look.min) + "–" + percent(look.max) + " duty " + percent(look.duty))
        }
        if timed { parts.append(look.duration.map { "for " + seconds($0) } ?? L10n.t("cli.light.follow.status")) }
        parts.append("player " + (look.player.map(LightNames.pattern) ?? "inherit"))
        return parts.joined(separator: " · ")
    }
    /// Which numbers an effect uses; the others stay kept for when it changes back.
    static func uses(_ effect: LightLook.Effect?) -> [String] {
        switch effect {
        case .solid?: ["max"]
        case .breathe?: ["period", "min", "max"]
        case .reactive?: ["min", "max", "curve"]
        case .blink?: ["period", "min", "max", "duty"]
        case nil: []
        }
    }
    /// Each part as `light set` writes it.
    static func words(_ look: LightLook, timed: Bool) -> [(part: String, value: String)] {
        var out: [(String, String)] = [("colour", colourWord(look.color)), ("effect", look.effect?.rawValue ?? "inherit"),
                                       ("period", seconds(look.period)), ("min", percent(look.min)), ("max", percent(look.max)),
                                       ("curve", CLIText.number(look.curve)), ("duty", percent(look.duty))]
        if timed { out.append(("duration", look.duration.map(seconds) ?? "follow")) }
        out.append(("player", look.player.map(LightNames.pattern) ?? "inherit"))
        return out
    }
    /// Each part that moved, before → after.
    static func changes(_ a: LightLook, _ b: LightLook, timed: Bool) -> [String] {
        zip(words(a, timed: timed), words(b, timed: timed)).compactMap { x, y in x.value == y.value ? nil : x.part + " " + x.value + " → " + y.value }
    }

    // MARK: Reading

    static func header(_ l: Configuration.Light) -> String {
        func on(_ b: Bool) -> String { b ? "on" : "off" }
        return L10n.t("cli.light.overview.title", ["on": on(l.enabled), "brightness": percent(l.brightness), "breathe": on(l.breathe),
                                                    "voice": on(l.reactive), "player": on(l.playerLEDs), "mic": l.micLED])
    }

    static func overview(_ c: CLICall) throws -> CLIReply {
        let app = try c.app(), l = c.current.light
        var lines = [header(l)]
        if !l.enabled { lines.append(L10n.t("cli.light.barOff.status", ["command": "dsctl set light-bar on"])) }
        lines += ["", L10n.t("cli.light.order.title")]
        var rows: [[String]] = [], data: [[String: Any]] = []
        for name in l.order() {
            var look = stored(name, in: c.current)
            var notes: [String] = []
            if let kind = kind(name), l.agentState(kind) != name {
                look = stored(l.agentState(kind), in: c.current)
                notes.append(L10n.t("cli.light.showsOther.status", ["state": l.agentState(kind)]))
            }
            if name == "normal", let theme = c.current.themeLight() {   // TASTE-605
                look.color = theme; notes.append(L10n.t("cli.light.followTheme.status"))
            } else if name == "normal", let id = app.id, let own = l.apps[id] {
                look.color = own; notes.append(L10n.t("cli.light.appColour.status", ["app": app.name]))
            }
            let changed = l.states[name] != nil
            if changed { notes.append(L10n.t("cli.light.changed.status")) }
            rows.append([name, label(name), ([summary(look, timed: timed(name))] + notes).joined(separator: " · ")])
            data.append(["name": name, "label": label(name), "look": LightNames.json(look), "changed": changed])
        }
        lines += CLIText.columns(rows, indent: "  ")
        lines.append("  " + L10n.t("cli.light.inherit.hint"))
        if !l.apps.isEmpty { lines += ["", L10n.t("cli.light.apps.status", ["count": l.apps.count, "command": "dsctl light apps"])] }
        lines += ["", L10n.t("cli.light.one.hint", ["command": "dsctl light <state>"]),
                  L10n.t("cli.light.settings.hint", ["command": "dsctl settings light"])]
        return CLIReply(lines: lines, data: ["states": data, "order": l.order(), "enabled": l.enabled, "followTheme": l.followTheme,
                                             "apps": l.apps.mapValues(LightNames.hex)])
    }

    static func show(_ c: CLICall) throws -> CLIReply {
        let name = try state(c.rest.first, command: "light"), app = try c.app()
        let l = c.current.light, order = l.order(), isTimed = timed(name)
        var look = stored(name, in: c.current)
        let rank = (order.firstIndex(of: name) ?? 0) + 1
        var lines = [L10n.t("cli.light.state.title", ["state": name, "label": label(name), "rank": rank, "count": order.count]),
                     L10n.of("cli.light.when", name + ".status", ["percent": l.lowBatteryPercent])]
        if let id = app.id, name == "normal", let own = l.apps[id] { look.color = own }
        if name == "normal", let theme = c.current.themeLight() {   // TASTE-605
            look.color = theme; lines.append(L10n.t("cli.light.followTheme.hint", ["command": "dsctl set light-follows-theme off"]))
        }
        lines.append("")
        let used = uses(look.effect)
        var rows: [[String]] = []
        for (part, value) in words(look, timed: isTimed) {
            var note = ""
            switch part {
            case "colour": note = look.color.map { LightNames.hex($0) } ?? L10n.t("cli.light.inheritColour.hint")
                if app.id != nil, name == "normal" { note += " · " + (l.apps[app.id!] != nil ? L10n.t("cli.light.appColour.status", ["app": app.name]) : L10n.t("cli.light.globalColour.status")) }
            case "effect": note = look.effect == nil ? L10n.t("cli.light.inheritEffectWhy.hint") : ""
            case "period", "min", "max", "curve", "duty":
                note = look.effect == nil ? L10n.t("cli.light.notUsed.status", ["effect": "inherit"])
                    : used.contains(part) ? L10n.t("cli.light.used.status", ["effect": look.effect!.rawValue])
                    : L10n.t("cli.light.kept.status", ["effect": look.effect!.rawValue])
            case "duration": note = look.duration == nil ? L10n.t("cli.light.followWhy.hint") : ""
            default: note = look.player == nil ? L10n.t("cli.light.inheritPlayer.hint") : ""
            }
            rows.append([part, value, note])
        }
        lines += CLIText.columns(rows, indent: "  ")
        lines.append("")
        lines += facts(name, in: c.current)
        let before = shipped(name)
        if l.states[name] == nil { lines.append(L10n.t("cli.light.shipped.status")) }
        else { lines.append(L10n.t("cli.light.fromShipped.status", ["list": changes(before, stored(name, in: c.current), timed: isTimed).joined(separator: "; "),
                                                                   "command": "dsctl light set " + name + " default"])) }
        lines.append(L10n.t("cli.light.change.hint", ["command": "dsctl light set " + name + " <part> <value>", "parts": parts.filter { isTimed || $0 != "duration" }.joined(separator: " "),
                                                      "words": "dsctl light change " + name + " " + changeWords.joined(separator: "|")]))
        lines.append(L10n.t("cli.light.try.hint", ["command": "dsctl try light " + name]))
        return CLIReply(lines: lines, data: ["state": name, "label": label(name), "rank": rank, "look": LightNames.json(look), "changed": l.states[name] != nil],
                        subject: name)
    }

    /// What else decides when and how a state shows: an Agent notice shown with another state's look, the apps
    /// whose own colour `normal` does not give, a state under `normal` (which is always on), the alarms that turn it on.
    static func facts(_ name: String, in c: Configuration, apps: Bool = true, player: Bool = true) -> [String] {
        let l = c.light
        var out: [String] = []
        if !l.enabled { out.append(L10n.t("cli.light.barOff.status", ["command": "dsctl set light-bar on"])) }
        if let kind = kind(name), l.agentState(kind) != name {
            out.append(L10n.t("cli.light.agentOther.status", ["kind": kind.rawValue, "state": l.agentState(kind), "command": "dsctl light agent " + kind.rawValue + " default"]))
        }
        let borrowers = AgentKind.allCases.filter { l.agentState($0) == name && $0.event != name }
        if !borrowers.isEmpty { out.append(L10n.t("cli.light.agentHere.status", ["kinds": borrowers.map(\.rawValue).joined(separator: ", ")])) }
        if apps, name == "normal", !l.apps.isEmpty {
            let list = l.apps.keys.sorted().map { CLISpell.appName($0) + " " + colourWord(l.apps[$0]) }
            out.append(L10n.t("cli.light.appsOwn.status", ["list": list.prefix(5).joined(separator: ", ") + (list.count > 5 ? ", …" : ""), "command": "dsctl light apps"]))
        }
        let order = l.order()
        if name != "normal", let at = order.firstIndex(of: name), let normal = order.firstIndex(of: "normal"), at > normal {
            out.append(L10n.t("cli.light.underNormal.status", ["state": name, "command": "dsctl light order " + name + " above normal"]))
        }
        let look = stored(name, in: c)
        if look.effect == .breathe, !l.breathe { out.append(L10n.t("cli.light.breatheOff.status", ["command": "dsctl set light-breathe on"])) }
        if look.effect == .reactive { out.append(L10n.t(name == "listening-voice" && !l.reactive ? "cli.light.voiceOff.status" : "cli.light.reactive.status", ["command": "dsctl set voice-light on"])) }
        if player, look.player != nil, !l.playerLEDs { out.append(L10n.t("cli.light.playerOff.hint", ["command": "dsctl set player-lights on"])) }
        let alarms = CLIAlarms.items(c).filter { $0.light == name }
        if !alarms.isEmpty { out.append(L10n.t("cli.light.alarms.status", ["list": alarms.map { $0.id + " " + $0.name }.joined(separator: ", ")])) }
        return out
    }

    static func apps(_ c: Configuration) -> CLIReply {
        let l = c.light
        let ids = l.apps.keys.sorted { CLISpell.appName($0).localizedCaseInsensitiveCompare(CLISpell.appName($1)) == .orderedAscending }
        var lines = [L10n.t("cli.light.appsList.title", ["count": ids.count, "colour": colourWord(stored("normal", in: c).color)])]
        if !ids.isEmpty {
            lines.append("")
            lines += CLIText.columns(ids.map { [CLISpell.appName($0), $0, colourWord(l.apps[$0])] }, indent: "  ")
        }
        lines += ["", L10n.t("cli.light.appSet.hint", ["command": "dsctl light set normal colour <colour> --app <app>"]),
                  L10n.t("cli.light.appRemove.hint", ["command": "dsctl light set normal default --app <app>"])]
        return CLIReply(lines: lines, data: ["apps": l.apps.mapValues(LightNames.hex), "max": Configuration.Light.maxApps])
    }

    // MARK: Writing

    static func write(_ look: LightLook, _ name: String, _ draft: inout CLIDraft) throws {
        let keep = !same(look, shipped(name))
        try draft.change { $0.set(["light", "states", name], keep ? LightNames.json(look) : nil) }
    }

    static func apply(_ words: [String], to look: inout LightLook, state name: String) throws {
        guard !words.isEmpty, words.count % 2 == 0 else {
            throw CLIProblem("BAD_VALUE", subject: name, [L10n.t("cli.light.pairs.error"), CLIHelp.usageLine("light set")])
        }
        for i in stride(from: 0, to: words.count, by: 2) {
            let part = words[i].lowercased(), value = words[i + 1]
            switch part {
            case "colour", "color": look.color = try colour(value)
            case "effect":
                let v = value.lowercased()
                if v == "inherit" { look.effect = nil }
                else if let e = LightLook.Effect(rawValue: v) { look.effect = e }
                else { throw bad(part, value, takes: (LightLook.Effect.allCases.map(\.rawValue) + ["inherit"]).joined(separator: " ")) }
            case "period": look.period = try time(value, part, 0.1...30)
            case "min": look.min = try share(value, part, 0...1)
            case "max": look.max = try share(value, part, 0...1)
            case "curve": look.curve = try number(value, part, 0.2...5)
            case "duty": look.duty = try share(value, part, 0.05...0.95)
            case "duration":
                guard timed(name) else {
                    throw CLIProblem("NOT_TIMED", subject: name, [L10n.t("cli.light.notTimed.error", ["state": name]),
                                                                  L10n.t("cli.light.timed.hint", ["list": names.filter(timed).joined(separator: ", ")])])
                }
                if value.lowercased() == "follow" {
                    // A notice shipped with a time of its own has no cause to follow (the file keeps no "none").
                    guard shipped(name).duration == nil else { throw bad(part, value, takes: seconds(0.05) + "–" + seconds(30)) }
                    look.duration = nil
                } else { look.duration = try time(value, part, 0.05...30) }
            case "player":
                let v = value.lowercased()
                if v == "inherit" { look.player = nil }
                else if v.range(of: "^[01]{5}$", options: .regularExpression) != nil { look.player = LightNames.player(v) }
                else { throw bad(part, value, takes: L10n.t("cli.light.player.hint")) }
            default:
                var lines = [L10n.t("cli.light.noPart.error", ["part": words[i]])]
                if let near = CLISpell.nearest(part, in: parts) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
                lines.append(L10n.t("cli.light.parts.hint", ["list": parts.joined(separator: " ")]))
                throw CLIProblem("NO_PART", subject: words[i], lines)
            }
        }
        guard look.min <= look.max else {
            throw CLIProblem("BAD_VALUE", subject: name, [L10n.t("cli.light.minMax.error", ["min": percent(look.min), "max": percent(look.max)])])
        }
    }

    static func set(_ words: [String], app: CLISpell.App, _ draft: inout CLIDraft) throws {
        let name = try state(words.first, command: "light set")
        let tail = Array(words.dropFirst())
        guard !tail.isEmpty else { throw CLIProblem.usage("light set") }
        let isDefault = tail.map { $0.lowercased() } == ["default"]
        if let id = app.id {
            // An app has only its own `normal` colour.
            guard name == "normal", isDefault || (tail.count == 2 && ["colour", "color"].contains(tail[0].lowercased())) else {
                throw CLIProblem("GLOBAL_ONLY", subject: name, [L10n.t("cli.light.perApp.error"),
                                                               L10n.t("cli.light.perApp.hint", ["command": "dsctl light set normal colour <colour> --app " + CLISpell.quoted(app.name)])])
            }
            if isDefault {
                try draft.change { $0.set(["light", "apps", id], nil) }
            } else {
                guard let rgb = try colour(tail[1], inherit: false) else { return }
                if draft.configuration.light.apps[id] == nil, draft.configuration.light.apps.count >= Configuration.Light.maxApps {
                    throw CLIProblem("FULL", subject: id, [L10n.t("cli.light.appsFull.error", ["max": Configuration.Light.maxApps]), L10n.t("cli.light.appRemove.hint", ["command": "dsctl light set normal default --app <app>"])])
                }
                try draft.change { $0.set(["light", "apps", id], ["normal": LightNames.hex(rgb)]) }
            }
            draft.notes.append(L10n.t("cli.light.try.hint", ["command": "dsctl try light normal"]))
            return
        }
        let before = stored(name, in: draft.configuration)
        if isDefault {
            try draft.change { $0.set(["light", "states", name], nil) }
        } else {
            var look = before
            try apply(tail, to: &look, state: name)
            try write(look, name, &draft)
        }
        draft.notes += said(name, before: before, in: draft.configuration)
    }

    /// What a write adds below its change lines: the numbers a new effect uses, then the facts.
    static func said(_ name: String, before: LightLook, in c: Configuration) -> [String] {
        let after = stored(name, in: c)
        var out: [String] = []
        if after.effect != before.effect, let effect = after.effect {
            let list = words(after, timed: false).filter { uses(effect).contains($0.part) }.map { $0.part + " " + $0.value }
            out.append(L10n.t("cli.light.uses.status", ["effect": effect.rawValue, "list": list.joined(separator: ", ")]))
        }
        if after.color == nil, before.color != nil { out.append(L10n.t("cli.light.inheritColour.hint")) }
        // The apps with their own colour only when `normal`'s colour changed (they do not follow it), the player
        // lights only when the pattern did.
        out += facts(name, in: c, apps: after.color != before.color, player: after.player != before.player)
        out.append(L10n.t("cli.light.try.hint", ["command": "dsctl try light " + name]))
        return out
    }

    static func change(_ words: [String], _ draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("light change") }
        let name = try state(words[0], command: "light change"), word = words[1].lowercased()
        let before = stored(name, in: draft.configuration)
        var look = before
        func round(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        switch word {
        case "slower", "faster":
            guard look.effect == .breathe || look.effect == .blink else {
                throw CLIProblem("NO_SPEED", subject: name, [L10n.t("cli.light.noSpeed.error", ["state": name, "effect": look.effect?.rawValue ?? "inherit"]),
                                                             L10n.t("cli.light.noSpeed.hint", ["command": "dsctl light set " + name + " effect breathe"])])
            }
            look.period = min(30, max(0.1, round(word == "slower" ? look.period * 1.25 : look.period / 1.25)))
        case "dimmer":
            look.max = round(look.max * 0.8); look.min = min(round(look.min * 0.8), look.max)
        case "brighter":
            look.max = min(1, round(look.max * 1.25)); look.min = min(round(look.min * 1.25), look.max)
        default:
            var lines = [L10n.t("cli.light.noWord.error", ["word": words[1]])]
            if let near = CLISpell.nearest(word, in: changeWords) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(CLIHelp.usageLine("light change"))
            throw CLIProblem("BAD_VALUE", subject: words[1], lines)
        }
        if same(look, before) {
            // At the end of its range: the engine says "Already so", with what else to do.
            draft.notes.append(L10n.t(word == "brighter" ? "cli.light.brightest.hint" : "cli.light.limit.hint", ["command": "dsctl set light-brightness 100%"]))
            return
        }
        try write(look, name, &draft)
        draft.notes += said(name, before: before, in: draft.configuration)
    }

    static func order(_ words: [String], _ draft: inout CLIDraft) throws {
        let shippedOrder = ConfigNames.shipped.lightPriority
        if words.map({ $0.lowercased() }) == ["default"] {
            try draft.change { $0.set(["light", "priority"], nil) }
            draft.notes.append(orderLine(shippedOrder))
            return
        }
        guard words.count >= 2 else { throw CLIProblem.usage("light order") }
        let name = try state(words[0], command: "light order")
        var order = draft.configuration.light.order()
        order.removeAll { $0 == name }
        switch words[1].lowercased() {
        case "first" where words.count == 2: order.insert(name, at: 0)
        case "last" where words.count == 2: order.append(name)
        case let side where (side == "above" || side == "below") && words.count == 3:
            let other = try state(words[2], command: "light order")
            guard other != name else { throw CLIProblem.usage("light order") }
            let at = order.firstIndex(of: other)!
            order.insert(name, at: side == "above" ? at : at + 1)
        default: throw CLIProblem.usage("light order")
        }
        try draft.change { $0.set(["light", "priority"], order == shippedOrder ? nil : order) }
        draft.notes.append(orderLine(order))
        if let at = order.firstIndex(of: name), let normal = order.firstIndex(of: "normal"), name != "normal" ? at > normal : at < order.count - 1 {
            let under = name == "normal" ? Array(order[(at + 1)...]) : [name]
            draft.notes.append(L10n.t("cli.light.underNormal.status", ["state": under.joined(separator: ", "), "command": "dsctl light order normal last"]))
        }
    }
    static func orderLine(_ order: [String]) -> String { L10n.t("cli.light.orderNow.status", ["list": order.joined(separator: " › ")]) }

    static func agent(_ words: [String], _ draft: inout CLIDraft) throws {
        guard words.count == 2, let kind = AgentKind(rawValue: words[0].lowercased()) else { throw CLIProblem.usage("light agent") }
        let target = words[1].lowercased() == "default" ? kind.event : try state(words[1], command: "light agent")
        try draft.change { $0.set(["light", "agent", kind.rawValue], target == kind.event ? nil : target) }
        draft.notes.append(L10n.t("cli.light.try.hint", ["command": "dsctl try light " + kind.event]))
    }

    // MARK: Trying

    /// The look a state shows when it is on over `normal` alone (which is always on): a part it inherits is `normal`'s.
    static func shown(_ name: String, in c: Configuration) -> (look: LightLook, borrowed: [String]) {
        var look = c.light.look(name)
        let base = c.light.look("normal")
        var borrowed: [String] = []
        if look.color == nil { look.color = base.color ?? LightRGB(0, 0.3, 1); borrowed.append("colour " + colourWord(look.color)) }
        if look.effect == nil {
            look.effect = base.effect; look.period = base.period; look.min = base.min; look.max = base.max; look.curve = base.curve; look.duty = base.duty
            borrowed.append("effect " + (base.effect?.rawValue ?? "solid"))
        }
        if look.player == nil { look.player = base.player; borrowed.append("player " + LightNames.pattern(base.player ?? 0)) }
        return (look, borrowed)
    }

    static func tryLight(_ c: CLICall) throws -> CLIReply {
        let words = c.rest
        let name = try state(words.first, command: "try light")
        var draft = CLIDraft(c.current)
        let tail = Array(words.dropFirst()), save: String?
        switch tail.first?.lowercased() {
        case nil: save = nil
        case "set"?:
            try set([name] + tail.dropFirst(), app: .global, &draft)
            save = "dsctl light set " + ([name] + tail.dropFirst()).map(CLISpell.quoted).joined(separator: " ")
        case "change"?:
            try change([name] + tail.dropFirst(), &draft)
            save = "dsctl light change " + ([name] + tail.dropFirst()).joined(separator: " ")
        default: throw CLIProblem.usage("try light")
        }
        let l = draft.configuration.light
        guard l.enabled else {
            throw CLIProblem("OFF", subject: name, [L10n.t("cli.light.tryOff.error"), L10n.t("cli.light.tryOff.hint", ["command": "dsctl set light-bar on"])])
        }
        let seconds = try c.args.values["--for"].map(CLITriggerEffects.trySeconds) ?? 5
        let (look, borrowed) = shown(name, in: draft.configuration)
        let player = try c.service(CLILightTrying.self, for: L10n.t("cli.light.try.label"))
        guard player.tryLight(look, seconds: seconds) else {
            throw CLIProblem("NOT_PLAYED", subject: name, [L10n.t("cli.light.notShown.error"), L10n.t("cli.feel.try.notPlayed.hint")])
        }
        var lines = [L10n.t("cli.light.shown.status", ["state": name, "seconds": CLIText.number(seconds), "look": summary(look, timed: false)])]
        if !borrowed.isEmpty { lines.append(L10n.t("cli.light.borrowed.status", ["list": borrowed.joined(separator: ", ")])) }
        if l.brightness < 1 { lines.append(L10n.t("cli.light.brightness.status", ["value": percent(l.brightness), "command": "dsctl set light-brightness 100%"])) }
        if look.player != nil, !l.playerLEDs { lines.append(L10n.t("cli.light.playerOff.hint", ["command": "dsctl set player-lights on"])) }
        if let save {
            lines += CLIChanges.lines(from: c.current, to: draft.configuration).map { "  " + $0 }
            lines.append(L10n.t("cli.haptic.notSaved.status", ["command": save]))
        }
        return CLIReply(lines: lines, data: ["state": name, "seconds": seconds, "look": LightNames.json(look), "shown": true, "saved": false])
    }

    // MARK: What a write says

    /// `light normal: colour blue → red; effect breathe → solid`, `light order: listening moved above low-battery`,
    /// `light agent done: agent-done → listening`, `Google Chrome  light normal: colour blue (Global's) → orange`.
    package static let describer = CLIChanges.Describer(claims: { path in
        path.count >= 2 && path[0] == "light" && ["states", "priority", "agent", "apps"].contains(path[1])
    }, lines: { _, a, b in
        var out: [String] = []
        for name in names {
            let x = stored(name, in: a), y = stored(name, in: b)
            guard !same(x, y) else { continue }
            let list = changes(x, y, timed: timed(name))
            out.append(L10n.t(b.light.states[name] == nil ? "cli.light.backLine.status" : "cli.light.changedLine.status",
                              ["state": name, "list": list.joined(separator: "; ")]))
        }
        let x = a.light.order(), y = b.light.order()
        if x != y {
            // One state moved: said as where it went; more: the whole order. Two neighbours that swapped are either
            // one moving: the one that is not `normal` (which the others are placed around).
            let candidates = y.filter { m in x.filter { $0 != m } == y.filter { $0 != m } }
            func distance(_ m: String) -> Int { abs(x.firstIndex(of: m)! - y.firstIndex(of: m)!) }
            if let moved = candidates.max(by: { (distance($0), $0 != "normal" ? 1 : 0, -y.firstIndex(of: $0)!) < (distance($1), $1 != "normal" ? 1 : 0, -y.firstIndex(of: $1)!) }) {
                let at = y.firstIndex(of: moved)!
                out.append(at + 1 < y.count ? L10n.t("cli.light.movedAbove.status", ["state": moved, "other": y[at + 1]])
                                            : L10n.t("cli.light.movedBelow.status", ["state": moved, "other": y[at - 1]]))
            } else {
                out.append(L10n.t("cli.light.orderLine.status", ["before": x.joined(separator: " › "), "after": y.joined(separator: " › ")]))
            }
        }
        for kind in AgentKind.allCases where a.light.agentState(kind) != b.light.agentState(kind) {
            out.append(L10n.t("cli.light.agentLine.status", ["kind": kind.rawValue, "before": a.light.agentState(kind), "after": b.light.agentState(kind)]))
        }
        for id in Set(a.light.apps.keys).union(b.light.apps.keys).sorted() {
            let p = a.light.apps[id], q = b.light.apps[id]
            guard p.map(LightNames.hex) != q.map(LightNames.hex) else { continue }
            func said(_ c: LightRGB?, in conf: Configuration) -> String {
                c.map(colourWord) ?? colourWord(stored("normal", in: conf).color) + " (" + L10n.t("cli.source.global.status") + ")"
            }
            out.append(L10n.t("cli.light.appLine.status", ["app": CLISpell.appName(id), "before": said(p, in: a), "after": said(q, in: b)]))
        }
        return out
    })
}
