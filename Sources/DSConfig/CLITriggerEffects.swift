import Foundation

/// AC-COVER B4: the adaptive triggers' effects in `dsctl` — the 24 built-in presets and the user's library, each with
/// its control points, the strength each of the ten zones actually gets and the 11 bytes sent; effects made, changed
/// (by a field or by a word: `firmer`, `earlier`), renamed and removed; which effect each use plays; and `try trigger`,
/// which puts one on the triggers for a few seconds before it is saved.

/// What only the App can do with an effect: put it on the triggers.
package protocol CLITriggerTrying {
    /// Plays `effect` on `sides` (`L2`, `R2`) for `seconds`, then the triggers go back to what they rest at; false
    /// when no controller is there to take it.
    func tryTrigger(_ effect: TriggerZoneEffect, sides: Set<String>, seconds: Double) -> Bool
}

package enum CLITriggerEffects {
    static let commands: [CLICommand] = [
        .read("trigger effects", "dsctl trigger effects [word] [--page N]", options: ["--page"]) { c in effects(c.text, page: c.args.page, in: c.current) },
        .read("trigger effect", "dsctl trigger effect <name>", most: 1) { c in try effect(c.rest.first, in: c.current) },
        .read("trigger effect export", "dsctl trigger effect export <name>", most: 1) { c in try export(c.rest.first, in: c.current) },
        .read("trigger uses", "dsctl trigger uses", most: 0) { c in uses(in: c.current) },
        .read("try trigger", "dsctl try trigger <effect> [l2|r2|both] [--for 8s] [set <field> <values…> | change <word>]", options: ["--for"]) { c in
            try tryTrigger(c)
        },
        .edit("trigger effect add", "dsctl trigger effect add <name> (--like <effect> | --file <file> | <type> [<field> <values…>]) [--name N] [--check]",
              options: ["--like", "--file", "--name"]) { c, draft in
            try add(c.rest, like: c.args.values["--like"], file: c.args.values["--file"] == nil ? nil : try CLIHapticText.file(c), label: c.args.name, draft: &draft)
        },
        .edit("trigger effect set", "dsctl trigger effect set <name> <field> <values…> … [--name N] [--file <file>] [--check]", options: ["--name", "--file"]) { c, draft in
            try set(c.rest, label: c.args.name, file: c.args.values["--file"] == nil ? nil : try CLIHapticText.file(c), draft: &draft)
        },
        .edit("trigger effect change", "dsctl trigger effect change <name> <\(Direction.allCases.map(\.rawValue).joined(separator: "|"))> [--check]", most: 2) { c, draft in
            try change(c.rest, draft: &draft)
        },
        .edit("trigger effect rename", "dsctl trigger effect rename <name> <new name> [--check]", most: 2) { c, draft in try rename(c.rest, draft: &draft) },
        .edit("trigger effect remove", "dsctl trigger effect remove <name> [--check]", most: 1) { c, draft in try remove(c.rest.first, draft: &draft) },
        .edit("trigger use", "dsctl trigger use <use> <effect|default> [--check]", most: 2) { c, draft in try use(c.rest, draft: &draft) },
    ]

    // MARK: Words for types and fields

    /// `force-curve` ↔ `forceCurve`, `snap-force` ↔ `snapForce`, `amplitude-a` ↔ `amplitudeA`.
    static func kebab(_ camel: String) -> String {
        camel.reduce(into: "") { out, ch in if ch.isUppercase { out += "-" + ch.lowercased() } else { out.append(ch) } }
    }
    static func camel(_ kebab: String) -> String {
        let parts = kebab.split(separator: "-").map(String.init)
        return (parts.first ?? "") + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
    /// The order fields are shown and asked in.
    static let fieldOrder = ["position", "start", "end", "strength", "amplitude", "startStrength", "endStrength", "snapForce",
                             "firstFoot", "secondFoot", "amplitudeA", "amplitudeB", "frequency", "period", "strengths", "amplitudes", "points", "bytes"]
    /// What `add <name> <type>` starts from.
    static let starting: [String: TriggerZoneEffect] = [
        "off": .off,
        "feedback": .feedback(position: 3, strength: 5),
        "weapon": .weapon(start: 3, end: 6, strength: 6),
        "vibration": .vibration(position: 3, amplitude: 4, frequency: 30),
        "multiFeedback": .multiFeedback([0, 0, 1, 2, 3, 4, 5, 6, 7, 8]),
        "slope": .slope(start: 2, end: 8, startStrength: 1, endStrength: 8, down: false),
        "slopeDown": .slope(start: 2, end: 8, startStrength: 8, endStrength: 1, down: true),
        "multiVibration": .multiVibration(frequency: 30, amplitudes: [0, 0, 2, 4, 6, 8, 8, 8, 8, 8]),
        "bow": .bow(start: 2, end: 6, strength: 6, snapForce: 4),
        "galloping": .galloping(start: 2, end: 8, firstFoot: 2, secondFoot: 5, frequency: 6),
        "machine": .machine(start: 2, end: 8, amplitudeA: 3, amplitudeB: 6, frequency: 10, period: 20),
        "forceCurve": .forceCurve([.init(x: 0, y: 0), .init(x: 4, y: 2), .init(x: 10, y: 8)]),
        "vibrationCurve": .vibrationCurve([.init(x: 2, y: 0), .init(x: 6, y: 6), .init(x: 10, y: 8)], frequency: 30),
        "raw": .raw(TriggerZoneEffect.offBytes),
    ]
    static var typeWords: [String] { starting.keys.map(kebab).sorted() }
    /// The fields of an effect as `set` takes them (`position`, `snap-force`, `points` …).
    static func fields(of effect: TriggerZoneEffect) -> [String] {
        let keys = Set(effect.json.keys).subtracting(["type"])
        return fieldOrder.filter(keys.contains)
    }

    static func n(_ value: Any) -> String {
        if let d = value as? Double { return CLIText.number(d) }
        if let i = value as? Int { return String(i) }
        return "\(value)"
    }
    /// `feedback · position 3 · strength 5`.
    static func summary(_ effect: TriggerZoneEffect) -> String {
        let o = effect.json
        var parts = [kebab(effect.type)]
        for key in fields(of: effect) {
            guard let value = o[key] else { continue }
            parts.append(kebab(key) + " " + text(value, key: key))
        }
        return parts.joined(separator: " · ")
    }
    /// A field's value as `set` takes it back: `3`, `0 0 1 2 …`, `0:0 4:2 10:8`, `21 ff 03 …`.
    static func text(_ value: Any, key: String) -> String {
        switch key {
        case "points":
            return ((value as? [[String: Any]]) ?? []).map { p in
                n(p["x"] ?? 0) + ":" + n(p["y"] ?? 0) + (p["f"].map { ":" + n($0) } ?? "")
            }.joined(separator: " ")
        case "bytes": return ((value as? [Int]) ?? []).map { String(format: "%02x", $0) }.joined(separator: " ")
        default:
            if let list = value as? [Int] { return list.map(String.init).joined(separator: " ") }
            return n(value)
        }
    }

    // MARK: Finding an effect

    enum Found { case off, preset(TriggerZoneEffect), own(Configuration.TriggerEffects.Entry) }
    static func find(_ name: String?, command: String, in c: Configuration) throws -> (name: String, found: Found) {
        guard let name, !name.isEmpty else { throw CLIProblem.usage(command) }
        if name == "off" { return (name, .off) }
        if let own = c.triggerEffects.library[name] { return (name, .own(own)) }
        if let preset = ShippedHaptics.shipped.triggers[name] { return (name, .preset(preset)) }
        var lines = [L10n.t("cli.effect.none.error", ["effect": name])]
        if let near = CLISpell.nearest(name, in: names(in: c)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.effect.list.hint"))
        throw CLIProblem("NO_EFFECT", subject: name, lines)
    }
    static func names(in c: Configuration) -> [String] { ["off"] + c.triggerEffects.library.keys.sorted() + ConfigNames.shipped.triggerPresets }
    static func effectOf(_ found: Found) -> TriggerZoneEffect {
        switch found {
        case .off: return .off
        case .preset(let e): return e
        case .own(let entry): return entry.effect
        }
    }
    static func own(_ name: String?, command: String, in c: Configuration) throws -> (name: String, entry: Configuration.TriggerEffects.Entry) {
        let (name, found) = try find(name, command: command, in: c)
        guard case .own(let entry) = found else {
            throw CLIProblem("BUILT_IN", subject: name, [L10n.t("cli.effect.builtIn.error", ["effect": name]),
                                                         L10n.t("cli.effect.copy.hint", ["command": "dsctl trigger effect add my-" + name + " --like " + name])])
        }
        return (name, entry)
    }

    /// Writes a library entry, checked by itself first so a refusal names its field (`strength`, `points[2].x`).
    /// Raw bytes that one of the named types makes are written as that type (audit 11-30: an Agent writes what the effect
    /// does, the tool writes the bytes); bytes no type makes stay raw, and the reply says so.
    static func write(_ name: String, _ entry: Configuration.TriggerEffects.Entry, draft: inout CLIDraft, update: (inout ConfigDocument) -> Void = { _ in }) throws {
        var entry = entry
        if case .raw(let bytes) = entry.effect {
            try check(entry.effect)
            if let named = named(bytes) {
                entry.effect = named
                draft.notes.append(L10n.t("cli.effect.rawNamed.status", ["summary": summary(named)]))
            } else {
                draft.notes.append(L10n.t("cli.effect.rawKept.status"))
            }
        }
        try check(entry.effect)
        try draft.change { doc in doc.set(["triggerEffects", "library", name], entry.json); update(&doc) }
    }
    static func check(_ effect: TriggerZoneEffect) throws {
        do { _ = try TriggerZoneEffect.parse(try CLICues.json(effect.json), "effect") } catch { throw CLIHapticText.invalid(error, under: "effect") }
    }

    // MARK: Reads

    static func effects(_ word: String, page: Int?, in c: Configuration) -> CLIReply {
        struct Row { let name: String; let own: Bool; let text: String }
        var rows = c.triggerEffects.library.sorted(by: { $0.key < $1.key }).map { name, entry in
            Row(name: name, own: true, text: [entry.label, entry.trigger == "both" ? nil : entry.trigger, summary(entry.effect),
                                              usedText(name, in: c)].compactMap { $0 }.joined(separator: " · "))
        }
        rows += ConfigNames.shipped.triggerPresets.map { name in
            Row(name: name, own: false, text: [L10n.t("cli.cue.builtIn.status"), ShippedHaptics.shipped.triggers[name].map(summary), usedText(name, in: c)].compactMap { $0 }.joined(separator: " · "))
        }
        let found = rows.filter { CLILists.matches(word, [$0.name, $0.text]) }
        let command = "dsctl trigger effects" + (word.isEmpty ? "" : " " + CLISpell.quoted(word))
        let (slice, more) = CLIText.page(found, page: page, command: command)
        var lines = [L10n.t("cli.effects.title.status", ["own": c.triggerEffects.library.count, "builtIn": ConfigNames.shipped.triggerPresets.count]), ""]
        lines += CLIText.columns(slice.map { [$0.name, $0.text] }, indent: "  ")
        lines += CLILists.footer(found.count, shown: slice.count, word: word, command: "dsctl trigger effects", page: page, footer: more)
        lines.append(L10n.t("cli.effects.use.hint"))
        return CLIReply(lines: lines, data: ["effects": slice.map { ["name": $0.name, "own": $0.own] }, "count": found.count])
    }
    static func usedText(_ name: String, in c: Configuration) -> String? {
        let count = CLIHapticText.users(ofEffect: name, in: c).count
        return count == 0 ? nil : L10n.t("cli.cue.usedCount.status", ["count": count])
    }

    /// The named effect that sends exactly these 11 bytes, or nil when none does. Both ways of writing 「关」 are `off`.
    static func named(_ b: [UInt8]) -> TriggerZoneEffect? {
        guard b.count == 11 else { return nil }
        if (b[0] == 0x00 || b[0] == TriggerZoneEffect.Mode.off) && b.dropFirst().allSatisfy({ $0 == 0 }) { return .off }
        let mask = Int(b[1]) | Int(b[2]) << 8
        let packed = UInt32(b[3]) | UInt32(b[4]) << 8 | UInt32(b[5]) << 16 | UInt32(b[6]) << 24
        let zones = (0..<10).map { mask & (1 << $0) == 0 ? 0 : Int((packed >> UInt32(3 * $0)) & 7) + 1 }
        let marked = (0..<10).filter { mask & (1 << $0) != 0 }
        // A single step from a position to the end reads as feedback or vibration, anything else zone by zone.
        let first = zones.firstIndex { $0 > 0 }
        let step = first.flatMap { p in zones[..<p].allSatisfy { $0 == 0 } && zones[p...].allSatisfy { $0 == zones[p] } ? p : nil }
        var candidates: [TriggerZoneEffect] = []
        typealias Mode = TriggerZoneEffect.Mode
        switch b[0] {
        case Mode.feedback:
            if let p = step { candidates.append(.feedback(position: p, strength: zones[p])) }
            candidates.append(.multiFeedback(zones))
        case Mode.vibration:
            if let p = step { candidates.append(.vibration(position: p, amplitude: zones[p], frequency: Int(b[9]))) }
            candidates.append(.multiVibration(frequency: Int(b[9]), amplitudes: zones))
        case Mode.weapon where marked.count == 2:
            candidates.append(.weapon(start: marked[0], end: marked[1], strength: Int(b[3]) + 1))
        case Mode.bow where marked.count == 2:
            let pair = Int(b[3]) | Int(b[4]) << 8
            candidates.append(.bow(start: marked[0], end: marked[1], strength: (pair & 7) + 1, snapForce: ((pair >> 3) & 7) + 1))
        case Mode.galloping where marked.count == 2:
            candidates.append(.galloping(start: marked[0], end: marked[1], firstFoot: (Int(b[3]) >> 3) & 7, secondFoot: Int(b[3]) & 7, frequency: Int(b[4])))
        case Mode.machine where marked.count == 2:
            candidates.append(.machine(start: marked[0], end: marked[1], amplitudeA: Int(b[3]) & 7, amplitudeB: (Int(b[3]) >> 3) & 7,
                                       frequency: Int(b[4]), period: Int(b[5])))
        default: break
        }
        return candidates.first { $0.bytes() == b && (try? check($0)) != nil }
    }

    /// What reaches the controller, zone by zone (0 = the top of the pull, 9 = all the way).
    static func zoneLines(_ effect: TriggerZoneEffect) -> [String] {
        let b = effect.bytes()
        var out: [String] = []
        let mode = b[0], mask = Int(b[1]) | Int(b[2]) << 8
        let packed = UInt32(b[3]) | UInt32(b[4]) << 8 | UInt32(b[5]) << 16 | UInt32(b[6]) << 24
        func zones() -> [Int] { (0..<10).map { mask & (1 << $0) == 0 ? 0 : Int((packed >> UInt32(3 * $0)) & 7) + 1 } }
        switch mode {
        case TriggerZoneEffect.Mode.feedback:
            out.append("  " + L10n.t("cli.effect.zones.status", ["list": zones().map(String.init).joined(separator: " ")]))
        case TriggerZoneEffect.Mode.vibration:
            out.append("  " + L10n.t("cli.effect.zonesVibrate.status", ["list": zones().map(String.init).joined(separator: " "), "hz": Int(b[9])]))
            if let per = effect.zoneFrequencies { out.append("  " + L10n.t("cli.effect.zoneHz.status", ["list": per.map(String.init).joined(separator: " ")])) }
        case TriggerZoneEffect.Mode.off, 0x00:
            out.append("  " + L10n.t("cli.effect.free.status"))
        default:
            // The other modes mark where they start and end.
            let marked = (0..<10).filter { mask & (1 << $0) != 0 }.map(String.init)
            out.append("  " + (marked.count == 2 ? L10n.t("cli.effect.span.status", ["start": marked[0], "end": marked[1]])
                : L10n.t("cli.effect.marked.status", ["zones": marked.isEmpty ? "-" : marked.joined(separator: ", ")])))
        }
        // The bytes are what a raw effect is written as; for a named one they are only how it is sent, so `--json` has
        // them and the reply does not (audit 11-30).
        if case .raw = effect {
            out.append("  " + L10n.t("cli.effect.bytes.status", ["bytes": b.map { String(format: "%02x", $0) }.joined(separator: " ")]))
            if let same = named(b) { out.append("  " + L10n.t("cli.effect.sameAs.status", ["summary": summary(same)])) }
        }
        return out
    }

    static func effect(_ name: String?, in c: Configuration) throws -> CLIReply {
        guard name != nil else { throw CLIProblem("USAGE", subject: "trigger effect", [L10n.t("cli.effect.which.error"), CLIHelp.usageLine("trigger effect"), L10n.t("cli.effect.list.hint")]) }
        let (name, found) = try find(name, command: "trigger effect", in: c)
        let effect = effectOf(found)
        var lines: [String], data: [String: Any] = ["name": name, "effect": effect.json,
                                                    "bytes": effect.bytes().map { String(format: "%02x", $0) }.joined(separator: " ")]
        switch found {
        case .off: lines = [L10n.t("cli.effect.offLine.status")]
        case .preset: lines = [L10n.t("cli.effect.presetLine.status", ["effect": name, "summary": summary(effect)])]; data["own"] = false
        case .own(let entry):
            lines = [L10n.t("cli.effect.ownLine.status", ["effect": name, "label": entry.label.map { " “" + $0 + "”" } ?? "", "summary": summary(effect)])]
            if entry.trigger != "both" { lines.append("  " + L10n.t("cli.effect.madeFor.status", ["side": entry.trigger])) }
            data["own"] = true; data["for"] = entry.trigger
        }
        lines += zoneLines(effect)
        let users = CLIHapticText.users(ofEffect: name, in: c)
        lines.append("  " + (users.isEmpty ? L10n.t("cli.cue.playedByNone.status") : L10n.t("cli.cue.playedBy.status", ["list": users.joined(separator: " · ")])))
        data["usedBy"] = users
        switch found {
        case .own: lines.append(L10n.t("cli.effect.change.hint", ["name": name, "fields": fields(of: effect).map(kebab).joined(separator: " · ")]))
        case .preset: lines.append(L10n.t("cli.effect.copy.hint", ["command": "dsctl trigger effect add my-" + name + " --like " + name]))
        case .off: break
        }
        lines.append(L10n.t("cli.cue.try.hint", ["command": "dsctl try trigger " + name]))
        return CLIReply(lines: lines, data: data)
    }

    static func export(_ name: String?, in c: Configuration) throws -> CLIReply {
        let (name, found) = try find(name, command: "trigger effect export", in: c)
        var object: [String: Any] = ["effect": effectOf(found).json]
        if case .own(let entry) = found { object = entry.json }
        return CLIReply(lines: CLIHapticText.pretty(object).components(separatedBy: "\n"), data: ["name": name, "entry": object])
    }

    static func uses(in c: Configuration) -> CLIReply {
        let rows = ConfigNames.shipped.triggerUses.map { use -> [String] in
            let effect = c.triggerUses[use: use.name], chosen = effect != use.effect
            return [use.name, use.label, effect + (chosen ? " " + L10n.t("cli.use.chosen.status", ["default": use.effect]) : "")]
        }
        var lines = [L10n.t("cli.uses.title.status", ["count": rows.count]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines.append(L10n.t("cli.uses.use.hint"))
        return CLIReply(lines: lines, data: ["uses": ConfigNames.shipped.triggerUses.map { ["use": $0.name, "effect": c.triggerUses[use: $0.name], "default": $0.effect] }])
    }

    // MARK: Fields from words

    /// `set`'s words on an effect: `strength 6`, `strengths 0 0 1 2 …`, `points 0:0 4:2 10:8`, `for l2`. Each is
    /// written into the effect's JSON and read back by the file's own parser.
    static func apply(_ words: [String], to entry: inout Configuration.TriggerEffects.Entry) throws {
        var object = entry.effect.json
        let names = Set(fields(of: entry.effect).map(kebab) + ["for"])
        for part in try CLIHapticText.parts(words, names) {
            let key = camel(part.name)
            guard !part.values.isEmpty else { throw CLIProblem("USAGE", subject: part.name, [L10n.t("cli.cue.noValues.error", ["part": part.name])]) }
            func integer(_ text: String) throws -> Int {
                let t = text.lowercased()
                let v = key == "bytes" ? (t.hasPrefix("0x") ? Int(t.dropFirst(2), radix: 16) : Int(t, radix: 16)) : Int(t.hasSuffix("hz") ? String(t.dropLast(2)) : t)
                guard let v else { throw CLIHapticText.bad(text, part.name) }
                return v
            }
            switch key {
            case "for":
                guard part.values.count == 1, let side = ["l2": "L2", "r2": "R2", "both": "both"][part.values[0].lowercased()] else { throw CLIHapticText.bad(part.values.joined(separator: " "), "l2 / r2 / both") }
                entry.trigger = side
            case "points":
                object["points"] = try part.values.map { token -> [String: Any] in
                    let f = token.split(separator: ":").map(String.init)
                    guard (2...3).contains(f.count), let x = Double(f[0]), let y = Double(f[1]) else { throw CLIHapticText.bad(token, "x:y") }
                    var p: [String: Any] = ["x": x, "y": y]
                    if f.count == 3 { guard let hz = CLIHapticText.number(f[2], unit: "hz") else { throw CLIHapticText.bad(token, "x:y:Hz") }; p["f"] = hz }
                    return p
                }
            case "strengths", "amplitudes", "bytes": object[key] = try part.values.map(integer)
            default:
                guard part.values.count == 1 else { throw CLIProblem("USAGE", subject: part.name, [L10n.t("cli.cue.oneValue.error", ["part": part.name])]) }
                object[key] = try integer(part.values[0])
            }
        }
        do { entry.effect = try TriggerZoneEffect.parse(try CLICues.json(object), "effect") } catch { throw CLIHapticText.invalid(error, under: "effect") }
    }

    // MARK: add, set, change

    static func add(_ words: [String], like: String?, file: Configuration.JSON?, label: String?, draft: inout CLIDraft) throws {
        guard let name = words.first else { throw CLIProblem.usage("trigger effect add") }
        let c = draft.configuration
        try CLIHapticText.checkName(name, kind: "effect")
        guard name != "off", c.triggerEffects.library[name] == nil, !ConfigNames.shipped.triggerPresets.contains(name) else {
            throw CLIProblem("TAKEN", subject: name, [L10n.t("cli.effect.taken.error", ["effect": name]),
                                                      c.triggerEffects.library[name] != nil ? L10n.t("cli.effect.takenOwn.hint", ["name": name]) : L10n.t("cli.cue.takenBuiltIn.hint")])
        }
        let rest = Array(words.dropFirst())
        let ways = [like != nil, file != nil, !rest.isEmpty].filter { $0 }.count
        guard ways == 1 else {
            throw CLIProblem("USAGE", subject: "trigger effect add", [L10n.t("cli.effect.addHow.error"), CLIHelp.usageLine("trigger effect add"),
                                                                       L10n.t("cli.effect.types.hint", ["list": typeWords.joined(separator: " · ")])])
        }
        var entry = Configuration.TriggerEffects.Entry(label: nil, trigger: "both", effect: .off)
        if let like {
            let (_, found) = try find(like, command: "trigger effect add", in: c)
            if case .own(let source) = found { entry = source; entry.label = nil } else { entry.effect = effectOf(found) }
        } else if let file {
            // A library entry (`{effect, trigger?, label?}`, what `export` prints) or an effect alone.
            let effectJSON = file.fields?["effect"] ?? file
            do { entry.effect = try TriggerZoneEffect.parse(effectJSON, "file") } catch { throw CLIHapticText.invalid(error, under: "file") }
            if let side = file.fields?["trigger"]?.text, ["L2", "R2", "both"].contains(side) { entry.trigger = side }
            if let text = file.fields?["label"]?.text { entry.label = text }
        } else {
            let type = camel(rest[0].lowercased())
            guard let start = starting[type] ?? starting.first(where: { $0.key.lowercased() == rest[0].lowercased() })?.value else {
                var lines = [L10n.t("cli.effect.noType.error", ["type": rest[0]])]
                if let near = CLISpell.nearest(rest[0].lowercased(), in: typeWords) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
                lines.append(L10n.t("cli.effect.types.hint", ["list": typeWords.joined(separator: " · ")]))
                throw CLIProblem("BAD_VALUE", subject: rest[0], lines)
            }
            entry.effect = start
            if rest.count > 1 { try apply(Array(rest.dropFirst()), to: &entry) }
        }
        if let label { entry.label = label }
        try write(name, entry, draft: &draft)
        draft.notes.append(L10n.t("cli.effect.nothingPlays.status", ["name": name]))
    }

    static func set(_ words: [String], label: String?, file: Configuration.JSON?, draft: inout CLIDraft) throws {
        let (name, old) = try own(words.first, command: "trigger effect set", in: draft.configuration)
        let rest = Array(words.dropFirst())
        guard !rest.isEmpty || label != nil || file != nil else {
            throw CLIProblem("USAGE", subject: "trigger effect set", [L10n.t("cli.cue.setWhat.error"), CLIHelp.usageLine("trigger effect set"),
                                                                       L10n.t("cli.haptic.parts.hint", ["list": (fields(of: old.effect).map(kebab) + ["for"]).joined(separator: " · ")])])
        }
        var entry = old
        if let file {
            guard rest.isEmpty else { throw CLIProblem("USAGE", subject: "--file", [L10n.t("cli.cue.fileAlone.error"), CLIHelp.usageLine("trigger effect set")]) }
            let effectJSON = file.fields?["effect"] ?? file
            do { entry.effect = try TriggerZoneEffect.parse(effectJSON, "file") } catch { throw CLIHapticText.invalid(error, under: "file") }
            if let side = file.fields?["trigger"]?.text, ["L2", "R2", "both"].contains(side) { entry.trigger = side }
        }
        if !rest.isEmpty { try apply(rest, to: &entry) }
        if let label { entry.label = label }
        guard entry != old else {
            throw CLIProblem("UNCHANGED", subject: name, [L10n.t("cli.unchanged.status"), "  " + name + "  " + summary(old.effect)])
        }
        try write(name, entry, draft: &draft)
    }

    enum Direction: String, CaseIterable { case earlier, later, firmer, softer }

    static func change(_ words: [String], draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("trigger effect change") }
        let (name, old) = try own(words[0], command: "trigger effect change", in: draft.configuration)
        guard let direction = Direction(rawValue: words[1].lowercased()) else {
            var lines = [L10n.t("cli.cue.noDirection.error", ["word": words[1]])]
            if let near = CLISpell.nearest(words[1].lowercased(), in: Direction.allCases.map(\.rawValue)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(CLIHelp.usageLine("trigger effect change"))
            throw CLIProblem("BAD_VALUE", subject: words[1], lines)
        }
        var entry = old, capped = false
        entry.effect = try changed(old.effect, direction, capped: &capped)
        guard entry != old else {
            throw CLIProblem(capped ? "AT_LIMIT" : "CANNOT", subject: name, [
                capped ? L10n.t("cli.effect.atLimit.error", ["effect": name, "word": direction.rawValue])
                       : L10n.t("cli.effect.cannot.error", ["effect": name, "word": direction.rawValue, "type": kebab(old.effect.type)]),
                L10n.t("cli.effect.change.hint", ["name": name, "fields": fields(of: old.effect).map(kebab).joined(separator: " · ")])])
        }
        try write(name, entry, draft: &draft)
        if capped { draft.notes.append(L10n.t("cli.haptic.capped.status")) }
    }

    /// One step of a word: `earlier` / `later` move where it starts by one zone (a curve by one unit) — all of it or
    /// none, so its shape stays; `firmer` / `softer` move each strength by one, an inactive zone stays inactive.
    static func changed(_ effect: TriggerZoneEffect, _ direction: Direction, capped: inout Bool) throws -> TriggerZoneEffect {
        var o = effect.json
        let type = effect.type
        let positionRanges: [String: ClosedRange<Int>]
        let strengthRanges: [String: ClosedRange<Int>]
        switch type {
        case "feedback": positionRanges = ["position": 0...9]; strengthRanges = ["strength": 1...8]
        case "weapon": positionRanges = ["start": 2...7, "end": 3...8]; strengthRanges = ["strength": 1...8]
        case "vibration": positionRanges = ["position": 0...9]; strengthRanges = ["amplitude": 1...8]
        case "slope", "slopeDown": positionRanges = ["start": 0...8, "end": 1...9]; strengthRanges = ["startStrength": 1...8, "endStrength": 1...8]
        case "bow": positionRanges = ["start": 0...8, "end": 1...8]; strengthRanges = ["strength": 1...8, "snapForce": 1...8]
        case "galloping": positionRanges = ["start": 0...8, "end": 1...9]; strengthRanges = [:]
        case "machine": positionRanges = ["start": 0...8, "end": 1...9]; strengthRanges = ["amplitudeA": 1...7, "amplitudeB": 1...7]
        default: positionRanges = [:]; strengthRanges = [:]
        }
        let step = [.earlier, .softer].contains(direction) ? -1 : 1
        switch direction {
        case .earlier, .later:
            if let list = o["strengths"] as? [Int] ?? o["amplitudes"] as? [Int] {
                let key = o["strengths"] != nil ? "strengths" : "amplitudes"
                let moved = step < 0 ? Array(list.dropFirst()) + [list.last ?? 0] : [0] + list.dropLast()
                if step < 0, list.first != 0 { capped = true; return effect }
                if step > 0, list.last != list.dropLast().last { capped = true; return effect }
                o[key] = moved
            } else if let points = o["points"] as? [[String: Any]] {
                let xs = points.map { ($0["x"] as? Double) ?? 0 }
                guard xs.allSatisfy({ (0...10).contains($0 + Double(step)) }) else { capped = true; return effect }
                o["points"] = points.map { p in var p = p; p["x"] = ((p["x"] as? Double) ?? 0) + Double(step); return p }
            } else {
                guard !positionRanges.isEmpty else { return effect }
                guard positionRanges.allSatisfy({ key, range in range.contains(((o[key] as? Int) ?? 0) + step) }) else { capped = true; return effect }
                for key in positionRanges.keys { o[key] = ((o[key] as? Int) ?? 0) + step }
            }
        case .firmer, .softer:
            if let list = o["strengths"] as? [Int] ?? o["amplitudes"] as? [Int] {
                let key = o["strengths"] != nil ? "strengths" : "amplitudes"
                o[key] = list.map { v in
                    guard v > 0 else { return 0 }
                    let next = min(8, max(1, v + step)); if next == v { capped = true }; return next
                }
            } else if let points = o["points"] as? [[String: Any]] {
                o["points"] = points.map { p in
                    var p = p
                    let y = (p["y"] as? Double) ?? 0
                    guard y > 0 else { return p }
                    let next = min(8, max(1, y + Double(step))); if next == y { capped = true }
                    p["y"] = next
                    return p
                }
            } else {
                guard !strengthRanges.isEmpty else { return effect }
                for (key, range) in strengthRanges {
                    let v = (o[key] as? Int) ?? 0
                    guard v > 0 || key != "strength" else { continue }
                    let next = min(range.upperBound, max(range.lowerBound, v + step)); if next == v { capped = true }
                    o[key] = next
                }
            }
        }
        do { return try TriggerZoneEffect.parse(try CLICues.json(o), "effect") } catch { throw CLIHapticText.invalid(error, under: "effect") }
    }

    // MARK: rename, remove, use

    static func rename(_ words: [String], draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("trigger effect rename") }
        let c = draft.configuration
        let (old, entry) = try own(words[0], command: "trigger effect rename", in: c)
        let new = words[1]
        try CLIHapticText.checkName(new, kind: "effect")
        guard new != old else { throw CLIProblem("UNCHANGED", subject: old, [L10n.t("cli.unchanged.status")]) }
        guard new != "off", c.triggerEffects.library[new] == nil, !ConfigNames.shipped.triggerPresets.contains(new) else {
            throw CLIProblem("TAKEN", subject: new, [L10n.t("cli.effect.taken.error", ["effect": new])])
        }
        let users = CLIHapticText.users(ofEffect: old, in: c)
        try write(new, entry, draft: &draft) { doc in
            doc.set(["triggerEffects", "library", old], nil)
            for (use, effect) in c.triggerUses.referenced where effect == old { doc.set(["triggerUses", use], new) }
            for (side, value) in [("l2", c.triggerEffects.global.l2), ("r2", c.triggerEffects.global.r2)] where value == old {
                doc.set(["triggerEffects", "global", side], new)
            }
            for (app, resting) in c.triggerEffects.apps {
                for (side, value) in [("l2", resting.l2), ("r2", resting.r2)] where value == old { doc.set(["triggerEffects", "apps", app, side], new) }
            }
        }
        if !users.isEmpty { draft.notes.append(L10n.t("cli.cue.renamedUsers.status", ["count": users.count, "name": new])) }
    }

    static func remove(_ name: String?, draft: inout CLIDraft) throws {
        let c = draft.configuration
        let (name, _) = try own(name, command: "trigger effect remove", in: c)
        let users = CLIHapticText.users(ofEffect: name, in: c)
        guard users.isEmpty else {
            throw CLIProblem("IN_USE", subject: name, [L10n.t("cli.effect.inUse.error", ["effect": name, "list": users.joined(separator: " · ")]), L10n.t("cli.effect.inUse.hint")])
        }
        try draft.change { doc in
            doc.set(["triggerEffects", "library", name], nil)
            if (doc.value(at: ["triggerEffects", "library"]) as? [String: Any])?.isEmpty == true { doc.set(["triggerEffects", "library"], nil) }
        }
    }

    static func use(_ words: [String], draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("trigger use") }
        let c = draft.configuration
        guard let use = ConfigNames.shipped.triggerUse(words[0]) else {
            var lines = [L10n.t("cli.use.none.error", ["use": words[0]])]
            if let near = CLISpell.nearest(words[0], in: ConfigNames.shipped.triggerUses.map(\.name)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(L10n.t("cli.use.list.hint"))
            throw CLIProblem("NO_USE", subject: words[0], lines)
        }
        let effect = words[1].lowercased() == "default" ? use.effect : words[1]
        if effect != use.effect { _ = try find(effect, command: "trigger use", in: c) }
        guard c.triggerUses[use: use.name] != effect else {
            throw CLIProblem("UNCHANGED", subject: use.name, [L10n.t("cli.unchanged.status"), "  " + L10n.t("cli.use.line.status", ["use": use.name, "effect": effect])])
        }
        try draft.change { doc in doc.set(["triggerUses", use.name], effect == use.effect ? nil : effect) }
    }

    // MARK: try trigger

    static func tryTrigger(_ call: CLICall) throws -> CLIReply {
        var words = call.rest
        guard !words.isEmpty else { throw CLIProblem.usage("try trigger") }
        let name = words.removeFirst()
        let (_, found) = try find(name, command: "try trigger", in: call.current)
        var sides: Set<String>
        switch found {
        case .own(let entry): sides = entry.trigger == "both" ? ["L2", "R2"] : [entry.trigger]
        default: sides = ["L2", "R2"]
        }
        var sideWord: String?
        if let first = words.first, let given = ["l2": ["L2"], "r2": ["R2"], "both": ["L2", "R2"]][first.lowercased()] {
            sides = Set(given); sideWord = first.lowercased(); words.removeFirst()
        }
        var draft = CLIDraft(call.current), save: String?
        switch words.first?.lowercased() {
        case nil: save = nil
        case "set"?:
            try set([name] + words.dropFirst(), label: nil, file: nil, draft: &draft)
            save = "dsctl trigger effect set " + ([name] + words.dropFirst()).map(CLISpell.quoted).joined(separator: " ")
        case "change"?:
            try change([name] + words.dropFirst(), draft: &draft)
            save = "dsctl trigger effect change " + ([name] + words.dropFirst()).joined(separator: " ")
        default: throw CLIProblem.usage("try trigger")
        }
        let seconds = try call.args.values["--for"].map(trySeconds) ?? 8
        let effect = save == nil ? effectOf(found) : (draft.configuration.triggerEffects.library[name]?.effect ?? effectOf(found))
        let player = try call.service(CLITriggerTrying.self, for: L10n.t("cli.effect.try.label"))
        guard player.tryTrigger(effect, sides: sides, seconds: seconds) else {
            throw CLIProblem("NOT_PLAYED", subject: name, [L10n.t("cli.effect.try.notPlayed.error"), L10n.t("cli.effect.try.notPlayed.hint")])
        }
        let sideText = sides.sorted().joined(separator: " + ")
        var lines = [L10n.t("cli.effect.try.played.status", ["effect": name, "sides": sideText, "seconds": CLIText.number(seconds)])]
        if let save {
            lines += CLIChanges.lines(from: call.current, to: draft.configuration).map { "  " + $0 }
            lines.append(L10n.t("cli.haptic.notSaved.status", ["command": save]))
        } else if case .own = found {
            lines.append(L10n.t("cli.effect.try.next.hint", ["name": name]))
        } else if case .preset = found {
            lines.append(L10n.t("cli.effect.copy.hint", ["command": "dsctl trigger effect add my-" + name + " --like " + name]))
        }
        var data: [String: Any] = ["effect": name, "sides": sides.sorted(), "seconds": seconds, "played": true, "saved": false]
        if let sideWord { data["side"] = sideWord }
        return CLIReply(lines: lines, data: data)
    }
    /// `--for 8`, `8s`, `1500ms`: 1 to 30 seconds.
    static func trySeconds(_ text: String) throws -> Double {
        let t = text.lowercased()
        let v = t.hasSuffix("ms") ? Double(t.dropLast(2)).map { $0 / 1000 } : Double(t.hasSuffix("s") ? String(t.dropLast()) : t)
        guard let v, (1...30).contains(v) else {
            throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.effect.for.error", ["value": text])])
        }
        return v
    }

    // MARK: What a write says

    /// `trigger effect my-wall made: feedback · position 3 · strength 5`, `trigger effect my-wall: strength 5 → 6`,
    /// `trigger use safety-wall-right: confirm-wall → my-wall`.
    package static let describer = CLIChanges.Describer(claims: { path in
        (path.count >= 3 && path[0] == "triggerEffects" && path[1] == "library") || (path.count >= 1 && path[0] == "triggerUses")
    }, lines: { changes, a, b in
        var out: [String] = []
        let names = Set(changes.filter { $0.path[0] == "triggerEffects" }.map { $0.path[2] })
        var made = names.filter { a.triggerEffects.library[$0] == nil && b.triggerEffects.library[$0] != nil }
        var gone = names.filter { a.triggerEffects.library[$0] != nil && b.triggerEffects.library[$0] == nil }
        for old in gone.sorted() {
            if let new = made.sorted().first(where: { b.triggerEffects.library[$0] == a.triggerEffects.library[old] }) {
                out.append(L10n.t("cli.effect.renamed.status", ["old": old, "new": new])); made.remove(new); gone.remove(old)
            }
        }
        for name in made.sorted() {
            let entry = b.triggerEffects.library[name]!
            var said = summary(entry.effect)
            if entry.trigger != "both" { said += " · " + L10n.t("cli.effect.forSide.status", ["side": entry.trigger]) }
            if let label = entry.label { said += " · “" + label + "”" }
            out.append(L10n.t("cli.effect.made.status", ["effect": name, "summary": said]))
        }
        for name in gone.sorted() { out.append(L10n.t("cli.effect.removed.status", ["effect": name])) }
        for name in names.sorted() {
            guard let x = a.triggerEffects.library[name], let y = b.triggerEffects.library[name], x != y else { continue }
            if x.label != y.label { out.append(L10n.t("cli.effect.labelChange.status", ["effect": name, "before": x.label ?? "-", "after": y.label ?? "-"])) }
            if x.trigger != y.trigger { out.append(L10n.t("cli.effect.forChange.status", ["effect": name, "before": x.trigger, "after": y.trigger])) }
            guard x.effect != y.effect else { continue }
            if x.effect.type != y.effect.type {
                out.append(L10n.t("cli.effect.changed.status", ["effect": name, "list": summary(x.effect) + " → " + summary(y.effect)]))
                continue
            }
            let before = x.effect.json, after = y.effect.json
            let moved = fields(of: y.effect).compactMap { key -> String? in
                let p = before[key].map { text($0, key: key) } ?? "-", q = after[key].map { text($0, key: key) } ?? "-"
                return p == q ? nil : kebab(key) + " " + p + " → " + q
            }
            out.append(L10n.t("cli.effect.changed.status", ["effect": name, "list": moved.joined(separator: " · ")]))
        }
        for use in ConfigNames.shipped.triggerUses where a.triggerUses[use: use.name] != b.triggerUses[use: use.name] {
            out.append(L10n.t("cli.use.changed.status", ["use": use.name, "before": a.triggerUses[use: use.name], "after": b.triggerUses[use: use.name]]))
        }
        return out
    })
}
