import Foundation
import VoiceCoil

/// CFG-CORE · 音圈 (HAPTIC): the `haptics` block. The cues and the events that play them are named in `HapticCues.swift`.
///
/// CFG-HAPTIC (design 4.4): plus the three layers — the user's cues (`cues`), materials (`materials`, the six built-in
/// ones changed or new ones added) and the event table (`events`: a cue, on / off and a strength per event) — and the
/// motor feel's `voicing`. Only what differs from the default is written; a file without them plays as before.
extension Configuration {
    package struct Haptics: ConfigurationBlock {
        package static let key = "haptics"
        /// Every voice-coil cue on or off (was `--no-haptics`, which still turns them off for one launch).
        package var enabled = true
        /// The material each pulse is played as, or `motor` (COIL 返工三; was UserDefaults `hapticFeel`).
        package var feel = "rubber"
        /// 0.1–1.5; above 1 the sound is pushed into saturation (was UserDefaults `hapticStrength`).
        package var strength = 1.0
        /// The cue level 0–255 (was `--rumble-strength`).
        package var rumbleStrength = 255
        /// The `motor` feel's carriers and envelope (COIL 返工二: 55 / 150 Hz, lower than the lab's 80 / 220).
        package var voicing = Self.defaultVoicing
        /// Built-in materials changed, and the user's own (by name).
        package var materials: [String: HapticMaterial] = [:]
        /// The user's cues (by name; never a built-in cue's name).
        package var cues: [String: HapticCueDefinition] = [:]
        /// Per event (`Names.table.events`): another cue, off, or a strength.
        package var events: [String: HapticEventSetting] = [:]
        /// PROFILE-VIEW §18: each function's own feel, by where it is bound (`base.cross`, `macro.l1`,
        /// `triggers.hold:cross`), in the shape of an event's row. A function with none plays `binding-fired`.
        package var bindings: [String: HapticEventSetting] = [:]
        /// The same per app (bundle id → place → feel). Global only (D5), so the apps are keyed here.
        package var appBindings: [String: [String: HapticEventSetting]] = [:]
        package static let maxBindings = 512, maxBindingApps = 64
        package init() {}

        package static let defaultVoicing: FeedbackCatalog.Voicing = {
            var voicing = FeedbackCatalog.Voicing()
            voicing.lowHz = 55; voicing.highHz = 150
            return voicing
        }()
        /// Events that can take another cue but never be switched off: the only sign, without looking, that desktop
        /// control turned on or off (maintainer 2026-11-24).
        package static let alwaysOn: Set<String> = ["desktop-on", "desktop-off"]

        /// The built-in materials with this block's changes, and its new ones.
        package var allMaterials: [String: HapticMaterial] { HapticMaterial.builtIn.merging(materials) { $1 } }
        /// What `feel` may be: the six materials, the user's own (by name), `motor`.
        package var feels: [String] {
            Material.allCases.map(\.rawValue) + materials.keys.filter { HapticMaterial.builtIn[$0] == nil }.sorted() + ["motor"]
        }

        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .bool("enabled", L10n.t("app.config.haptics.enabled.label"), \.enabled),
            .init(name: "feel", label: L10n.t("app.config.haptics.feel.label"), parse: { $0.feel = try Configuration.text($1, $2, matching: "^(motor|[a-z0-9][a-z0-9-]{0,39})$", maxLength: 40) },
                  write: { $0.feel }, equal: { $0.feel == $1.feel },
                  setting: ["kind": "choice", "options": CoilFeel.feels.map { ["value": $0, "label": $0] }]),
            .number("strength", L10n.t("app.config.haptics.strength.label"), \.strength, CoilFeel.strengths, step: 0.05),
            .integer("rumbleStrength", L10n.t("app.config.haptics.rumbleStrength.label"), \.rumbleStrength, 0...255),
            .number("voicing.lowHz", L10n.t("app.config.haptics.voicing.lowHz.label"), \.voicing.lowHz, HapticLimits.voicingHz, step: 1),
            .number("voicing.highHz", L10n.t("app.config.haptics.voicing.highHz.label"), \.voicing.highHz, HapticLimits.voicingHz, step: 1),
            .number("voicing.attackMS", L10n.t("app.config.haptics.voicing.attackMS.label"), \.voicing.attackMS, HapticLimits.attackMS, step: 0.5),
            .number("voicing.releaseMS", L10n.t("app.config.haptics.voicing.releaseMS.label"), \.voicing.releaseMS, HapticLimits.releaseMS, step: 0.5),
            dictionary("materials", L10n.t("app.config.haptics.materials.label"), \.materials, max: HapticLimits.maxMaterials, HapticCueParser.material, HapticCueJSON.material),
            dictionary("cues", L10n.t("app.config.haptics.cues.label"), \.cues, max: HapticLimits.maxCues, HapticCueParser.cue, HapticCueJSON.cue),
            dictionary("events", L10n.t("app.config.haptics.events.label"), \.events, max: 512, HapticCueParser.event, HapticCueJSON.event),
            .init(name: "bindings", label: L10n.t("app.config.haptics.bindings.label"), parse: { $0.bindings = try bindingTable($1, $2) },
                  write: { $0.bindings.isEmpty ? nil : $0.bindings.mapValues(HapticCueJSON.event) }, equal: { $0.bindings == $1.bindings },
                  setting: ["kind": "hidden"]),
            .init(name: "appBindings", label: L10n.t("app.config.haptics.appBindings.label"), parse: { block, value, path in
                guard let apps = value.fields else { throw Configuration.Invalid(path, L10n.t("app.config.haptics.table.shape.error")) }
                guard apps.count <= maxBindingApps else { throw Configuration.Invalid(path, L10n.t("app.config.haptics.table.limit.error", ["max": maxBindingApps])) }
                var result: [String: [String: HapticEventSetting]] = [:]
                for (bundle, table) in apps {
                    let at = path + "." + bundle
                    guard AppRef.isValidKey(bundle) else { throw Configuration.Invalid(at, L10n.t("app.config.triggers.apps.bundle.error")) }
                    let feels = try bindingTable(table, at)
                    if !feels.isEmpty { result[bundle] = feels }
                }
                block.appBindings = result
            }, write: { $0.appBindings.isEmpty ? nil : $0.appBindings.mapValues { $0.mapValues(HapticCueJSON.event) } },
               equal: { $0.appBindings == $1.appBindings }, setting: ["kind": "hidden"]),
        ]

        /// `{place: feel}`: each place is one a function can be bound at.
        static func bindingTable(_ value: Configuration.JSON, _ path: String) throws -> [String: HapticEventSetting] {
            guard let fields = value.fields else { throw Configuration.Invalid(path, L10n.t("app.config.haptics.table.shape.error")) }
            guard fields.count <= maxBindings else { throw Configuration.Invalid(path, L10n.t("app.config.haptics.table.limit.error", ["max": maxBindings])) }
            var result: [String: HapticEventSetting] = [:]
            for (place, value) in fields {
                let at = path + "." + place
                guard let place = Configuration.bindingPlace(place) else { throw Configuration.Invalid(at, L10n.t("app.config.haptics.bindings.place.error")) }
                result[place] = try HapticCueParser.event(value, at)
            }
            return result
        }

        /// A `{name: value}` member; names follow `HapticLimits.namePattern` (event names are checked in `check`).
        package static func dictionary<Value: Equatable>(_ name: String, _ label: String, _ key: WritableKeyPath<Self, [String: Value]>, max: Int,
                                                 _ parse: @escaping (Configuration.JSON, String) throws -> Value,
                                                 _ write: @escaping (Value) -> [String: Any]) -> ConfigurationField<Self> {
            .init(name: name, label: label, parse: { block, value, path in
                guard let fields = value.fields else { throw Configuration.Invalid(path, L10n.t("app.config.haptics.table.shape.error")) }
                guard fields.count <= max else { throw Configuration.Invalid(path, L10n.t("app.config.haptics.table.limit.error", ["max": max])) }
                var result: [String: Value] = [:]
                for (item, value) in fields {
                    try HapticCueParser.name(item, path + "." + item)
                    result[item] = try parse(value, path + "." + item)
                }
                block[keyPath: key] = result
            }, write: { $0[keyPath: key].isEmpty ? nil : $0[keyPath: key].mapValues(write) },
            equal: { $0[keyPath: key] == $1[keyPath: key] }, setting: ["kind": "hidden"])
        }

        /// Across fields: every name refers to something that exists, nothing collides with a built-in name, every cue
        /// fits in 3 seconds, and desktop on / off stays on.
        package func check(at path: String) throws {
            let builtInCues = Set(ConfigNames.shipped.cues)
            for name in cues.keys.sorted() where builtInCues.contains(name) {
                throw Configuration.Invalid(path + ".cues." + name, L10n.t("app.config.haptics.cues.builtinName.error"))
            }
            for name in materials.keys.sorted() where name == "motor" || name == "feel" {
                throw Configuration.Invalid(path + ".materials." + name, L10n.t("app.config.haptics.materials.reservedName.error"))
            }
            let materials = allMaterials
            guard materials[feel] != nil || feel == "motor" else { throw Configuration.Invalid(path + ".feel", L10n.t("app.config.haptics.feel.unknown.error", ["feel": feel])) }
            for (name, cue) in cues.sorted(by: { $0.key < $1.key }) {
                let at = path + ".cues." + name
                var seconds = 0.0
                for (index, layer) in cue.layers.enumerated() {
                    if case .hits(let hits) = layer.content {
                        for hit in hits { if let m = hit.material, m != "feel", materials[m] == nil { throw Configuration.Invalid(at + ".layers[\(index)]", L10n.t("app.config.haptics.cues.material.error", ["name": m])) } }
                    }
                    seconds = max(seconds, try HapticCueTiming.seconds(layer, materials: materials, voicing: voicing) { try HapticAssetCache.shared.seconds($0) })
                }
                if seconds > HapticLimits.cueSeconds + 1e-9 {
                    throw Configuration.Invalid(at, L10n.t("app.config.haptics.cues.length.error", ["seconds": String(format: "%.2f", seconds), "max": String(format: "%g", HapticLimits.cueSeconds)]))
                }
            }
            let coilCues = Set(ConfigNames.shipped.coilCues)
            for (name, setting) in events.sorted(by: { $0.key < $1.key }) {
                let at = path + ".events." + name
                guard ConfigNames.shipped.events[name] != nil else { throw Configuration.Invalid(at, L10n.t("app.config.haptics.events.unknown.error")) }
                if let cue = setting.cue, !coilCues.contains(cue), cues[cue] == nil {
                    throw Configuration.Invalid(at + ".cue", !builtInCues.contains(cue) ? L10n.t("app.config.haptics.events.cue.error", ["cue": cue]) : L10n.t("app.config.haptics.events.triggerOnly.error", ["cue": cue]))
                }
                if setting.enabled == false, Self.alwaysOn.contains(name) { throw Configuration.Invalid(at + ".enabled", L10n.t("app.config.haptics.events.alwaysOn.error")) }
            }
            // A function's feel names a cue the coils can play, like an event's.
            let tables = [(path + ".bindings", bindings)] + appBindings.sorted(by: { $0.key < $1.key }).map { (path + ".appBindings." + $0.key, $0.value) }
            for (at, table) in tables {
                for (place, setting) in table.sorted(by: { $0.key < $1.key }) {
                    if let cue = setting.cue, !coilCues.contains(cue), cues[cue] == nil {
                        throw Configuration.Invalid(at + "." + place + ".cue", !builtInCues.contains(cue) ? L10n.t("app.config.haptics.events.cue.error", ["cue": cue]) : L10n.t("app.config.haptics.events.triggerOnly.error", ["cue": cue]))
                    }
                }
            }
        }

        /// The cue names an event may play: the built-in ones and this block's.
        package var cueNames: [String] { ConfigNames.shipped.coilCues + cues.keys.sorted() }
    }
}

// PROFILE-VIEW §18: which feel a function has, from where it is bound.
extension Configuration {
    /// A place a function can be bound at: a key (`base.cross`), a key with L1 held (`macro.cross`), a combo
    /// (`triggers.hold:cross`), as the file writes it (a chord's or a group's keys in their order); nil: not a place.
    package static func bindingPlace(_ place: String) -> String? {
        if place.hasPrefix("base.") { return shippedGlobal.base[String(place.dropFirst(5))] != nil ? place : nil }
        if place.hasPrefix("macro.") { return shippedGlobal.macro[String(place.dropFirst(6))] != nil ? place : nil }
        if place.hasPrefix("triggers."), let trigger = Bindings.Trigger(String(place.dropFirst(9))) { return "triggers." + trigger.key }
        return nil
    }
    /// What is bound at `place` here (nil: nothing, or not a place).
    package func action(atPlace place: String) -> Action? {
        if place.hasPrefix("base.") { return base[String(place.dropFirst(5))] }
        if place.hasPrefix("macro.") { return macro[String(place.dropFirst(6))] }
        if place.hasPrefix("triggers."), let trigger = Bindings.Trigger(String(place.dropFirst(9))) { return triggers[trigger] }
        return nil
    }
    /// The feel chosen for the function at `place` while `app`'s Profile is in effect (nil: Global); nil means none was
    /// chosen and `binding-fired` plays. Read on Global: the app's own row first; an app that binds something else there
    /// has none of Global's; otherwise Global's.
    package func bindingFeel(_ place: String, app: String?) -> HapticEventSetting? {
        guard let app else { return haptics.bindings[place] }
        if let own = haptics.appBindings[app]?[place] { return own }
        if let layer = apps[app], layer.action(atPlace: place) != action(atPlace: place) { return nil }
        return haptics.bindings[place]
    }
}
