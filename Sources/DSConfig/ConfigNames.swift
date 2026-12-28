import Foundation
import VoiceCoil

/// AC-CORE: every name a configuration may refer to that the App defines — voice-coil cues, the events that play them,
/// light states (with their shipped looks) and their priority, trigger uses and the presets a trigger may play.
///
/// The library validates on its own (an offline `dsctl` has no App), so this data is its own: the committed, generated
/// `ConfigNames+Shipped.swift` (a JSON literal, so no resource bundle and no packaging change). The App's `Names.table`
/// stays where the names are defined; a golden test in ds-padTests checks that the committed data is exactly what the
/// App's table gives, and tells how to regenerate it.
package struct ConfigNames: Equatable {
    package struct LightState: Equatable {
        package var look: LightLook
        /// A notice state (it may carry a `duration`).
        package var timed: Bool
        package init(look: LightLook, timed: Bool) { self.look = look; self.timed = timed }
    }
    package struct TriggerUseName: Equatable {
        package var name: String
        /// The dictionary key of its label.
        package var labelKey: String
        /// What it plays by default (a built-in preset, or `off`).
        package var effect: String
        package init(name: String, labelKey: String, effect: String) { self.name = name; self.labelKey = labelKey; self.effect = effect }
        package var label: String { L10n.t(labelKey) }
    }

    /// Every built-in cue, sorted.
    package var cues: [String] = []
    /// The built-in cues an event may play (those with a voice-coil sound; not the trigger-only presets), sorted.
    package var coilCues: [String] = []
    /// Event → the cue it plays by default.
    package var events: [String: String] = [:]
    package var lightStates: [String: LightState] = [:]
    /// Highest first. A light state not listed here is never shown.
    package var lightPriority: [String] = []
    /// In the order the settings page lists them.
    package var triggerUses: [TriggerUseName] = []
    /// The built-in presets with a trigger: the effects every use may pick besides the library's.
    package var triggerPresets: [String] = []

    package init(cues: [String], coilCues: [String], events: [String: String], lightStates: [String: LightState],
                 lightPriority: [String], triggerUses: [TriggerUseName], triggerPresets: [String]) {
        self.cues = cues.sorted(); self.coilCues = coilCues.sorted(); self.events = events; self.lightStates = lightStates
        self.lightPriority = lightPriority; self.triggerUses = triggerUses; self.triggerPresets = triggerPresets
    }

    package static let shipped: ConfigNames = {
        guard let names = try? ConfigNames(json: Data(shippedJSON.utf8)) else { fatalError("ConfigNames+Shipped.swift does not parse") }
        return names
    }()

    package func knowsCue(_ name: String) -> Bool { cueSet.contains(name) }
    private var cueSet: Set<String> { Set(cues) }
    package func triggerUse(_ name: String) -> TriggerUseName? { triggerUses.first { $0.name == name } }

    // MARK: The file's form

    /// The JSON the generated file holds: sorted keys, two-space indent; a light color is written as its exact floats
    /// (the shipped colors are not whole bytes).
    package func json() -> String {
        func look(_ l: LightLook) -> [String: Any] {
            var o: [String: Any] = ["period": l.period, "min": l.min, "max": l.max, "curve": l.curve, "duty": l.duty]
            if let c = l.color { o["color"] = [Double(c.r), Double(c.g), Double(c.b)] }
            if let e = l.effect { o["effect"] = e.rawValue }
            if let d = l.duration { o["duration"] = d }
            if let p = l.player { o["player"] = LightNames.pattern(p) }
            return o
        }
        let object: [String: Any] = [
            "cues": cues, "coilCues": coilCues, "events": events,
            "lightStates": lightStates.mapValues { ["timed": $0.timed, "look": look($0.look)] },
            "lightPriority": lightPriority,
            "triggerUses": triggerUses.map { ["name": $0.name, "label": $0.labelKey, "effect": $0.effect] },
            "triggerPresets": triggerPresets,
        ]
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    package init(json data: Data) throws {
        struct Bad: Error {}
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Bad() }
        func strings(_ key: String) throws -> [String] { guard let v = o[key] as? [String] else { throw Bad() }; return v }
        guard let events = o["events"] as? [String: String], let states = o["lightStates"] as? [String: [String: Any]],
              let uses = o["triggerUses"] as? [[String: String]] else { throw Bad() }
        var lightStates: [String: LightState] = [:]
        for (name, entry) in states {
            guard let timed = entry["timed"] as? Bool, let l = entry["look"] as? [String: Any] else { throw Bad() }
            var look = LightLook()
            if let c = l["color"] as? [Double], c.count == 3 { look.color = LightRGB(Float(c[0]), Float(c[1]), Float(c[2])) }
            if let e = l["effect"] as? String { look.effect = LightLook.Effect(rawValue: e) }
            if let v = l["period"] as? Double { look.period = v }
            if let v = l["min"] as? Double { look.min = v }
            if let v = l["max"] as? Double { look.max = v }
            if let v = l["curve"] as? Double { look.curve = v }
            if let v = l["duty"] as? Double { look.duty = v }
            if let v = l["duration"] as? Double { look.duration = v }
            if let p = l["player"] as? String { look.player = LightNames.player(p) }
            lightStates[name] = LightState(look: look, timed: timed)
        }
        self.init(cues: try strings("cues"), coilCues: try strings("coilCues"), events: events, lightStates: lightStates,
                  lightPriority: try strings("lightPriority"),
                  triggerUses: try uses.map { guard let n = $0["name"], let l = $0["label"], let e = $0["effect"] else { throw Bad() }; return .init(name: n, labelKey: l, effect: e) },
                  triggerPresets: try strings("triggerPresets"))
    }

    /// The generated file, whole.
    package func shippedSource() -> String {
        """
        // GENERATED by the golden test `ConfigNamesGoldenTests` (ds-padTests) from the App's `Names.table`. Do not edit.
        // To regenerate: DS_WRITE_CONFIG_NAMES=1 swift test --filter ConfigNamesGoldenTests

        extension ConfigNames {
            package static let shippedJSON = #\"\"\"
        \(json())
        \"\"\"#
        }

        """
    }
}

/// CFG-HAPTIC: the feels and strength range the coils offer (moved from `VoiceCoilHaptics`).
package enum CoilFeel {
    package static let feels = Material.allCases.map(\.rawValue) + ["motor"]
    package static let strengths = 0.1...1.5
}

extension Configuration {
    /// For a domain's parser: the value must name a known cue.
    package static func cueName(_ value: JSON, _ path: String) throws -> String {
        guard let name = value.text, ConfigNames.shipped.knowsCue(name) else { throw Invalid(path, L10n.t("app.names.unknownCue.error")) }
        return name
    }
    /// The cue name, or nil when it names no cue (for tests and callers that only ask).
    package static func validatedCueName(_ name: String) -> String? { try? cueName(.string(name), "$") }
}
