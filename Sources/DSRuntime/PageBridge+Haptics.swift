import DSConfig
import Foundation
import VoiceCoil

/// CFG-HAPTIC: the 「音圈」 page's commands (design 2.5). Saving, binding and deleting go through the configuration's
/// own path (`applyConfig` with `haptics.…`); these only describe, render, play and move files.
extension PageBridge {
    package static func haptic(_ request: Request, _ body: () throws -> [String: Any]) {
        do { request.finish(true, try body()) }
        catch let invalid as Configuration.Invalid { request.fail("INVALID_CONFIG", invalid.description) }
        catch { request.fail("IO_ERROR", "\(error)") }
    }

    /// The built-in cues, events, materials, clip presets and limits, and how the configuration in effect plays them.
    package static var hapticCatalog: [String: Any] {
        let haptics = Configuration.live.haptics
        let coil = Set(HapticCueRouting.builtInCoilCues)
        let cues: [[String: Any]] = Names.table.cues.keys.sorted().filter { coil.contains($0) }.map { name in
            let preset = try? HapticPresets.builtIn.preset(named: name)
            let copy = HapticBuiltInCues.definition(name)
            let sound = try? HapticCueRouting.render(cue: name, feel: haptics.feel, strength: 1, pan: 0, haptics: Configuration.Haptics())
            return ["name": name, "kind": preset == nil ? "grains" : "preset", "label": preset.map { L10n.of("app.hapticPreset", "\($0.name).status", fallback: $0.purpose) } ?? NSNull(),
                    "seconds": Double(sound?.L.count ?? 0) / defaultSampleRate,
                    "copy": copy.map(HapticCueJSON.cue) ?? NSNull()]
        }
        let events: [[String: Any]] = Names.table.events.values.sorted { $0.name < $1.name }.map { event in
            ["name": event.name, "cue": event.cue, "alwaysOn": Configuration.Haptics.alwaysOn.contains(event.name)]
        }
        return ["cues": cues, "events": events,
                "materials": HapticMaterial.builtIn.mapValues(HapticCueJSON.material),
                "clipPresets": Clip.presets.map(HapticCueJSON.clip),
                "voicing": HapticCueJSON.voicing(Configuration.Haptics.defaultVoicing),
                "limits": HapticLimits.json, "feel": VoiceCoilHaptics.shared.feel, "strength": VoiceCoilHaptics.shared.strength]
    }

    package static let hapticCommands: [String: Command] = [
        "hapticCatalog": .init([]) { request in haptic(request) { hapticCatalog } },
        /// `name` (a cue in effect) or `cue` (a definition, unsaved); `materials` / `voicing` / `cues` the page's unsaved
        /// ones; `gain` an event's strength; `feel` a material to hear it as.
        "hapticRender": .init([], optional: ["name", "cue", "materials", "voicing", "cues", "gain", "feel"]) { request in
            haptic(request) { HapticStudio.summary(try studioSound(request)) }
        },
        "hapticPreview": .init([], optional: ["name", "cue", "materials", "voicing", "cues", "gain", "feel"]) { request in
            haptic(request) {
                let sound = try studioSound(request)
                var summary = HapticStudio.summary(sound)
                summary["played"] = HapticStudio.shared.preview(sound)
                return summary
            }
        },
        "hapticStop": .init([]) { request in HapticStudio.shared.port.stop(); request.finish(true, [:]) },
        "hapticImport": .init([]) { request in
            haptic(request) {
                guard let imported = try HapticStudio.shared.importFile() else { return ["path": NSNull()] }
                return ["path": imported.path, "seconds": imported.seconds]
            }
        },
        "hapticExport": .init(["fileName"], optional: ["name", "cue", "materials", "voicing", "cues"]) { request in
            haptic(request) {
                let sound = try studioSound(request, strength: 1)
                return ["path": try HapticStudio.shared.export(sound, name: request.payload["fileName"] as? String ?? "haptic") ?? NSNull()]
            }
        },
        /// The page's actions' voice-coil cues (`HapticEditorCue` in `HapticCues.swift`).
        "hapticEvent": .init(["name"]) { request in
            guard let name = request.payload["name"] as? String, HapticEditorCue.allCases.contains(where: { $0.event == name }) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.haptics.unknown.error")); return
            }
            request.finish(true, ["played": HapticEvents.shared.emit(name)])
        },
    ]

    private static func studioSound(_ request: Request, strength: Double? = nil) throws -> (L: [Float], R: [Float]) {
        let p = request.payload
        let studio = HapticStudio.shared
        let block = try studio.block(materials: p["materials"], voicing: p["voicing"], cues: p["cues"])
        let gain = (p["gain"] as? NSNumber)?.doubleValue ?? 1
        guard gain.isFinite, HapticLimits.eventGain.contains(gain) else { throw Configuration.Invalid("gain", L10n.t("app.bridge.haptics.gain.error")) }
        var feel = p["feel"] as? String
        if let name = feel, block.allMaterials[name] == nil, name != "motor" { feel = nil }
        return try studio.render(name: p["name"] as? String, cue: p["cue"], block: block, gain: gain, feel: feel, strength: strength)
    }
}
