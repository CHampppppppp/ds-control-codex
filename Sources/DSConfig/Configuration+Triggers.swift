import Foundation

/// CFG-CORE · 扳机 (TRIGGER): the safety wall's threshold and which effect each trigger use plays.
/// CFG-TRIGGER: the effect library and each app's resting effects (`triggerEffects`); every use may pick any effect.
/// The uses themselves (name, default effect) are registered in `HapticTrigger.swift`.
extension Configuration {
    @PerLanguage package static var triggerParameters: [ParameterSpec] = [
        // How far R2 goes before the safety wall lets Return through (was `--safe-threshold`, now also the setting).
        .number("safeThreshold", L10n.t("app.config.triggers.safeThreshold.label"), 0.92, 0.7...0.98, globalOnly: true),
    ]
    /// An effect name: `off`, a built-in preset with a trigger, or a library entry.
    package static let triggerNamePattern = "^[a-z0-9][a-z0-9-]{0,39}$"

    /// `triggerUses`: use → effect name. Global only. An effect name is checked against the library afterwards
    /// (`checkTriggerReferences`), since the blocks are read one at a time.
    package struct TriggerUses: ConfigurationBlock {
        package static let key = "triggerUses"
        private var chosen: [String: String] = [:]
        package init() {}
        /// The effect a use plays: the chosen one, or the use's default. `safety-wall` (before CFG-TRIGGER the one use
        /// for both walls; still what `--safe-trigger` and the wall's call site name) reads the right wall and sets both.
        package subscript(use name: String) -> String {
            get {
                if name == "safety-wall" { return self[use: "safety-wall-right"] }
                return chosen[name] ?? ConfigNames.shipped.triggerUse(name)?.effect ?? name
            }
            set {
                if name == "safety-wall" { self[use: "safety-wall-left"] = newValue; self[use: "safety-wall-right"] = newValue; return }
                chosen[name] = newValue == ConfigNames.shipped.triggerUse(name)?.effect ? nil : newValue
            }
        }
        /// Every name a use refers to now.
        package var referenced: [(use: String, effect: String)] { ConfigNames.shipped.triggerUses.map { ($0.name, self[use: $0.name]) } }
        package static var fields: [ConfigurationField<Self>] {
            ConfigNames.shipped.triggerUses.map { use in
                .init(name: use.name, label: use.label,
                      parse: { $0[use: use.name] = try Configuration.text($1, $2, matching: triggerNamePattern, maxLength: 40) },
                      write: { $0[use: use.name] }, equal: { $0[use: use.name] == $1[use: use.name] },
                      setting: ["kind": "choice", "options": (["off"] + ConfigNames.shipped.triggerPresets).map { ["value": $0, "label": $0 == "off" ? L10n.t("app.config.triggers.off.name") : $0] }])
            } + [
                // Read only: an older file's one wall for both sides; written back as the two.
                .init(name: "safety-wall", label: L10n.t("app.config.triggers.safetyWall.label"),
                      parse: { $0[use: "safety-wall"] = try Configuration.text($1, $2, matching: triggerNamePattern, maxLength: 40) },
                      write: { _ in nil }, equal: { _, _ in true }, setting: ["kind": "legacy"]),
            ]
        }
    }

    /// CFG-TRIGGER · `triggerEffects`: the user's effects (`library`, by name) and each app's resting effect on L2 / R2
    /// (`apps`, by bundle id). Global only; the app table is keyed here because no block may sit inside `apps.<id>`.
    package struct TriggerEffects: ConfigurationBlock {
        package static let key = "triggerEffects"
        package static let maxEffects = 64, maxApps = 64
        package struct Entry: Equatable {
            package var label: String?
            /// Which trigger it was made for (`dualsense-trigger-presets` v1's `trigger`): L2, R2 or both.
            package var trigger = "both"
            package var effect: TriggerZoneEffect
            package var json: [String: Any] {
                var o: [String: Any] = ["trigger": trigger, "effect": effect.json]
                if let label { o["label"] = label }
                return o
            }
        }
        package struct Resting: Equatable {
            package var l2: String?, r2: String?
            package init(l2: String? = nil, r2: String? = nil) { self.l2 = l2; self.r2 = r2 }
        }
        package var library: [String: Entry] = [:]
        package var apps: [String: Resting] = [:]
        /// PROFILE-VIEW §18: Global's resting effect; an app that sets no effect on a side gets Global's there.
        package var global = Resting()
        package init() {}
        /// What `app`'s triggers rest at: its own side, else Global's (`off` stays off).
        package func resting(for app: String?) -> Resting {
            let own = app.flatMap { apps[$0] }
            return Resting(l2: own?.l2 ?? global.l2, r2: own?.r2 ?? global.r2)
        }

        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .init(name: "library", label: L10n.t("app.config.triggers.library.label"), parse: { block, value, path in
                guard case .object(let entries) = value, entries.count <= maxEffects else { throw Invalid(path, L10n.t("app.config.triggers.library.shape.error", ["maxEffects": maxEffects])) }
                var library: [String: Entry] = [:]
                for (name, value) in entries {
                    let at = path + "." + name
                    guard name.range(of: triggerNamePattern, options: .regularExpression) != nil else { throw Invalid(at, L10n.t("app.config.triggers.library.name.error")) }
                    guard name != "off", !ConfigNames.shipped.triggerPresets.contains(name) else { throw Invalid(at, L10n.t("app.config.triggers.library.builtinName.error")) }
                    let fields = try Configuration.object(value, at, keys: ["label", "trigger", "effect"])
                    guard let effect = fields["effect"] else { throw Invalid(at + ".effect", L10n.t("app.config.triggers.library.effect.error")) }
                    library[name] = Entry(
                        label: try fields["label"].map { try Configuration.text($0, at + ".label", matching: "^[^\\u0000-\\u001f]{1,40}$", maxLength: 40) },
                        trigger: try fields["trigger"].map { try Configuration.choice($0, at + ".trigger", ["L2", "R2", "both"]) } ?? "both",
                        effect: try TriggerZoneEffect.parse(effect, at + ".effect"))
                }
                block.library = library
            }, write: { $0.library.mapValues(\.json) }, equal: { $0.library == $1.library }, setting: ["kind": "triggerLibrary"]),
            .init(name: "apps", label: L10n.t("app.config.triggers.apps.label"), parse: { block, value, path in
                guard case .object(let entries) = value, entries.count <= maxApps else { throw Invalid(path, L10n.t("app.config.triggers.apps.shape.error", ["maxApps": maxApps])) }
                var apps: [String: Resting] = [:]
                for (bundle, value) in entries {
                    let at = path + "." + bundle
                    guard AppRef.isValidKey(bundle) else { throw Invalid(at, L10n.t("app.config.triggers.apps.bundle.error")) }
                    let sides = try Configuration.object(value, at, keys: ["l2", "r2"])
                    func side(_ key: String) throws -> String? {
                        try sides[key].map { try Configuration.text($0, at + "." + key, matching: triggerNamePattern, maxLength: 40) }
                    }
                    apps[bundle] = Resting(l2: try side("l2"), r2: try side("r2"))
                }
                block.apps = apps
            }, write: { $0.apps.mapValues { r in var o: [String: Any] = [:]; o["l2"] = r.l2; o["r2"] = r.r2; return o } },
               equal: { $0.apps == $1.apps }, setting: ["kind": "triggerApps"]),
            .init(name: "global", label: L10n.t("app.config.triggers.global.label"), parse: { block, value, path in
                let sides = try Configuration.object(value, path, keys: ["l2", "r2"])
                func side(_ key: String) throws -> String? {
                    try sides[key].map { try Configuration.text($0, path + "." + key, matching: triggerNamePattern, maxLength: 40) }
                }
                block.global = Resting(l2: try side("l2"), r2: try side("r2"))
            }, write: { r in r.global == Resting() ? nil : { var o: [String: Any] = [:]; o["l2"] = r.global.l2; o["r2"] = r.global.r2; return o }() },
               equal: { $0.global == $1.global }, setting: ["kind": "hidden"]),
        ]
        /// Every name an app refers to is an effect.
        package func check(at path: String) throws {
            for (key, name) in [("l2", global.l2), ("r2", global.r2)] {
                if let name, !knows(name) { throw Invalid(path + ".global." + key, L10n.t("app.config.triggers.effect.unknown.error", ["name": name])) }
            }
            for (bundle, resting) in apps.sorted(by: { $0.key < $1.key }) {
                for (key, name) in [("l2", resting.l2), ("r2", resting.r2)] {
                    if let name, !knows(name) { throw Invalid(path + ".apps." + bundle + "." + key, L10n.t("app.config.triggers.effect.unknown.error", ["name": name])) }
                }
            }
        }
        /// `off`, a built-in preset with a trigger, or one of the library.
        package func knows(_ name: String) -> Bool { name == "off" || ConfigNames.shipped.triggerPresets.contains(name) || library[name] != nil }
    }

    /// CFG-TRIGGER: every use names an effect that exists (the library is another block, so this runs on the whole file).
    package static func checkTriggerReferences(_ c: Self) throws {
        for (use, name) in c.triggerUses.referenced where !c.triggerEffects.knows(name) {
            throw Invalid("triggerUses." + use, L10n.t("app.config.triggers.effect.unknown.error", ["name": name]))
        }
    }
}

extension Configuration.Parameters {
    package var safeThreshold: Double { numbers["safeThreshold"]! }
}
