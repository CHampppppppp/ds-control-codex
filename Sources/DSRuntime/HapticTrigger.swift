import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil


/// CFG-CORE · 扳机 (TRIGGER): what a trigger is used for, and the effect each use plays. Call sites name the use
/// (`TriggerUse.sound("recording")`); `triggerUses` in the configuration picks the effect: a built-in preset with a
/// `trigger`, an effect of the library (`triggerEffects.library`), or `off` (CFG-TRIGGER). A new use is one entry here.
package struct TriggerUse {
    package let name: String
    package let label: String
    /// What it plays by default (a built-in preset, or `off`).
    package let effect: String

    package static func named(_ name: String) -> TriggerUse? { Names.table.triggerUses.first { $0.name == name } }
    /// The effect this use plays now (`safety-wall`: the right wall, the name the wall's call site and `--safe-trigger` use).
    package static func effect(_ use: String, in configuration: Configuration = .live) -> String { configuration.triggerUses[use: use] }
    /// What this use sends now: nil for `off` (or a name nothing defines).
    package static func sound(_ use: String, catalog: HapticPresets = .builtIn, in configuration: Configuration = .live) -> TriggerSound? {
        TriggerSound.named(effect(use, in: configuration), catalog: catalog, in: configuration)
    }
    /// Its 11 bytes, a vibration curve at its first vibrating zone.
    package static func bytes(_ use: String, catalog: HapticPresets = .builtIn, in configuration: Configuration = .live) -> [UInt8]? {
        sound(use, catalog: catalog, in: configuration)?.bytes
    }
    /// The built-in presets with a trigger: the effects every use may pick besides the library's.
    package static let builtIn: [String] = HapticPresets.builtIn.names.filter { (try? HapticPresets.builtIn.preset(named: $0).trigger) != nil }
    package init(name: String, label: String, effect: String) {
        self.name = name; self.label = label; self.effect = effect
    }
}

/// CFG-TRIGGER: an effect as it is sent — its bytes, and for a vibration curve the frequency of each zone (re-sent as
/// the trigger moves, `HapticPlayback.travel`).
package struct TriggerSound: Equatable {
    package let bytes: [UInt8]
    package let frequencies: [Int]?
    /// The bytes with the frequency of `zone` (0–9) when this is a vibration curve.
    package func bytes(zone: Int) -> [UInt8] {
        guard let frequencies, bytes.count == 11 else { return bytes }
        var out = bytes; out[9] = UInt8(frequencies[max(0, min(9, zone))]); return out
    }
    /// A built-in preset by name (as before), an effect of the library, or nil (`off`, unknown).
    package static func named(_ name: String, catalog: HapticPresets = .builtIn, in configuration: Configuration = .live) -> TriggerSound? {
        if name == "off" { return nil }
        if let entry = configuration.triggerEffects.library[name] { return entry.effect.sound }
        guard let bytes = try? catalog.preset(named: name).triggerBytes() else { return nil }
        return .init(bytes: bytes, frequencies: nil)
    }
    package init(bytes: [UInt8], frequencies: [Int]?) {
        self.bytes = bytes; self.frequencies = frequencies
    }
}

extension TriggerZoneEffect {
    package var sound: TriggerSound? { playedBytes.map { TriggerSound(bytes: $0, frequencies: zoneFrequencies) } }
}

extension Names {
    package static let triggers = Names(
        cues: TriggerCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: TriggerCue.allCases.map { .init(name: $0.event, cue: $0.event) },
        triggerUses: [
        // R2 / L2 past the safety threshold: the Return guard's walls (one use before CFG-TRIGGER: `safety-wall`).
        .init(name: "safety-wall-left", label: L10n.t("app.hapticTrigger.use.safetyWallLeft.label"), effect: "confirm-wall"),
        .init(name: "safety-wall-right", label: L10n.t("app.hapticTrigger.use.safetyWallRight.label"), effect: "confirm-wall"),
        // The Return confirmation being held.
        .init(name: "press-confirm", label: L10n.t("app.hapticTrigger.use.pressConfirm.label"), effect: "confirm-wall"),
        // Dictation running: a light pulse on R2.
        .init(name: "recording", label: L10n.t("app.hapticTrigger.use.recording.label"), effect: "recording-pulse"),
        // The interface mode: the front step on L2 / R2 that changes section.
        .init(name: "pad-section", label: L10n.t("app.hapticTrigger.use.padSection.label"), effect: "pad-section-step"),
        // M2: on a list's head that R2 opens (the memo form's 去向), R2 pulls like a drawer: it opens only at the bottom.
        .init(name: "pad-drawer", label: L10n.t("app.hapticTrigger.use.padDrawer.label"), effect: "pad-drawer-pull"),
        // CFG-TRIGGER: both triggers pulled toward the skill wheel, before it opens.
        .init(name: "wheel-approach", label: L10n.t("app.hapticTrigger.use.wheelApproach.label"), effect: "off"),
        // CFG-TRIGGER: while the macro layer is held (both triggers).
        .init(name: "macro-layer", label: L10n.t("app.hapticTrigger.use.macroLayer.label"), effect: "off"),
    ])
}
