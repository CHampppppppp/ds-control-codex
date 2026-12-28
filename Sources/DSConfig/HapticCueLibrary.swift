// HapticCueLibrary.swift — CFG-HAPTIC: the user's voice-coil cues (`haptics.cues`), materials (`haptics.materials`) and
// what each is made of, read strictly from the configuration and rendered to 48 kHz stereo for the coils.
//
// 参数解析移植自音圈实验室 `ds-control-voicecoil` @ 9f0ab4e 的 `Sources/ds-haptic-lab/LabMessage.swift`
// （parseGrain / parseHit / parseClip / parseSource / parseVoicing 及其取值范围），从 `[String: Any]` 改成配置的
// `Configuration.JSON`，范围再按硬件底线收紧（需求 5）：单个提示 ≤ 3 秒、颗粒 / 撞击振幅 ≤ 1.5、片段 / 素材增益 ≤ 2。
// 合成算法本身在 `Sources/VoiceCoil/Synth`（移植自 Jellybit/DualSense-Haptic-Designer，MIT，见 THIRD_PARTY_NOTICES.md）。
//
// A cue stores parameters, not a recording (design 4.4): layers, each starting at `at` seconds, each one of grains,
// hits, a clip, a motor timeline or an asset (wav / AHAP). Only an imported file is a file.

import Foundation
import VoiceCoil

/// A material's parameters (the six built-in ones in `Material.params`, and the user's own).
package struct HapticMaterial: Equatable {
    package var freq: Double, freqEnd: Double, decay: Double, noise: Double, partial: Double?, duration: Double

    package init(freq: Double, freqEnd: Double, decay: Double, noise: Double, partial: Double?, duration: Double) {
        self.freq = freq; self.freqEnd = freqEnd; self.decay = decay; self.noise = noise; self.partial = partial; self.duration = duration
    }
    package init(_ material: Material) {
        let p = material.params
        self.init(freq: p.freq, freqEnd: p.freqEnd, decay: p.decay, noise: p.noise, partial: p.partial, duration: p.duration)
    }
    /// The same grain as `Grain.impact` builds for a built-in material.
    package func impact(amp: Double, pan: Double, pitchScale: Double = 1) -> Grain {
        Grain(freq: freq * pitchScale, freqEnd: freqEnd * pitchScale, duration: duration, attack: 0.0015, decay: decay,
              amp: amp, pan: pan, noise: noise, partial: partial)
    }
    package static let builtIn: [String: HapticMaterial] = Dictionary(uniqueKeysWithValues: Material.allCases.map { ($0.rawValue, .init($0)) })
}

/// One layer of a cue.
package struct HapticCueLayer: Equatable {
    /// A tap, thump or material impact (the lab's `hit`). `material` "feel" follows the chosen feel.
    package struct Hit: Equatable {
        package enum Kind: String, CaseIterable { case tap, thump, impact }
        package var kind: Kind
        package var material: String?
        package var amp: Double, pan: Double, pitch: Double = 1, delay: Double = 0
        package init(kind: Kind, material: String? = nil, amp: Double, pan: Double, pitch: Double = 1, delay: Double = 0) { self.kind = kind; self.material = material; self.amp = amp; self.pan = pan; self.pitch = pitch; self.delay = delay }
    }
    package enum Content: Equatable {
        case grains([Grain])
        case hits([Hit])
        case clip(Clip)
        /// A motor timeline, played with the feel like the built-in cues.
        case pulses([HapticPulse])
        /// `assets/…` wav or AHAP; `gain` 0–2.
        case asset(String, gain: Double)
        /// Curves: amplitude and frequency over time, harmonics, noise (`HapticEnvelope.swift`; the workbench's layer).
        case envelope(HapticEnvelope)
    }
    package var at: Double = 0
    package var content: Content
    /// Grains and hits are placed where the event says (the web layer's and the wheel's side).
    package var followPan = false
    package var muted = false
    /// The noise generator's seed (the built-in cues use their own; copies keep it).
    package var seed: Int = 1
    package init(at: Double = 0, content: Content, followPan: Bool = false, muted: Bool = false, seed: Int = 1) { self.at = at; self.content = content; self.followPan = followPan; self.muted = muted; self.seed = seed }
}

package struct HapticCueDefinition: Equatable {
    package var label: String?
    package var layers: [HapticCueLayer]
    package init(label: String? = nil, layers: [HapticCueLayer]) { self.label = label; self.layers = layers }
}

/// What an event does (`haptics.events.<event>`); anything left out is the default.
package struct HapticEventSetting: Equatable {
    package var cue: String?
    package var enabled: Bool?
    package var gain: Double?
}

/// The limits (requirement 5: the lab's ranges, tightened to the hardware floor). Shared with the page (`hapticCatalog`).
package enum HapticLimits {
    package static let cueSeconds = 3.0
    package static let amp = 0.0...1.5
    package static let gain = 0.0...2.0
    /// A clip's drive before `Clip.render` normalises it (the lab's 0–3; above 1 it saturates, it never gets louder).
    package static let clipGain = 0.0...3.0
    package static let eventGain = 0.1...1.5
    package static let freq = 10.0...2000.0
    package static let grainDuration = 0.001...2.0
    package static let decay = 0.0005...2.0
    package static let attack = 0.0...0.5
    package static let unit = 0.0...1.0
    package static let partial = 0.5...8.0
    package static let pan = -1.0...1.0
    package static let pitch = 0.25...4.0
    package static let q = 0.1...30.0
    package static let amRate = 0.0...200.0
    package static let clipDuration = 0.01...3.0
    package static let clipEnvelope = 0.0...3.0
    package static let releaseCurve = 0.1...10.0
    package static let pulseRate = 0.1...100.0
    package static let voicingHz = 20.0...1000.0
    package static let attackMS = 0.0...50.0
    package static let releaseMS = 0.0...200.0
    package static let maxCues = 64, maxLayers = 16, maxGrains = 256, maxHits = 64, maxPulses = 256, maxMaterials = 16
    package static let namePattern = "^[a-z0-9][a-z0-9-]{0,39}$"
    package static let labelLength = 40

    package static var json: [String: Any] {
        func r(_ range: ClosedRange<Double>) -> [Double] { [range.lowerBound, range.upperBound] }
        return ["cueSeconds": cueSeconds, "amp": r(amp), "gain": r(gain), "clipGain": r(clipGain), "eventGain": r(eventGain), "freq": r(freq),
                "grainDuration": r(grainDuration), "decay": r(decay), "attack": r(attack), "unit": r(unit), "partial": r(partial),
                "pan": r(pan), "pitch": r(pitch), "q": r(q), "amRate": r(amRate), "clipDuration": r(clipDuration),
                "clipEnvelope": r(clipEnvelope), "releaseCurve": r(releaseCurve), "pulseRate": r(pulseRate),
                "voicingHz": r(voicingHz), "attackMS": r(attackMS), "releaseMS": r(releaseMS),
                "maxCues": maxCues, "maxLayers": maxLayers, "maxGrains": maxGrains, "maxHits": maxHits, "maxMaterials": maxMaterials,
                "namePattern": namePattern, "labelLength": labelLength,
                "envelopePoints": HapticEnvelope.points.upperBound, "envelopeValue": r(HapticEnvelope.value), "envelopeHz": r(HapticEnvelope.hz),
                "bend": r(HapticEnvelope.bend), "harmonics": HapticEnvelope.harmonicCount.upperBound]
    }
}

// MARK: - Reading (ported from LabMessage.swift)

/// The members of one JSON object, read one by one; unknown members are refused (like the lab's `Fields.complete`).
package struct HapticFields {
    package let fields: [String: Configuration.JSON]
    package let path: String
    private(set) var used: Set<String> = []

    package init(_ value: Configuration.JSON, _ path: String) throws {
        guard let fields = value.fields else { throw Configuration.Invalid(path, L10n.t("app.hapticCueLibrary.object.error")) }
        self.fields = fields; self.path = path
    }
    package mutating func has(_ key: String) -> Bool { fields[key] != nil }
    package mutating func number(_ key: String, _ range: ClosedRange<Double>) throws -> Double {
        used.insert(key)
        guard let value = fields[key] else { throw Configuration.Invalid(path + "." + key, L10n.t("app.hapticCueLibrary.missing.error")) }
        return try Configuration.number(value, path + "." + key, range)
    }
    package mutating func optionalNumber(_ key: String, _ range: ClosedRange<Double>) throws -> Double? {
        used.insert(key)
        guard let value = fields[key] else { return nil }
        return try Configuration.number(value, path + "." + key, range)
    }
    package mutating func integer(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
        used.insert(key)
        guard let value = fields[key] else { return nil }
        return Int(try Configuration.number(value, path + "." + key, Double(range.lowerBound)...Double(range.upperBound), integer: true))
    }
    package mutating func string(_ key: String) throws -> String {
        used.insert(key)
        guard let text = fields[key]?.text else { throw Configuration.Invalid(path + "." + key, L10n.t("app.hapticCueLibrary.string.error")) }
        return text
    }
    package mutating func optionalString(_ key: String) throws -> String? {
        used.insert(key)
        guard let value = fields[key] else { return nil }
        guard let text = value.text else { throw Configuration.Invalid(path + "." + key, L10n.t("app.hapticCueLibrary.string.error")) }
        return text
    }
    package mutating func bool(_ key: String) throws -> Bool? {
        used.insert(key)
        return try fields[key].map { try Configuration.bool($0, path + "." + key) }
    }
    package mutating func array(_ key: String, max: Int) throws -> [Configuration.JSON] {
        used.insert(key)
        guard case .array(let items)? = fields[key] else { throw Configuration.Invalid(path + "." + key, L10n.t("app.hapticCueLibrary.array.error")) }
        guard !items.isEmpty, items.count <= max else { throw Configuration.Invalid(path + "." + key, L10n.t("app.hapticCueLibrary.count.error", ["max": max])) }
        return items
    }
    package mutating func object(_ key: String) -> Configuration.JSON? { used.insert(key); return fields[key] }
    package func complete() throws {
        if let key = fields.keys.sorted().first(where: { !used.contains($0) }) { throw Configuration.Invalid(path + "." + key, L10n.t("app.hapticCueLibrary.unknownField.error")) }
    }
}

package enum HapticCueParser {
    package typealias L = HapticLimits

    package static func grain(_ value: Configuration.JSON, _ path: String) throws -> Grain {
        var f = try HapticFields(value, path)
        let grain = Grain(freq: try f.number("freq", L.freq), freqEnd: try f.optionalNumber("freqEnd", L.freq),
                          duration: try f.number("duration", L.grainDuration), attack: try f.optionalNumber("attack", L.attack),
                          decay: try f.number("decay", L.decay), amp: try f.number("amp", L.amp), pan: try f.number("pan", L.pan),
                          noise: try f.optionalNumber("noise", L.unit), partial: try f.optionalNumber("partial", L.partial),
                          delay: try f.optionalNumber("delay", 0...L.cueSeconds))
        try f.complete()
        return grain
    }

    /// {kind: tap|thump|impact, material?, amp, pan, pitch?, delay?}; the material is checked against the block later.
    package static func hit(_ value: Configuration.JSON, _ path: String) throws -> HapticCueLayer.Hit {
        var f = try HapticFields(value, path)
        guard let kind = HapticCueLayer.Hit.Kind(rawValue: try f.string("kind")) else { throw Configuration.Invalid(path + ".kind", L10n.t("app.hapticCueLibrary.hitKind.error")) }
        let material = try f.optionalString("material")
        if kind == .impact, material == nil { throw Configuration.Invalid(path + ".material", L10n.t("app.hapticCueLibrary.materialRequired.error")) }
        if kind != .impact, material != nil { throw Configuration.Invalid(path + ".material", L10n.t("app.hapticCueLibrary.materialOnlyImpact.error")) }
        let hit = HapticCueLayer.Hit(kind: kind, material: material, amp: try f.number("amp", L.amp), pan: try f.number("pan", L.pan),
                                     pitch: try f.optionalNumber("pitch", L.pitch) ?? 1, delay: try f.optionalNumber("delay", 0...L.cueSeconds) ?? 0)
        try f.complete()
        return hit
    }

    package static func clip(_ value: Configuration.JSON, _ path: String) throws -> Clip {
        var f = try HapticFields(value, path)
        let clip = Clip(name: try f.optionalString("name") ?? "clip", duration: try f.number("duration", L.clipDuration),
                        gain: try f.number("gain", L.clipGain), attack: try f.optionalNumber("attack", L.clipEnvelope) ?? 0,
                        release: try f.optionalNumber("release", L.clipEnvelope) ?? 0,
                        releaseCurve: try f.optionalNumber("releaseCurve", L.releaseCurve) ?? 1,
                        panStart: try f.optionalNumber("panStart", L.pan) ?? 0, panEnd: try f.optionalNumber("panEnd", L.pan) ?? 0,
                        source: try source(f.object("source") ?? .null, path + ".source"))
        try f.complete()
        return clip
    }

    package static func source(_ value: Configuration.JSON, _ path: String) throws -> ClipSource {
        var f = try HapticFields(value, path)
        let result: ClipSource
        switch try f.string("kind") {
        case "tone":
            guard let wave = Waveform(rawValue: try f.string("wave")) else { throw Configuration.Invalid(path + ".wave", L10n.t("app.hapticCueLibrary.wave.error")) }
            result = .tone(wave: wave, freqStart: try f.number("freqStart", L.freq), freqEnd: try f.number("freqEnd", L.freq),
                           amRate: try f.optionalNumber("amRate", L.amRate) ?? 0, amDepth: try f.optionalNumber("amDepth", L.unit) ?? 0)
        case "noise":
            result = .noise(freqStart: try f.number("freqStart", L.freq), freqEnd: try f.number("freqEnd", L.freq), q: try f.number("q", L.q),
                            amRate: try f.optionalNumber("amRate", L.amRate) ?? 0, amDepth: try f.optionalNumber("amDepth", L.unit) ?? 0)
        case "pulses":
            guard let grain = PulseGrain(rawValue: try f.string("grain")) else { throw Configuration.Invalid(path + ".grain", L10n.t("app.hapticCueLibrary.hitKind.error")) }
            // A clip's pulse train plays one of the six built-in materials (`ClipSource` names them by `Material`).
            guard let material = Material(rawValue: try f.optionalString("material") ?? "rubber") else {
                throw Configuration.Invalid(path + ".material", L10n.t("app.hapticCueLibrary.builtInMaterial.error", ["materials": Material.allCases.map(\.rawValue)]))
            }
            result = .pulses(grain: grain, material: material, rateStart: try f.number("rateStart", L.pulseRate),
                             rateEnd: try f.number("rateEnd", L.pulseRate), jitter: try f.optionalNumber("jitter", L.unit) ?? 0,
                             spread: try f.optionalNumber("spread", L.unit) ?? 0, doublet: try f.bool("doublet") ?? false,
                             pitch: try f.optionalNumber("pitch", L.pitch) ?? 1)
        default:
            throw Configuration.Invalid(path + ".kind", L10n.t("app.hapticCueLibrary.contentKind.error"))
        }
        try f.complete()
        return result
    }

    package static func pulse(_ value: Configuration.JSON, _ path: String) throws -> HapticPulse {
        var f = try HapticFields(value, path)
        let pulse = HapticPulse(atMS: try f.number("atMS", 0...L.cueSeconds * 1000), durationMS: try f.number("durationMS", 1...L.cueSeconds * 1000),
                                strong: UInt8(try f.integer("strong", 0...255) ?? 0), weak: UInt8(try f.integer("weak", 0...255) ?? 0))
        try f.complete()
        return pulse
    }

    package static let contentKeys = ["grains", "hits", "clip", "pulses", "asset", "envelope"]

    package static func layer(_ value: Configuration.JSON, _ path: String) throws -> HapticCueLayer {
        var f = try HapticFields(value, path)
        let kinds = contentKeys.filter { f.has($0) }
        guard kinds.count == 1 else { throw Configuration.Invalid(path, L10n.t("app.hapticCueLibrary.oneContent.error", ["kinds": contentKeys.joined(separator: " / ")])) }
        let content: HapticCueLayer.Content
        switch kinds[0] {
        case "grains":
            content = .grains(try f.array("grains", max: L.maxGrains).enumerated().map { try grain($1, path + ".grains[\($0)]") })
        case "hits":
            content = .hits(try f.array("hits", max: L.maxHits).enumerated().map { try hit($1, path + ".hits[\($0)]") })
        case "clip":
            content = .clip(try clip(f.object("clip")!, path + ".clip"))
        case "pulses":
            let pulses = try f.array("pulses", max: L.maxPulses).enumerated().map { try pulse($1, path + ".pulses[\($0)]") }
            var end = 0.0
            for p in pulses {
                guard p.atMS >= end else { throw Configuration.Invalid(path + ".pulses", L10n.t("app.hapticCueLibrary.pulseOrder.error")) }
                end = p.atMS + p.durationMS
            }
            content = .pulses(pulses)
        case "envelope":
            content = .envelope(try envelope(f.object("envelope")!, path + ".envelope"))
        default:
            let asset = try Configuration.asset(f.object("asset")!, path + ".asset", .coil)
            content = .asset(asset, gain: try f.optionalNumber("gain", L.gain) ?? 1)
        }
        if case .asset = content {} else if f.has("gain") { throw Configuration.Invalid(path + ".gain", L10n.t("app.hapticCueLibrary.gainOnlyAsset.error")) }
        let layer = HapticCueLayer(at: try f.optionalNumber("at", 0...L.cueSeconds) ?? 0, content: content,
                                   followPan: try f.bool("followPan") ?? false, muted: try f.bool("muted") ?? false,
                                   seed: try f.integer("seed", 1...Int(Int32.max)) ?? 1)
        try f.complete()
        return layer
    }

    package static func cue(_ value: Configuration.JSON, _ path: String) throws -> HapticCueDefinition {
        var f = try HapticFields(value, path)
        let label = try f.optionalString("label")
        if let label, label.trimmingCharacters(in: .whitespaces).isEmpty || label.count > L.labelLength {
            throw Configuration.Invalid(path + ".label", L10n.t("app.hapticCueLibrary.labelLength.error", ["max": L.labelLength]))
        }
        let layers = try f.array("layers", max: L.maxLayers).enumerated().map { try layer($1, path + ".layers[\($0)]") }
        try f.complete()
        return HapticCueDefinition(label: label, layers: layers)
    }

    package static func material(_ value: Configuration.JSON, _ path: String) throws -> HapticMaterial {
        var f = try HapticFields(value, path)
        let material = HapticMaterial(freq: try f.number("freq", L.freq), freqEnd: try f.number("freqEnd", L.freq),
                                      decay: try f.number("decay", L.decay), noise: try f.number("noise", L.unit),
                                      partial: try f.optionalNumber("partial", L.partial), duration: try f.number("duration", L.grainDuration))
        try f.complete()
        return material
    }

    package static func event(_ value: Configuration.JSON, _ path: String) throws -> HapticEventSetting {
        var f = try HapticFields(value, path)
        let setting = HapticEventSetting(cue: try f.optionalString("cue"), enabled: try f.bool("enabled"), gain: try f.optionalNumber("gain", L.eventGain))
        try f.complete()
        return setting
    }

    package static func name(_ name: String, _ path: String) throws {
        guard name.range(of: L.namePattern, options: .regularExpression) != nil else {
            throw Configuration.Invalid(path, L10n.t("app.hapticCueLibrary.name.error"))
        }
    }
}

// MARK: - Writing (the same shapes back)

package enum HapticCueJSON {
    package static func grain(_ g: Grain) -> [String: Any] {
        var out: [String: Any] = ["freq": g.freq, "duration": g.duration, "decay": g.decay, "amp": g.amp, "pan": g.pan]
        if let v = g.freqEnd { out["freqEnd"] = v }
        if let v = g.attack { out["attack"] = v }
        if let v = g.noise { out["noise"] = v }
        if let v = g.partial { out["partial"] = v }
        if let v = g.delay { out["delay"] = v }
        return out
    }
    package static func hit(_ h: HapticCueLayer.Hit) -> [String: Any] {
        var out: [String: Any] = ["kind": h.kind.rawValue, "amp": h.amp, "pan": h.pan]
        if let m = h.material { out["material"] = m }
        if h.pitch != 1 { out["pitch"] = h.pitch }
        if h.delay != 0 { out["delay"] = h.delay }
        return out
    }
    /// The lab's `clipJSON`.
    package static func clip(_ c: Clip) -> [String: Any] {
        let source: [String: Any]
        switch c.source {
        case let .tone(wave, fs, fe, rate, depth):
            source = ["kind": "tone", "wave": wave.rawValue, "freqStart": fs, "freqEnd": fe, "amRate": rate, "amDepth": depth]
        case let .noise(fs, fe, q, rate, depth):
            source = ["kind": "noise", "freqStart": fs, "freqEnd": fe, "q": q, "amRate": rate, "amDepth": depth]
        case let .pulses(grain, material, rs, re, jitter, spread, doublet, pitch):
            source = ["kind": "pulses", "grain": grain.rawValue, "material": material.rawValue, "rateStart": rs, "rateEnd": re,
                      "jitter": jitter, "spread": spread, "doublet": doublet, "pitch": pitch]
        }
        return ["name": c.name, "duration": c.duration, "gain": c.gain, "attack": c.attack, "release": c.release,
                "releaseCurve": c.releaseCurve, "panStart": c.panStart, "panEnd": c.panEnd, "source": source]
    }
    package static func pulse(_ p: HapticPulse) -> [String: Any] {
        ["atMS": p.atMS, "durationMS": p.durationMS, "strong": Int(p.strong), "weak": Int(p.weak)]
    }
    package static func layer(_ l: HapticCueLayer) -> [String: Any] {
        var out: [String: Any] = [:]
        switch l.content {
        case .grains(let grains): out["grains"] = grains.map(grain)
        case .hits(let hits): out["hits"] = hits.map(hit)
        case .clip(let c): out["clip"] = clip(c)
        case .pulses(let pulses): out["pulses"] = pulses.map(pulse)
        case let .asset(path, gain): out["asset"] = path; if gain != 1 { out["gain"] = gain }
        case .envelope(let e): out["envelope"] = envelope(e)
        }
        if l.at != 0 { out["at"] = l.at }
        if l.followPan { out["followPan"] = true }
        if l.muted { out["muted"] = true }
        if l.seed != 1 { out["seed"] = l.seed }
        return out
    }
    package static func cue(_ c: HapticCueDefinition) -> [String: Any] {
        var out: [String: Any] = ["layers": c.layers.map(layer)]
        if let label = c.label { out["label"] = label }
        return out
    }
    package static func material(_ m: HapticMaterial) -> [String: Any] {
        var out: [String: Any] = ["freq": m.freq, "freqEnd": m.freqEnd, "decay": m.decay, "noise": m.noise, "duration": m.duration]
        if let p = m.partial { out["partial"] = p }
        return out
    }
    package static func event(_ e: HapticEventSetting) -> [String: Any] {
        var out: [String: Any] = [:]
        if let v = e.cue { out["cue"] = v }
        if let v = e.enabled { out["enabled"] = v }
        if let v = e.gain { out["gain"] = v }
        return out
    }
    package static func voicing(_ v: FeedbackCatalog.Voicing) -> [String: Any] {
        ["lowHz": v.lowHz, "highHz": v.highHz, "attackMS": v.attackMS, "releaseMS": v.releaseMS]
    }
}

// MARK: - Rendering

/// AC-CORE: how long a cue layer can sound (the renderer itself is in the App, `HapticCueRenderer`).
package enum HapticCueTiming {
    package static let rate = defaultSampleRate
    /// How long a layer can sound, for the 3-second check (the longest material when it follows the feel).
    package static func seconds(_ layer: HapticCueLayer, materials: [String: HapticMaterial], voicing: FeedbackCatalog.Voicing,
                        assetSeconds: (String) throws -> Double) rethrows -> Double {
        let longest = materials.values.map(\.duration).max() ?? 0.3
        func materialSeconds(_ name: String?) -> Double { name == nil || name == "feel" ? longest : materials[name!]?.duration ?? longest }
        let length: Double
        switch layer.content {
        case .grains(let grains): length = grains.map { ($0.delay ?? 0) + $0.duration }.max() ?? 0
        case .hits(let hits):
            length = hits.map { hit in
                hit.delay + (hit.kind == .tap ? 0.03 : hit.kind == .thump ? 0.12 : materialSeconds(hit.material))
            }.max() ?? 0
        case .clip(let clip): length = clip.duration
        case .pulses(let pulses):
            let end = (pulses.map { $0.atMS + $0.durationMS }.max() ?? 0) / 1000
            length = max(end + voicing.releaseMS / 1000, (pulses.map(\.atMS).max() ?? 0) / 1000 + longest)
        case .asset(let path, _): length = try assetSeconds(path)
        case .envelope(let envelope): length = envelope.seconds
        }
        return layer.at + length
    }
}

/// Decoded assets, kept while the file is unchanged (a cue plays its wav many times).
package final class HapticAssetCache {
    package static let shared = HapticAssetCache()
    private let lock = NSLock()
    private var entries: [String: (date: Date?, samples: (L: [Float], R: [Float]))] = [:]

    package func samples(_ path: String) throws -> (L: [Float], R: [Float]) {
        let url = try Assets.shared.file(path, .coil)
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        lock.lock(); defer { lock.unlock() }
        if let entry = entries[path], entry.date == date { return entry.samples }
        let samples = try Assets.shared.coil(path)
        if entries.count > 32 { entries.removeAll() }
        entries[path] = (date, samples)
        return samples
    }
    package func seconds(_ path: String) throws -> Double { Double(try samples(path).L.count) / HapticCueTiming.rate }
}

extension HapticPulse: Equatable {
    package static func == (a: HapticPulse, b: HapticPulse) -> Bool {
        a.atMS == b.atMS && a.durationMS == b.durationMS && a.strong == b.strong && a.weak == b.weak
    }
}
