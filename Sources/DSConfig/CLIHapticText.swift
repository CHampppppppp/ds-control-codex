import DSBase
import Foundation
import VoiceCoil

/// AC-COVER B4: how `dsctl` writes and reads a cue's and a trigger effect's numbers — times in ms, a curve's points as
/// `time:value`, a reply's one-line summary of a cue — and what refers to a cue, a material or an effect.
package enum CLIHapticText {
    // MARK: Numbers in and out

    /// `4ms`, `1250ms` (a cue is at most 3 s, so always ms).
    static func ms(_ seconds: Double) -> String { CLIText.number(seconds * 1000) + "ms" }
    /// A time as written: `4`, `4ms`, `0.25s` (a bare number is ms).
    static func seconds(_ text: String) -> Double? {
        let t = text.lowercased()
        if t.hasSuffix("ms") { return Double(t.dropLast(2)).map { $0 / 1000 } }
        if t.hasSuffix("s") { return Double(t.dropLast()) }
        return Double(t).map { $0 / 1000 }
    }
    /// A number as written, with an optional unit the field takes (`180hz`).
    static func number(_ text: String, unit: String? = nil) -> Double? {
        var t = text.lowercased()
        if let unit, t.hasSuffix(unit) { t.removeLast(unit.count) }
        return Double(t).flatMap { $0.isFinite ? $0 : nil }
    }
    static func bad(_ value: String, _ what: String) -> CLIProblem {
        CLIProblem("BAD_VALUE", subject: value, [L10n.t("cli.haptic.badNumber.error", ["value": value, "what": what])])
    }
    /// `on` / `off`.
    static func toggle(_ text: String) throws -> Bool {
        switch text.lowercased() {
        case "on", "yes", "true": return true
        case "off", "no", "false": return false
        default: throw bad(text, "on / off")
        }
    }

    /// The validator's refusal of a cue's or an effect's value, with where in it (`layers[0].envelope.amp[1].v`).
    static func invalid(_ error: Error, under prefix: String) -> CLIProblem {
        guard let invalid = error as? Configuration.Invalid else { return CLIProblem.invalid(error) }
        var field = invalid.field
        if field.hasPrefix(prefix + ".") { field.removeFirst(prefix.count + 1) } else if field == prefix { field = "" }
        // `layers[0].envelope…` → `layer 1 envelope…`: layers are counted from 1, as `cue` and `--layer` count them.
        if let range = field.range(of: #"^layers\[\d+\]\.?"#, options: .regularExpression) {
            let index = Int(field[range].filter(\.isNumber))!
            field.replaceSubrange(range, with: L10n.t("cli.cue.layer.label", ["n": index + 1]) + " ")
        }
        return CLIProblem("INVALID", subject: field, [field.isEmpty ? invalid.reason : field + ": " + invalid.reason])
    }

    // MARK: A cue in a line

    /// How long a cue sounds (the longest layer), or nil when a file it plays cannot be read.
    static func seconds(_ cue: HapticCueDefinition, in haptics: Configuration.Haptics) -> Double? {
        let materials = haptics.allMaterials
        return try? cue.layers.map { try HapticCueTiming.seconds($0, materials: materials, voicing: haptics.voicing) { try HapticAssetCache.shared.seconds($0) } }.max() ?? 0
    }
    /// The layer kind as `cue` prints it.
    static func kind(_ layer: HapticCueLayer) -> String {
        switch layer.content {
        case .grains: return "grains"
        case .hits: return "hits"
        case .clip: return "clip"
        case .pulses: return "pulses"
        case .asset: return "file"
        case .envelope: return "envelope"
        }
    }
    /// The loudest a layer gets, on its own scale (a level, or a motor pulse's 0–255).
    static func peak(_ layer: HapticCueLayer) -> Double {
        switch layer.content {
        case .grains(let g): return g.map(\.amp).max() ?? 0
        case .hits(let h): return h.map(\.amp).max() ?? 0
        case .clip(let c): return c.gain
        case .pulses(let p): return Double(p.map { max($0.strong, $0.weak) }.max() ?? 0)
        case .asset(_, let gain): return gain
        case .envelope(let e): return e.amp.map(\.v).max() ?? 0
        }
    }
    /// The pitch range a layer plays, in Hz (nil: it has none of its own — a motor timeline, a file, the hits' material).
    static func pitch(_ layer: HapticCueLayer) -> (low: Double, high: Double)? {
        let values: [Double]
        switch layer.content {
        case .grains(let g): values = g.flatMap { [$0.freq] + ($0.freqEnd.map { [$0] } ?? []) }
        case .envelope(let e): values = e.freq.map(\.hz)
        case .clip(let c):
            switch c.source {
            case let .tone(_, a, b, _, _), let .noise(a, b, _, _, _): values = [a, b]
            case .pulses: values = []
            }
        default: values = []
        }
        guard let low = values.min(), let high = values.max() else { return nil }
        return (low, high)
    }
    static func noise(_ layer: HapticCueLayer) -> Double? {
        switch layer.content {
        case .envelope(let e): return e.noise
        case .grains(let g): return g.map { $0.noise ?? 0 }.max()
        default: return nil
        }
    }
    static func hz(_ range: (low: Double, high: Double)) -> String {
        range.low == range.high ? CLIText.number(range.low) + "Hz" : CLIText.number(range.low) + "–" + CLIText.number(range.high) + "Hz"
    }

    /// `1 layer: envelope · 120ms · peak 1 · 180Hz` — what a cue is, in one line.
    static func summary(_ cue: HapticCueDefinition, in haptics: Configuration.Haptics) -> String {
        var parts = [L10n.t("cli.cue.layers.status", ["count": cue.layers.count, "kinds": unique(cue.layers.map(kind)).joined(separator: ", ")])]
        parts += stats(cue, in: haptics).map { statText($0.name, $0.value) }
        return parts.joined(separator: " · ")
    }
    static func unique(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.filter { seen.insert($0).inserted }
    }
    /// The numbers a change line compares, bare: length `120ms`, peak `1`, motor `80` (of 255), pitch `110–170Hz`,
    /// noise `0.2`.
    static func stats(_ cue: HapticCueDefinition, in haptics: Configuration.Haptics) -> [(name: String, value: String)] {
        var out: [(String, String)] = []
        if let s = seconds(cue, in: haptics) { out.append(("length", ms(s))) }
        let levels = cue.layers.filter { if case .pulses = $0.content { return false }; return true }.map(peak)
        if let p = levels.max() { out.append(("peak", CLIText.number(p))) }
        let motor = cue.layers.compactMap { layer -> Double? in if case .pulses = layer.content { return peak(layer) }; return nil }.max()
        if let m = motor { out.append(("motor", String(Int(m)))) }
        let ranges = cue.layers.compactMap(pitch)
        if let low = ranges.map(\.low).min(), let high = ranges.map(\.high).max() { out.append(("pitch", hz((low, high)))) }
        if let n = cue.layers.compactMap(noise).max(), n > 0 { out.append(("noise", CLIText.number(n))) }
        return out
    }
    /// A stat as the one-line summary says it (`peak 1`, `motor 80/255`; a length or a pitch bare).
    static func statText(_ name: String, _ value: String) -> String {
        switch name {
        case "peak": return L10n.t("cli.cue.peak.status", ["value": value])
        case "motor": return L10n.t("cli.cue.motor.status", ["value": value])
        case "noise": return L10n.t("cli.cue.noise.status", ["value": value])
        default: return value
        }
    }
    /// `length 120ms → 96ms`, `noise 0 → 0.15`.
    static func statChange(_ name: String, _ before: String?, _ after: String) -> String {
        L10n.of("cli.cue.stat", name + ".label") + " " + (before ?? (name == "noise" ? "0" : "-")) + " → " + after
    }

    // MARK: What refers to what

    /// Who plays a cue: events and functions' feels, as a reply lists them.
    static func users(ofCue name: String, in c: Configuration) -> [String] {
        var out = c.haptics.events.filter { $0.value.cue == name }.keys.sorted().map { L10n.t("cli.cue.usedEvent.status", ["event": $0]) }
        for (place, feel) in c.haptics.bindings.sorted(by: { $0.key < $1.key }) where feel.cue == name {
            out.append(L10n.t("cli.cue.usedFeel.status", ["input": CLIFeels.phrase(place), "app": "Global"]))
        }
        for (app, table) in c.haptics.appBindings.sorted(by: { $0.key < $1.key }) {
            for (place, feel) in table.sorted(by: { $0.key < $1.key }) where feel.cue == name {
                out.append(L10n.t("cli.cue.usedFeel.status", ["input": CLIFeels.phrase(place), "app": CLISpell.appName(app)]))
            }
        }
        return out
    }
    /// Who plays a material: the feel every pulse is played as, and the cues whose hits name it.
    static func users(ofMaterial name: String, in c: Configuration) -> [String] {
        var out: [String] = []
        if c.haptics.feel == name { out.append(L10n.t("cli.material.usedFeel.status")) }
        for (cue, definition) in c.haptics.cues.sorted(by: { $0.key < $1.key }) {
            let named = definition.layers.contains { layer in
                if case .hits(let hits) = layer.content { return hits.contains { $0.material == name } }
                return false
            }
            if named { out.append(L10n.t("cli.material.usedCue.status", ["cue": cue])) }
        }
        return out
    }
    /// Who plays a trigger effect: the uses that pick it and the triggers resting at it.
    static func users(ofEffect name: String, in c: Configuration) -> [String] {
        var out = c.triggerUses.referenced.filter { $0.effect == name }.map { L10n.t("cli.effect.usedUse.status", ["use": $0.use]) }
        for (side, value) in [("L2", c.triggerEffects.global.l2), ("R2", c.triggerEffects.global.r2)] where value == name {
            out.append(L10n.t("cli.effect.usedRest.status", ["side": side, "app": "Global"]))
        }
        for (app, resting) in c.triggerEffects.apps.sorted(by: { $0.key < $1.key }) {
            for (side, value) in [("L2", resting.l2), ("R2", resting.r2)] where value == name {
                out.append(L10n.t("cli.effect.usedRest.status", ["side": side, "app": CLISpell.appName(app)]))
            }
        }
        return out
    }

    /// A name a user's cue, material or effect may take: the file's pattern, and none of the words a command reads in
    /// its place (`cue add`, `event set x off`).
    static let reserved: Set<String> = ["add", "set", "change", "rename", "remove", "export", "none", "unset", "default", "on", "off", "feel", "motor"]
    static func checkName(_ name: String, kind: String) throws {
        guard name.range(of: HapticLimits.namePattern, options: .regularExpression) != nil, !reserved.contains(name) else {
            throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.haptic.name.error", ["name": name, "kind": L10n.of("cli.haptic.kind", kind + ".label")]), L10n.t("cli.haptic.name.hint")])
        }
    }

    /// A file's text given with `--file` (read where `dsctl` runs, like `apply`'s), as JSON.
    static func file(_ call: CLICall) throws -> Configuration.JSON {
        // In `apply` the request's lines are the commands themselves.
        guard !call.inApply else { throw CLIProblem("USAGE", subject: "--file", [L10n.t("cli.haptic.fileInApply.error")]) }
        guard let lines = call.request.lines else {
            throw CLIProblem("FILE", subject: call.args.values["--file"], [L10n.t("cli.haptic.fileUnread.error")])
        }
        do {
            var parser = try Configuration.Parser(Data(lines.joined(separator: "\n").utf8))
            return try parser.parse()
        } catch let invalid as Configuration.Invalid {
            throw CLIProblem("FILE", subject: call.args.values["--file"], [L10n.t("cli.haptic.fileJSON.error", ["reason": invalid.reason])])
        }
    }
    /// The JSON `export` prints: sorted, two-space indent, so it can be saved and given back with `--file`.
    static func pretty(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: shortest(object), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
    /// Each fraction as Swift's shortest form (`0.55`, not `0.55000000000000004`); it reads back to the same Double.
    static func shortest(_ value: Any) -> Any {
        switch value {
        case let object as [String: Any]: return object.mapValues(shortest)
        case let list as [Any]: return list.map(shortest)
        case let n as NSNumber where !n.isJSONBoolean && n.doubleValue.isFinite && n.doubleValue != n.doubleValue.rounded():
            return NSDecimalNumber(string: "\(n.doubleValue)")
        default: return value
        }
    }
    /// The words after a name, split where each of `parts` starts (`amp 0:0 4:1 freq 0:180` → amp…, freq…).
    static func parts(_ words: [String], _ names: Set<String>) throws -> [(name: String, values: [String])] {
        var out: [(String, [String])] = []
        for word in words {
            if names.contains(word.lowercased()) { out.append((word.lowercased(), [])) }
            else if out.isEmpty { throw CLIProblem("BAD_PART", subject: word, [L10n.t("cli.haptic.part.error", ["part": word]), L10n.t("cli.haptic.parts.hint", ["list": names.sorted().joined(separator: " · ")])]) }
            else { out[out.count - 1].1.append(word) }
        }
        return out
    }
}
