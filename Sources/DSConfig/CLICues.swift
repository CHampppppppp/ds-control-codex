import Foundation
import VoiceCoil

/// AC-COVER B4: the voice-coil cues and materials in `dsctl` — every control point of a cue, the user's own cues made,
/// changed (by a point or by a word: `softer`, `shorter`), renamed and removed, the six materials and the user's own,
/// and `try cue`, which plays a change before it is saved. The rules are the file's (`Configuration+Haptics.swift`):
/// a write is checked by the validator, a built-in cue is copied before it is changed.

/// What only the App can do with a cue: play it on the controller.
package protocol CLICueTrying {
    /// Plays cue `name` as `haptics` defines it (a draft's, not saved), at the current feel and strength × `gain`, on
    /// the voice coils (USB or Bluetooth); false when nothing played.
    func playCue(_ name: String, gain: Double, haptics: Configuration.Haptics) -> Bool
}

package enum CLICues {
    static let commands: [CLICommand] = [
        .read("cues", "dsctl cues [word] [--page N]", options: ["--page"]) { c in cues(c.text, page: c.args.page, in: c.current) },
        .read("cue", "dsctl cue <name> [--page N]", options: ["--page"], most: 1) { c in try cue(c.rest.first, page: c.args.page, in: c.current) },
        .read("cue export", "dsctl cue export <name>", most: 1) { c in try export(c.rest.first, in: c.current) },
        .read("materials", "dsctl materials", most: 0) { c in materials(in: c.current) },
        .read("material", "dsctl material <name>", most: 1) { c in try material(c.rest.first, in: c.current) },
        .read("try cue", "dsctl try cue <name> [--gain G] [set <part> <values…> | change <word>] [--layer N]", options: ["--gain", "--layer"]) { c in
            try tryCue(c)
        },
        .edit("cue add", "dsctl cue add <name> [--like <cue> | --file <file>] [--name N] [--check]", options: ["--like", "--file", "--name"], most: 1) { c, draft in
            try add(c.rest.first, like: c.args.values["--like"], file: c.args.values["--file"] == nil ? nil : try CLIHapticText.file(c), label: c.args.name, draft: &draft)
        },
        .edit("cue set", "dsctl cue set <name> <part> <values…> … [--layer N] [--name N] [--file <file>] [--check]", options: ["--layer", "--name", "--file"]) { c, draft in
            try set(c.rest, layer: c.args.values["--layer"], label: c.args.name, file: c.args.values["--file"] == nil ? nil : try CLIHapticText.file(c), draft: &draft)
        },
        .edit("cue change", "dsctl cue change <name> <\(Direction.allCases.map(\.rawValue).joined(separator: "|"))> [--layer N] [--check]", options: ["--layer"], most: 2) { c, draft in
            try change(c.rest, layer: c.args.values["--layer"], draft: &draft)
        },
        .edit("cue rename", "dsctl cue rename <name> <new name> [--check]", most: 2) { c, draft in try rename(c.rest, draft: &draft) },
        .edit("cue remove", "dsctl cue remove <name> [--check]", most: 1) { c, draft in try remove(c.rest.first, draft: &draft) },
        .edit("material add", "dsctl material add <name> --like <material> [--check]", options: ["--like"], most: 1) { c, draft in
            try addMaterial(c.rest.first, like: c.args.values["--like"], draft: &draft)
        },
        .edit("material set", "dsctl material set <name> <field> <value> … [--check]") { c, draft in try setMaterial(c.rest, draft: &draft) },
        .edit("material remove", "dsctl material remove <name> [--check]", most: 1) { c, draft in try removeMaterial(c.rest.first, draft: &draft) },
    ]

    // MARK: Finding a cue

    enum Found {
        case own(HapticCueDefinition)
        /// Built in; nil when it is made in code, not of data.
        case builtIn(ShippedHaptics.Cue)
    }
    /// The cue a name gives: the user's, a built-in one, or a refusal that says what there is.
    static func find(_ name: String?, command: String, in c: Configuration) throws -> (name: String, found: Found) {
        guard let name, !name.isEmpty else { throw CLIProblem.usage(command) }
        if let own = c.haptics.cues[name] { return (name, .own(own)) }
        if let built = ShippedHaptics.shipped.cues[name] { return (name, .builtIn(built)) }
        if ConfigNames.shipped.cues.contains(name) {
            throw CLIProblem("TRIGGER_ONLY", subject: name, [L10n.t("cli.cue.triggerOnly.error", ["cue": name]), L10n.t("cli.cue.triggerOnly.hint", ["command": "dsctl trigger effect " + name])])
        }
        var lines = [L10n.t("cli.feel.noCue.error", ["cue": name])]
        if let near = CLISpell.nearest(name, in: c.haptics.cueNames) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.cue.list.hint"))
        throw CLIProblem("NO_CUE", subject: name, lines)
    }
    /// The user's own cue, or a refusal: a built-in one is copied first.
    static func own(_ name: String?, command: String, in c: Configuration) throws -> (name: String, cue: HapticCueDefinition) {
        let (name, found) = try find(name, command: command, in: c)
        switch found {
        case .own(let cue): return (name, cue)
        case .builtIn: throw CLIProblem("BUILT_IN", subject: name, [L10n.t("cli.cue.builtIn.error", ["cue": name]), copyHint(name)])
        }
    }
    static func copyHint(_ name: String) -> String {
        ShippedHaptics.shipped.cues[name]?.definition == nil
            ? L10n.t("cli.cue.notData.hint", ["command": "dsctl cue add my-" + name])
            : L10n.t("cli.cue.copy.hint", ["command": "dsctl cue add my-" + name + " --like " + name])
    }

    /// Writes a cue, checked by itself first so a refusal names the point it is about (`layers[0].envelope.amp[1].v`).
    static func write(_ name: String, _ cue: HapticCueDefinition, draft: inout CLIDraft, update: (inout ConfigDocument) -> Void = { _ in }) throws {
        let object = HapticCueJSON.cue(cue)
        do { _ = try HapticCueParser.cue(try json(object), "cue") } catch { throw CLIHapticText.invalid(error, under: "cue") }
        try draft.change { doc in doc.set(["haptics", "cues", name], object); update(&doc) }
    }
    /// A Foundation object as the configuration's JSON (to go through the same parser as the file).
    static func json(_ object: Any) throws -> Configuration.JSON {
        var parser = try Configuration.Parser(try JSONSerialization.data(withJSONObject: object))
        return try parser.parse()
    }

    // MARK: cues

    static func cues(_ word: String, page: Int?, in c: Configuration) -> CLIReply {
        struct Row { let name: String; let own: Bool; let text: String }
        var rows: [Row] = c.haptics.cues.sorted(by: { $0.key < $1.key }).map { name, cue in
            let users = CLIHapticText.users(ofCue: name, in: c).count
            return Row(name: name, own: true, text: [cue.label, CLIHapticText.summary(cue, in: c.haptics),
                                                     users == 0 ? L10n.t("cli.cue.unused.status") : L10n.t("cli.cue.usedCount.status", ["count": users])].compactMap { $0 }.joined(separator: " · "))
        }
        rows += ShippedHaptics.shipped.cues.sorted(by: { $0.key < $1.key }).map { name, cue in
            Row(name: name, own: false, text: [L10n.t("cli.cue.builtIn.status"), kindWords(cue), "\(cue.milliseconds)ms",
                                              cue.definition == nil ? nil : L10n.t("cli.cue.copyable.status")].compactMap { $0 }.joined(separator: " · "))
        }
        let found = rows.filter { CLILists.matches(word, [$0.name, $0.text]) }
        let command = "dsctl cues" + (word.isEmpty ? "" : " " + CLISpell.quoted(word))
        let (slice, more) = CLIText.page(found, page: page, command: command)
        var lines = [L10n.t("cli.cues.title.status", ["own": c.haptics.cues.count, "builtIn": ShippedHaptics.shipped.cues.count]), ""]
        lines += CLIText.columns(slice.map { [$0.name, $0.text] }, indent: "  ")
        lines += CLILists.footer(found.count, shown: slice.count, word: word, command: "dsctl cues", page: page, footer: more)
        lines.append(L10n.t("cli.cues.use.hint"))
        return CLIReply(lines: lines, data: ["cues": slice.map { ["name": $0.name, "own": $0.own] }, "count": found.count])
    }
    static func kindWords(_ cue: ShippedHaptics.Cue) -> String {
        cue.kind == "preset" ? L10n.t("cli.cue.preset.status") : L10n.t("cli.cue.grains.status")
    }

    // MARK: cue

    static func cue(_ name: String?, page: Int?, in c: Configuration) throws -> CLIReply {
        guard name != nil else { throw CLIProblem("USAGE", subject: "cue", [L10n.t("cli.cue.which.error"), CLIHelp.usageLine("cue"), L10n.t("cli.cue.list.hint")]) }
        let (name, found) = try find(name, command: "cue", in: c)
        var head: [String] = [], body: [String] = [], data: [String: Any] = ["name": name]
        let users = users(of: name, in: c)
        switch found {
        case .own(let cue):
            head.append(L10n.t("cli.cue.own.status", ["cue": name, "label": cue.label.map { " “" + $0 + "”" } ?? "", "summary": CLIHapticText.summary(cue, in: c.haptics)]))
            body = cue.layers.enumerated().flatMap { layerLines($1, index: $0 + 1, layers: cue.layers.count) }
            data["own"] = true; data["cue"] = HapticCueJSON.cue(cue)
        case .builtIn(let built):
            head.append(L10n.t("cli.cue.shipped.status", ["cue": name, "kind": kindWords(built), "ms": built.milliseconds]))
            if let cue = built.definition {
                body = cue.layers.enumerated().flatMap { layerLines($1, index: $0 + 1, layers: cue.layers.count) }
                data["cue"] = HapticCueJSON.cue(cue)
            } else {
                body = ["  " + L10n.t("cli.cue.inCode.status")]
            }
            data["own"] = false
        }
        head.append("  " + (users.isEmpty ? L10n.t("cli.cue.playedByNone.status") : L10n.t("cli.cue.playedBy.status", ["list": users.joined(separator: " · ")])))
        data["usedBy"] = users
        let (slice, more) = CLIText.page(body, page: page, command: "dsctl cue " + name)
        var lines = head + Array(slice)
        if let more { lines.append(more) }
        switch found {
        case .own: lines.append(L10n.t("cli.cue.change.hint", ["name": name]))
        case .builtIn: lines.append(copyHint(name))
        }
        lines.append(L10n.t("cli.cue.try.hint", ["command": "dsctl try cue " + name]))
        return CLIReply(lines: lines, data: data)
    }
    /// Who plays a cue now: the events that play it (by default or by choice) and the feels that name it.
    static func users(of name: String, in c: Configuration) -> [String] {
        let byDefault = ConfigNames.shipped.events.filter { $0.value == name && c.haptics.events[$0.key]?.cue == nil }.keys.sorted()
            .map { L10n.t("cli.cue.usedDefault.status", ["event": $0]) }
        return byDefault + CLIHapticText.users(ofCue: name, in: c)
    }

    /// One layer's every control point, as `cue set` takes them back.
    static func layerLines(_ layer: HapticCueLayer, index: Int, layers: Int) -> [String] {
        let n = CLIText.number, ms = CLIHapticText.ms
        var meta = [L10n.t("cli.cue.layer.status", ["index": index, "kind": CLIHapticText.kind(layer)])]
        if layer.at != 0 { meta.append(L10n.t("cli.cue.at.status", ["time": ms(layer.at)])) }
        if layer.followPan { meta.append(L10n.t("cli.cue.followPan.status")) }
        if layer.muted { meta.append(L10n.t("cli.cue.muted.status")) }
        if layer.seed != 1 { meta.append("seed \(layer.seed)") }
        var out = [meta.joined(separator: " · ")]
        func rows(_ items: [String]) { out += items.enumerated().map { "  \($0 + 1)  " + $1 } }
        switch layer.content {
        case .envelope(let e):
            out.append("  amp (" + L10n.t("cli.cue.ampKey.label") + ")  " + e.amp.map { ms($0.t) + ":" + n($0.v) + ($0.bend == 1 ? "" : ":" + n($0.bend)) }.joined(separator: " "))
            out.append("  freq (" + L10n.t("cli.cue.freqKey.label") + ")  " + e.freq.map { ms($0.t) + ":" + n($0.hz) }.joined(separator: " "))
            out.append("  harmonics  " + e.harmonics.map(n).joined(separator: " "))
            out.append("  noise " + n(e.noise) + " · pan " + n(e.pan))
        case .grains(let grains):
            rows(grains.map { g in
                var p = ["freq " + n(g.freq) + (g.freqEnd.map { "→" + n($0) } ?? "") + "Hz", ms(g.duration)]
                if let a = g.attack { p.append("attack " + ms(a)) }
                p += ["decay " + ms(g.decay), "level " + n(g.amp), "pan " + n(g.pan)]
                if let v = g.noise { p.append("noise " + n(v)) }
                if let v = g.partial { p.append("partial ×" + n(v)) }
                if let v = g.delay, v != 0 { p.append("at " + ms(v)) }
                return p.joined(separator: " · ")
            })
        case .hits(let hits):
            rows(hits.map { h in
                var p = [h.kind.rawValue + (h.material.map { " " + $0 } ?? ""), "level " + n(h.amp), "pan " + n(h.pan)]
                if h.pitch != 1 { p.append("pitch ×" + n(h.pitch)) }
                if h.delay != 0 { p.append("at " + ms(h.delay)) }
                return p.joined(separator: " · ")
            })
        case .pulses(let pulses):
            rows(pulses.map { "at " + n($0.atMS) + "ms · " + n($0.durationMS) + "ms · strong \($0.strong) · weak \($0.weak)" })
        case .clip(let clip):
            out.append("  " + [clip.name, ms(clip.duration), "drive " + n(clip.gain), "attack " + ms(clip.attack),
                               "release " + ms(clip.release) + (clip.releaseCurve == 1 ? "" : " (curve " + n(clip.releaseCurve) + ")"),
                               "pan " + n(clip.panStart) + "→" + n(clip.panEnd)].joined(separator: " · "))
            switch clip.source {
            case let .tone(wave, a, b, rate, depth):
                out.append("  tone " + wave.rawValue + " · " + n(a) + "→" + n(b) + "Hz" + (depth == 0 ? "" : " · am " + n(rate) + "Hz depth " + n(depth)))
            case let .noise(a, b, q, rate, depth):
                out.append("  noise " + n(a) + "→" + n(b) + "Hz · q " + n(q) + (depth == 0 ? "" : " · am " + n(rate) + "Hz depth " + n(depth)))
            case let .pulses(grain, material, a, b, jitter, spread, doublet, pitch):
                out.append("  pulses " + grain.rawValue + " " + material.rawValue + " · " + n(a) + "→" + n(b) + "/s · jitter " + n(jitter)
                           + " · spread " + n(spread) + (doublet ? " · doublet" : "") + (pitch == 1 ? "" : " · pitch ×" + n(pitch)))
            }
        case let .asset(path, gain):
            out.append("  " + path + (gain == 1 ? "" : " · gain " + n(gain)))
        }
        return out
    }

    static func export(_ name: String?, in c: Configuration) throws -> CLIReply {
        let (name, found) = try find(name, command: "cue export", in: c)
        let cue: HapticCueDefinition
        switch found {
        case .own(let own): cue = own
        case .builtIn(let built):
            guard let definition = built.definition else {
                throw CLIProblem("NOT_DATA", subject: name, [L10n.t("cli.cue.notData.error", ["cue": name])])
            }
            cue = definition
        }
        let object = HapticCueJSON.cue(cue)
        return CLIReply(lines: CLIHapticText.pretty(object).components(separatedBy: "\n"), data: ["name": name, "cue": object])
    }

    // MARK: cue add

    /// A plain tap to start from: up in 3 ms, a natural fall to nothing by 120 ms, 170 Hz gliding to 110.
    static let starting = HapticCueDefinition(label: nil, layers: [HapticCueLayer(content: .envelope(HapticEnvelope(
        amp: [.init(t: 0, v: 0), .init(t: 0.003, v: 1), .init(t: 0.12, v: 0, bend: 3)], freq: [.init(t: 0, hz: 170), .init(t: 0.12, hz: 110)])))])

    static func add(_ name: String?, like: String?, file: Configuration.JSON?, label: String?, draft: inout CLIDraft) throws {
        guard let name else { throw CLIProblem.usage("cue add") }
        let c = draft.configuration
        try CLIHapticText.checkName(name, kind: "cue")
        if c.haptics.cues[name] != nil || ConfigNames.shipped.cues.contains(name) {
            throw CLIProblem("TAKEN", subject: name, [L10n.t("cli.cue.taken.error", ["cue": name]),
                                                      c.haptics.cues[name] != nil ? L10n.t("cli.cue.takenOwn.hint", ["name": name]) : L10n.t("cli.cue.takenBuiltIn.hint")])
        }
        guard like == nil || file == nil else { throw CLIProblem("USAGE", subject: "cue add", [L10n.t("cli.cue.likeOrFile.error"), CLIHelp.usageLine("cue add")]) }
        var cue = starting
        if let like {
            switch try find(like, command: "cue add", in: c).found {
            case .own(let own): cue = own; cue.label = nil
            case .builtIn(let built):
                guard let definition = built.definition else {
                    let copyable = ShippedHaptics.shipped.cues.filter { $0.value.definition != nil }.keys.sorted()
                    throw CLIProblem("NOT_DATA", subject: like, [L10n.t("cli.cue.notData.error", ["cue": like]), L10n.t("cli.cue.copyable.hint", ["list": copyable.prefix(12).joined(separator: " · ")])])
                }
                cue = definition
            }
        } else if let file {
            do { cue = try HapticCueParser.cue(file, "file") } catch { throw CLIHapticText.invalid(error, under: "file") }
        }
        if let label { cue.label = label }
        try write(name, cue, draft: &draft)
        draft.notes.append(L10n.t("cli.cue.nothingPlays.status", ["name": name]))
    }

    // MARK: cue set

    static let envelopeParts: Set<String> = ["amp", "freq", "harmonics", "noise", "pan"]
    static let layerParts: Set<String> = ["at", "muted", "follow-pan", "seed"]

    static func set(_ words: [String], layer: String?, label: String?, file: Configuration.JSON?, draft: inout CLIDraft) throws {
        let (name, old) = try own(words.first, command: "cue set", in: draft.configuration)
        let parts = try CLIHapticText.parts(Array(words.dropFirst()), envelopeParts.union(layerParts))
        guard !parts.isEmpty || label != nil || file != nil else {
            throw CLIProblem("USAGE", subject: "cue set", [L10n.t("cli.cue.setWhat.error"), CLIHelp.usageLine("cue set"),
                                                           L10n.t("cli.haptic.parts.hint", ["list": envelopeParts.union(layerParts).sorted().joined(separator: " · ")])])
        }
        var cue = old
        if let file {
            guard parts.isEmpty else { throw CLIProblem("USAGE", subject: "--file", [L10n.t("cli.cue.fileAlone.error"), CLIHelp.usageLine("cue set")]) }
            do { cue = try HapticCueParser.cue(file, "file") } catch { throw CLIHapticText.invalid(error, under: "file") }
            if cue.label == nil { cue.label = old.label }
        }
        if !parts.isEmpty {
            let index = try which(layer, of: cue, name: name, envelope: parts.contains { envelopeParts.contains($0.name) })
            for part in parts { try apply(part, to: &cue.layers[index], index: index + 1, name: name) }
        }
        if let label { cue.label = label }
        guard cue != old else {
            throw CLIProblem("UNCHANGED", subject: name, [L10n.t("cli.unchanged.status"), "  " + L10n.t("cli.cue.line.status", ["cue": name, "summary": CLIHapticText.summary(old, in: draft.configuration.haptics)])])
        }
        try write(name, cue, draft: &draft)
    }
    /// The layer a part goes to: `--layer N`, the only one, or the only envelope for an envelope's part.
    static func which(_ layer: String?, of cue: HapticCueDefinition, name: String, envelope: Bool) throws -> Int {
        if let layer {
            guard let n = Int(layer), (1...cue.layers.count).contains(n) else {
                throw CLIProblem("BAD_VALUE", subject: layer, [L10n.t("cli.cue.noLayer.error", ["layer": layer, "cue": name, "count": cue.layers.count])])
            }
            return n - 1
        }
        if cue.layers.count == 1 { return 0 }
        let envelopes = cue.layers.indices.filter { if case .envelope = cue.layers[$0].content { return true }; return false }
        if envelope, envelopes.count == 1 { return envelopes[0] }
        throw CLIProblem("USAGE", subject: "--layer", [L10n.t("cli.cue.whichLayer.error", ["cue": name, "count": cue.layers.count]), L10n.t("cli.cue.whichLayer.hint", ["command": "dsctl cue " + name])])
    }
    static func apply(_ part: (name: String, values: [String]), to layer: inout HapticCueLayer, index: Int, name: String) throws {
        func one() throws -> String {
            guard part.values.count == 1 else { throw CLIProblem("USAGE", subject: part.name, [L10n.t("cli.cue.oneValue.error", ["part": part.name])]) }
            return part.values[0]
        }
        func number(_ text: String, _ what: String, unit: String? = nil) throws -> Double {
            guard let v = CLIHapticText.number(text, unit: unit) else { throw CLIHapticText.bad(text, what) }
            return v
        }
        // Times are written in ms, so the longest a cue may be is said in ms too.
        func time(_ text: String) throws -> Double {
            guard let v = CLIHapticText.seconds(text) else { throw CLIHapticText.bad(text, L10n.t("cli.haptic.time.label")) }
            guard (0...HapticLimits.cueSeconds).contains(v) else {
                throw CLIProblem("INVALID", subject: part.name, [L10n.t("cli.haptic.timeRange.error", ["field": part.name, "low": "0ms", "high": CLIHapticText.ms(HapticLimits.cueSeconds)])])
            }
            return v
        }
        switch part.name {
        case "at": layer.at = try time(try one())
        case "muted": layer.muted = try CLIHapticText.toggle(try one())
        case "follow-pan": layer.followPan = try CLIHapticText.toggle(try one())
        case "seed":
            guard let seed = Int(try one()) else { throw CLIHapticText.bad(part.values[0], "seed") }
            layer.seed = seed
        default:
            guard case .envelope(var e) = layer.content else {
                throw CLIProblem("NOT_ENVELOPE", subject: part.name, [L10n.t("cli.cue.notEnvelope.error", ["layer": index, "kind": CLIHapticText.kind(layer), "part": part.name]),
                                                                       L10n.t("cli.cue.notEnvelope.hint", ["name": name])])
            }
            guard !part.values.isEmpty else { throw CLIProblem("USAGE", subject: part.name, [L10n.t("cli.cue.noValues.error", ["part": part.name])]) }
            switch part.name {
            case "amp":
                e.amp = try part.values.map { token in
                    let f = token.split(separator: ":").map(String.init)
                    guard (2...3).contains(f.count) else { throw CLIHapticText.bad(token, L10n.t("cli.cue.ampKey.label")) }
                    return .init(t: try time(f[0]), v: try number(f[1], "level"), bend: f.count == 3 ? try number(f[2], "bend") : 1)
                }
            case "freq":
                e.freq = try part.values.map { token in
                    let f = token.split(separator: ":").map(String.init)
                    guard f.count == 2 else { throw CLIHapticText.bad(token, L10n.t("cli.cue.freqKey.label")) }
                    return .init(t: try time(f[0]), hz: try number(f[1], "Hz", unit: "hz"))
                }
            case "harmonics": e.harmonics = try part.values.map { try number($0, "harmonic") }
            case "noise": e.noise = try number(try one(), "noise")
            default: e.pan = try number(try one(), "pan")
            }
            layer.content = .envelope(e)
        }
    }

    // MARK: cue change

    enum Direction: String, CaseIterable { case shorter, longer, softer, stronger, lower, higher, smoother, grainier }

    static func change(_ words: [String], layer: String?, draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("cue change") }
        let (name, old) = try own(words[0], command: "cue change", in: draft.configuration)
        guard let direction = Direction(rawValue: words[1].lowercased()) else {
            var lines = [L10n.t("cli.cue.noDirection.error", ["word": words[1]])]
            if let near = CLISpell.nearest(words[1].lowercased(), in: Direction.allCases.map(\.rawValue)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(CLIHelp.usageLine("cue change"))
            throw CLIProblem("BAD_VALUE", subject: words[1], lines)
        }
        let only = try layer.map { try which($0, of: old, name: name, envelope: false) }
        var cue = old, capped = false
        for i in cue.layers.indices where only == nil || only == i { capped = changed(&cue.layers[i], direction, scaleAt: only == nil) || capped }
        guard cue != old else {
            throw CLIProblem("CANNOT", subject: name, [L10n.t("cli.cue.cannot.error", ["cue": name, "word": direction.rawValue, "kinds": old.layers.map(CLIHapticText.kind).joined(separator: ", ")]),
                                                       L10n.t("cli.cue.cannot.hint", ["name": name])])
        }
        if direction == .longer, let s = CLIHapticText.seconds(cue, in: draft.configuration.haptics), s > HapticLimits.cueSeconds + 1e-9 {
            throw CLIProblem("TOO_LONG", subject: name, [L10n.t("cli.cue.tooLong.error", ["cue": name, "length": CLIHapticText.ms(s), "max": CLIHapticText.ms(HapticLimits.cueSeconds)])])
        }
        try write(name, cue, draft: &draft)
        if capped { draft.notes.append(L10n.t("cli.haptic.capped.status")) }
    }

    /// One step of a word on a layer: times ×0.8 / ×1.25, levels ×0.8 / ×1.25, pitch ×0.8 / ×1.25, noise ∓0.15. True
    /// when a value stopped at its limit.
    static func changed(_ layer: inout HapticCueLayer, _ direction: Direction, scaleAt: Bool) -> Bool {
        var capped = false
        func fit(_ v: Double, _ range: ClosedRange<Double>) -> Double {
            let f = min(range.upperBound, max(range.lowerBound, v))
            if f != v { capped = true }
            return (f * 1e6).rounded() / 1e6
        }
        let L = HapticLimits.self, E = HapticEnvelope.self
        let factor: Double = [.shorter, .softer, .lower].contains(direction) ? 0.8 : 1.25
        let noiseStep: Double = direction == .smoother ? -0.15 : 0.15
        switch direction {
        case .shorter, .longer:
            if scaleAt { layer.at = fit(layer.at * factor, 0...L.cueSeconds) }
            switch layer.content {
            case .envelope(var e):
                e.amp = e.amp.map { .init(t: fit($0.t * factor, 0...L.cueSeconds), v: $0.v, bend: $0.bend) }
                e.freq = e.freq.map { .init(t: fit($0.t * factor, 0...L.cueSeconds), hz: $0.hz) }
                layer.content = .envelope(e)
            case .grains(let grains):
                layer.content = .grains(grains.map { g in
                    var g = g
                    g.duration = fit(g.duration * factor, L.grainDuration); g.decay = fit(g.decay * factor, L.decay)
                    g.attack = g.attack.map { fit($0 * factor, L.attack) }; g.delay = g.delay.map { fit($0 * factor, 0...L.cueSeconds) }
                    return g
                })
            case .hits(let hits): layer.content = .hits(hits.map { h in var h = h; h.delay = fit(h.delay * factor, 0...L.cueSeconds); return h })
            case .pulses(let pulses):
                layer.content = .pulses(pulses.map { HapticPulse(atMS: fit($0.atMS * factor, 0...L.cueSeconds * 1000), durationMS: fit($0.durationMS * factor, 1...L.cueSeconds * 1000), strong: $0.strong, weak: $0.weak) })
            case .clip(var clip):
                clip.duration = fit(clip.duration * factor, L.clipDuration)
                clip.attack = fit(clip.attack * factor, L.clipEnvelope); clip.release = fit(clip.release * factor, L.clipEnvelope)
                layer.content = .clip(clip)
            case .asset: break
            }
        case .softer, .stronger:
            switch layer.content {
            case .envelope(var e): e.amp = e.amp.map { .init(t: $0.t, v: fit($0.v * factor, E.value), bend: $0.bend) }; layer.content = .envelope(e)
            case .grains(let grains): layer.content = .grains(grains.map { g in var g = g; g.amp = fit(g.amp * factor, L.amp); return g })
            case .hits(let hits): layer.content = .hits(hits.map { h in var h = h; h.amp = fit(h.amp * factor, L.amp); return h })
            case .pulses(let pulses):
                layer.content = .pulses(pulses.map { p in
                    HapticPulse(atMS: p.atMS, durationMS: p.durationMS, strong: UInt8(fit((Double(p.strong) * factor).rounded(), 0...255)), weak: UInt8(fit((Double(p.weak) * factor).rounded(), 0...255)))
                })
            case .clip(var clip): clip.gain = fit(clip.gain * factor, L.clipGain); layer.content = .clip(clip)
            case let .asset(path, gain): layer.content = .asset(path, gain: fit(gain * factor, L.gain))
            }
        case .lower, .higher:
            switch layer.content {
            case .envelope(var e): e.freq = e.freq.map { .init(t: $0.t, hz: fit($0.hz * factor, E.hz)) }; layer.content = .envelope(e)
            case .grains(let grains):
                layer.content = .grains(grains.map { g in var g = g; g.freq = fit(g.freq * factor, L.freq); g.freqEnd = g.freqEnd.map { fit($0 * factor, L.freq) }; return g })
            case .hits(let hits): layer.content = .hits(hits.map { h in var h = h; h.pitch = fit(h.pitch * factor, L.pitch); return h })
            case .clip(var clip):
                switch clip.source {
                case let .tone(wave, a, b, rate, depth): clip.source = .tone(wave: wave, freqStart: fit(a * factor, L.freq), freqEnd: fit(b * factor, L.freq), amRate: rate, amDepth: depth)
                case let .noise(a, b, q, rate, depth): clip.source = .noise(freqStart: fit(a * factor, L.freq), freqEnd: fit(b * factor, L.freq), q: q, amRate: rate, amDepth: depth)
                case let .pulses(grain, material, a, b, jitter, spread, doublet, pitch):
                    clip.source = .pulses(grain: grain, material: material, rateStart: a, rateEnd: b, jitter: jitter, spread: spread, doublet: doublet, pitch: fit(pitch * factor, L.pitch))
                }
                layer.content = .clip(clip)
            case .pulses, .asset: break
            }
        case .smoother, .grainier:
            switch layer.content {
            case .envelope(var e): e.noise = fit(e.noise + noiseStep, L.unit); layer.content = .envelope(e)
            case .grains(let grains):
                layer.content = .grains(grains.map { g in
                    var g = g
                    if g.noise != nil || direction == .grainier { g.noise = fit((g.noise ?? 0) + noiseStep, L.unit) }
                    if g.noise == 0 { g.noise = nil }
                    return g
                })
            default: break
            }
        }
        return capped
    }

    // MARK: cue rename, cue remove

    static func rename(_ words: [String], draft: inout CLIDraft) throws {
        guard words.count == 2 else { throw CLIProblem.usage("cue rename") }
        let c = draft.configuration
        let (old, cue) = try own(words[0], command: "cue rename", in: c)
        let new = words[1]
        try CLIHapticText.checkName(new, kind: "cue")
        guard new != old else { throw CLIProblem("UNCHANGED", subject: old, [L10n.t("cli.unchanged.status")]) }
        guard c.haptics.cues[new] == nil, !ConfigNames.shipped.cues.contains(new) else {
            throw CLIProblem("TAKEN", subject: new, [L10n.t("cli.cue.taken.error", ["cue": new])])
        }
        let users = CLIHapticText.users(ofCue: old, in: c)
        try write(new, cue, draft: &draft) { doc in
            doc.set(["haptics", "cues", old], nil)
            for (event, setting) in c.haptics.events where setting.cue == old { doc.set(["haptics", "events", event, "cue"], new) }
            for (place, feel) in c.haptics.bindings where feel.cue == old { doc.set(["haptics", "bindings", place, "cue"], new) }
            for (app, table) in c.haptics.appBindings {
                for (place, feel) in table where feel.cue == old { doc.set(["haptics", "appBindings", app, place, "cue"], new) }
            }
        }
        if !users.isEmpty { draft.notes.append(L10n.t("cli.cue.renamedUsers.status", ["count": users.count, "name": new])) }
    }

    static func remove(_ name: String?, draft: inout CLIDraft) throws {
        let c = draft.configuration
        let (name, _) = try own(name, command: "cue remove", in: c)
        let users = CLIHapticText.users(ofCue: name, in: c)
        guard users.isEmpty else {
            throw CLIProblem("IN_USE", subject: name, [L10n.t("cli.cue.inUse.error", ["cue": name, "list": users.joined(separator: " · ")]), L10n.t("cli.cue.inUse.hint")])
        }
        try draft.change { doc in
            doc.set(["haptics", "cues", name], nil)
            if (doc.value(at: ["haptics", "cues"]) as? [String: Any])?.isEmpty == true { doc.set(["haptics", "cues"], nil) }
        }
    }

    // MARK: try cue

    /// `try cue <name> [--gain G] [set …|change …]`: plays the cue on the controller; with `set` or `change`, the
    /// changed cue, which is not saved.
    static func tryCue(_ call: CLICall) throws -> CLIReply {
        let words = call.rest
        guard let name = words.first else { throw CLIProblem.usage("try cue") }
        var draft = CLIDraft(call.current)
        let tail = Array(words.dropFirst()), save: String?
        switch tail.first?.lowercased() {
        case nil: _ = try find(name, command: "try cue", in: call.current); save = nil
        case "set"?:
            try set([name] + tail.dropFirst(), layer: call.args.values["--layer"], label: nil, file: nil, draft: &draft)
            save = "dsctl cue set " + ([name] + tail.dropFirst()).map(CLISpell.quoted).joined(separator: " ") + (call.args.values["--layer"].map { " --layer " + $0 } ?? "")
        case "change"?:
            try change([name] + tail.dropFirst(), layer: call.args.values["--layer"], draft: &draft)
            save = "dsctl cue change " + ([name] + tail.dropFirst()).joined(separator: " ") + (call.args.values["--layer"].map { " --layer " + $0 } ?? "")
        default: throw CLIProblem.usage("try cue")
        }
        let gain = try call.args.values["--gain"].map(CLIFeels.gain) ?? 1
        let player = try call.service(CLICueTrying.self, for: L10n.t("cli.cue.try.label"))
        guard player.playCue(name, gain: gain, haptics: draft.configuration.haptics) else {
            throw CLIProblem("NOT_PLAYED", subject: name, [L10n.t("cli.feel.try.notPlayed.error"), L10n.t("cli.feel.try.notPlayed.hint")])
        }
        var lines = [L10n.t("cli.cue.try.played.status", ["cue": name + (gain == 1 ? "" : " ×" + CLIText.number(gain))])]
        if let save {
            lines += CLIChanges.lines(from: call.current, to: draft.configuration).map { "  " + $0 }
            lines.append(L10n.t("cli.haptic.notSaved.status", ["command": save]))
        } else if call.current.haptics.cues[name] != nil {
            lines.append(L10n.t("cli.cue.try.next.hint", ["name": name]))
        } else {
            lines.append(copyHint(name))
        }
        return CLIReply(lines: lines, data: ["cue": name, "played": true, "saved": false, "gain": gain])
    }

    // MARK: Materials

    static let materialFields = ["freq", "freq-end", "decay", "noise", "partial", "length"]
    static func materialWords(_ m: HapticMaterial) -> String {
        let n = CLIText.number
        return ["freq " + n(m.freq) + "→" + n(m.freqEnd) + "Hz", "decay " + CLIHapticText.ms(m.decay), "noise " + n(m.noise),
                m.partial.map { "partial ×" + n($0) } ?? "partial none", "length " + CLIHapticText.ms(m.duration)].joined(separator: " · ")
    }
    /// Each field `material set` takes, as it shows: a change line names only those that moved.
    static func materialParts(_ m: HapticMaterial) -> [(name: String, value: String)] {
        let n = CLIText.number
        return [("freq", n(m.freq) + "Hz"), ("freq-end", n(m.freqEnd) + "Hz"), ("decay", CLIHapticText.ms(m.decay)), ("noise", n(m.noise)),
                ("partial", m.partial.map { "×" + n($0) } ?? "none"), ("length", CLIHapticText.ms(m.duration))]
    }
    static func materials(in c: Configuration) -> CLIReply {
        let builtIn = Material.allCases.map(\.rawValue), own = c.haptics.materials.keys.filter { HapticMaterial.builtIn[$0] == nil }.sorted()
        let all = c.haptics.allMaterials
        let rows = (builtIn + own).map { name -> [String] in
            var tags = [HapticMaterial.builtIn[name] == nil ? L10n.t("cli.material.own.status") : L10n.t("cli.cue.builtIn.status")]
            if HapticMaterial.builtIn[name] != nil, let changed = c.haptics.materials[name], changed != HapticMaterial.builtIn[name] { tags.append(L10n.t("cli.material.changed.status")) }
            if c.haptics.feel == name { tags.append(L10n.t("cli.material.theFeel.status")) }
            return [name, tags.joined(separator: " · "), materialWords(all[name]!)]
        }
        var lines = [L10n.t("cli.materials.title.status", ["count": rows.count, "feel": c.haptics.feel]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines.append(L10n.t("cli.materials.use.hint"))
        return CLIReply(lines: lines, data: ["materials": all.mapValues(HapticCueJSON.material), "feel": c.haptics.feel])
    }
    static func findMaterial(_ name: String?, command: String, in c: Configuration) throws -> (name: String, material: HapticMaterial) {
        guard let name, !name.isEmpty else { throw CLIProblem.usage(command) }
        guard let material = c.haptics.allMaterials[name] else {
            var lines = [L10n.t("cli.material.none.error", ["material": name])]
            if let near = CLISpell.nearest(name, in: c.haptics.allMaterials.keys.sorted()) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(L10n.t("cli.material.list.hint"))
            throw CLIProblem("NO_MATERIAL", subject: name, lines)
        }
        return (name, material)
    }
    static func material(_ name: String?, in c: Configuration) throws -> CLIReply {
        let (name, m) = try findMaterial(name, command: "material", in: c)
        let users = CLIHapticText.users(ofMaterial: name, in: c), builtIn = HapticMaterial.builtIn[name]
        var lines = [L10n.t(builtIn == nil ? "cli.material.ownLine.status" : "cli.material.builtInLine.status", ["material": name, "fields": materialWords(m)])]
        if let builtIn, builtIn != m { lines.append("  " + L10n.t("cli.material.shipped.status", ["fields": materialWords(builtIn)])) }
        lines.append("  " + (users.isEmpty ? L10n.t("cli.cue.playedByNone.status") : L10n.t("cli.cue.playedBy.status", ["list": users.joined(separator: " · ")])))
        lines.append(L10n.t("cli.material.change.hint", ["name": name, "fields": materialFields.joined(separator: " · ")]))
        return CLIReply(lines: lines, data: ["name": name, "material": HapticCueJSON.material(m), "builtIn": builtIn != nil, "usedBy": users])
    }
    static func writeMaterial(_ name: String, _ m: HapticMaterial?, draft: inout CLIDraft) throws {
        let object = m.map(HapticCueJSON.material)
        if let object {
            do { _ = try HapticCueParser.material(try json(object), "material") } catch { throw CLIHapticText.invalid(error, under: "material") }
        }
        try draft.change { doc in
            doc.set(["haptics", "materials", name], object)
            if (doc.value(at: ["haptics", "materials"]) as? [String: Any])?.isEmpty == true { doc.set(["haptics", "materials"], nil) }
        }
    }
    static func addMaterial(_ name: String?, like: String?, draft: inout CLIDraft) throws {
        guard let name else { throw CLIProblem.usage("material add") }
        let c = draft.configuration
        try CLIHapticText.checkName(name, kind: "material")
        guard c.haptics.allMaterials[name] == nil else {
            throw CLIProblem("TAKEN", subject: name, [L10n.t("cli.material.taken.error", ["material": name]), L10n.t("cli.material.takenHint.hint", ["name": name])])
        }
        guard let like else { throw CLIProblem("USAGE", subject: "--like", [L10n.t("cli.material.like.error"), CLIHelp.usageLine("material add")]) }
        let (_, source) = try findMaterial(like, command: "material add", in: c)
        try writeMaterial(name, source, draft: &draft)
        draft.notes.append(L10n.t("cli.material.made.status", ["name": name]))
    }
    static func setMaterial(_ words: [String], draft: inout CLIDraft) throws {
        let c = draft.configuration
        var (name, m) = try findMaterial(words.first, command: "material set", in: c)
        let pairs = Array(words.dropFirst())
        guard !pairs.isEmpty, pairs.count % 2 == 0 else {
            throw CLIProblem("USAGE", subject: "material set", [L10n.t("cli.material.pairs.error"), CLIHelp.usageLine("material set"), L10n.t("cli.haptic.parts.hint", ["list": materialFields.joined(separator: " · ")])])
        }
        for i in stride(from: 0, to: pairs.count, by: 2) {
            let field = pairs[i].lowercased(), value = pairs[i + 1]
            func number(unit: String? = nil) throws -> Double { guard let v = CLIHapticText.number(value, unit: unit) else { throw CLIHapticText.bad(value, field) }; return v }
            // Times are written in ms (as `material` shows them), so the range is said in ms too.
            func time(_ range: ClosedRange<Double>) throws -> Double {
                guard let v = CLIHapticText.seconds(value) else { throw CLIHapticText.bad(value, field) }
                guard range.contains(v) else {
                    throw CLIProblem("INVALID", subject: field, [L10n.t("cli.haptic.timeRange.error", ["field": field, "low": CLIHapticText.ms(range.lowerBound), "high": CLIHapticText.ms(range.upperBound)])])
                }
                return v
            }
            switch field {
            case "freq": m.freq = try number(unit: "hz")
            case "freq-end": m.freqEnd = try number(unit: "hz")
            case "decay": m.decay = try time(HapticLimits.decay)
            case "noise": m.noise = try number()
            case "partial": m.partial = value.lowercased() == "none" ? nil : try number()
            case "length", "duration": m.duration = try time(HapticLimits.grainDuration)
            default:
                throw CLIProblem("BAD_PART", subject: pairs[i], [L10n.t("cli.haptic.part.error", ["part": pairs[i]]), L10n.t("cli.haptic.parts.hint", ["list": materialFields.joined(separator: " · ")])])
            }
        }
        guard m != c.haptics.allMaterials[name] else {
            throw CLIProblem("UNCHANGED", subject: name, [L10n.t("cli.unchanged.status"), "  " + name + "  " + materialWords(m)])
        }
        // Only what differs from the shipped material is written.
        try writeMaterial(name, HapticMaterial.builtIn[name] == m ? nil : m, draft: &draft)
    }
    static func removeMaterial(_ name: String?, draft: inout CLIDraft) throws {
        let c = draft.configuration
        let (name, _) = try findMaterial(name, command: "material remove", in: c)
        if HapticMaterial.builtIn[name] != nil {
            guard c.haptics.materials[name] != nil else {
                throw CLIProblem("UNCHANGED", subject: name, [L10n.t("cli.unchanged.status"), "  " + L10n.t("cli.material.asShipped.status", ["material": name])])
            }
            try writeMaterial(name, nil, draft: &draft)
            draft.notes.append(L10n.t("cli.material.reset.status", ["material": name]))
            return
        }
        let users = CLIHapticText.users(ofMaterial: name, in: c)
        guard users.isEmpty else {
            throw CLIProblem("IN_USE", subject: name, [L10n.t("cli.material.inUse.error", ["material": name, "list": users.joined(separator: " · ")]), L10n.t("cli.material.inUse.hint")])
        }
        try writeMaterial(name, nil, draft: &draft)
    }

    // MARK: What a write says

    /// `cue my-tap made: 1 layer: envelope · 120ms …`, `cue my-tap: length 120ms → 96ms`, `material rubber: decay 30ms → 40ms`.
    package static let describer = CLIChanges.Describer(claims: { path in
        path.count >= 3 && path[0] == "haptics" && ["cues", "materials"].contains(path[1])
    }, lines: { changes, a, b in
        var out: [String] = []
        let cueNames = Set(changes.filter { $0.path[1] == "cues" }.map { $0.path[2] })
        var made = cueNames.filter { a.haptics.cues[$0] == nil && b.haptics.cues[$0] != nil }
        var gone = cueNames.filter { a.haptics.cues[$0] != nil && b.haptics.cues[$0] == nil }
        for old in gone.sorted() {
            if let new = made.sorted().first(where: { b.haptics.cues[$0]?.layers == a.haptics.cues[old]?.layers }) {
                out.append(L10n.t("cli.cue.renamed.status", ["old": old, "new": new])); made.remove(new); gone.remove(old)
            }
        }
        for name in made.sorted() { out.append(L10n.t("cli.cue.made.status", ["cue": name, "summary": CLIHapticText.summary(b.haptics.cues[name]!, in: b.haptics)])) }
        for name in gone.sorted() { out.append(L10n.t("cli.cue.removed.status", ["cue": name])) }
        for name in cueNames.sorted() {
            guard let x = a.haptics.cues[name], let y = b.haptics.cues[name], x != y else { continue }
            if x.label != y.label { out.append(L10n.t("cli.cue.labelChange.status", ["cue": name, "before": x.label ?? "-", "after": y.label ?? "-"])) }
            guard x.layers != y.layers else { continue }
            let before = Dictionary(CLIHapticText.stats(x, in: a.haptics), uniquingKeysWith: { $1 }), after = CLIHapticText.stats(y, in: b.haptics)
            let moved = after.filter { before[$0.name] != $0.value }.map { CLIHapticText.statChange($0.name, before[$0.name], $0.value) }
            out.append(moved.isEmpty ? L10n.t("cli.cue.pointsChanged.status", ["cue": name]) : L10n.t("cli.cue.changed.status", ["cue": name, "list": moved.joined(separator: " · ")]))
        }
        let materialNames = Set(changes.filter { $0.path[1] == "materials" }.map { $0.path[2] })
        for name in materialNames.sorted() {
            let x = a.haptics.allMaterials[name], y = b.haptics.allMaterials[name]
            switch (x, y) {
            case (nil, let y?): out.append(L10n.t("cli.material.madeLine.status", ["material": name, "fields": materialWords(y)]))
            case (_?, nil): out.append(L10n.t("cli.material.removed.status", ["material": name]))
            case (let x?, let y?) where x != y:
                let moved = zip(materialParts(x), materialParts(y)).filter { $0.value != $1.value }.map { $0.name + " " + $0.value + " → " + $1.value }
                out.append(L10n.t("cli.material.changedLine.status", ["material": name, "list": moved.joined(separator: " · ")]))
            default: break
            }
        }
        return out
    })
}
