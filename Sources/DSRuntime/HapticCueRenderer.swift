import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

// AC-CORE: the renderer plays through `VoiceCoilHaptics`, so it stays in the App; the cue model and the timing the
// configuration check needs (`HapticCueTiming`) are in the `DSConfig` library.
/// Renders a cue of the library for the coils. Pure apart from reading assets (cached by path and modification date).
package struct HapticCueRenderer {
    package var materials: [String: HapticMaterial]
    package var voicing: FeedbackCatalog.Voicing
    package var feel: String
    package var strength: Double
    package var pan: Double = 0
    package var asset: (String) throws -> (L: [Float], R: [Float]) = HapticAssetCache.shared.samples

    package static let rate = defaultSampleRate
    package static var maxSamples: Int { Int(HapticLimits.cueSeconds * rate) }

    /// The material a name stands for: "feel" is the chosen feel (motor, or an unknown name, plays rubber, as the
    /// wheel's tick always has).
    package func material(_ name: String?) -> HapticMaterial {
        let key = name == nil || name == "feel" ? feel : name!
        return materials[key] ?? materials["rubber"] ?? HapticMaterial(.rubber)
    }

    package func grain(_ hit: HapticCueLayer.Hit, pan: Double) -> Grain {
        var grain: Grain
        switch hit.kind {
        case .tap: grain = .tap(amp: hit.amp * strength, pan: pan, freq: 230 * hit.pitch)
        case .thump: grain = .thump(amp: hit.amp * strength, pan: pan, freq: 110 * hit.pitch)
        case .impact: grain = material(hit.material).impact(amp: hit.amp * strength, pan: pan, pitchScale: hit.pitch)
        }
        if hit.delay > 0 { grain.delay = hit.delay }
        return grain
    }

    /// One layer on its own, from its start. Each kind is limited the way its built-in counterpart is: grains and
    /// hits soft-clipped (like the web layer's and the wheel's cues), a clip normalised to 0.99 by `Clip.render` (as in
    /// the lab) and then scaled by the strength, a motor timeline as `VoiceCoilHaptics.render` plays a preset.
    package func render(_ layer: HapticCueLayer) throws -> (L: [Float], R: [Float]) {
        let seed = UInt32(clamping: layer.seed)
        let place = { (own: Double) in layer.followPan ? max(-1, min(1, self.pan)) : own }
        switch layer.content {
        case .grains(let grains):
            let scaled = grains.map { g -> Grain in var g = g; g.amp *= strength; g.pan = place(g.pan); return g }
            return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(scaled, seed: seed))
        case .hits(let hits):
            return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(hits.map { grain($0, pan: place($0.pan)) }, seed: seed))
        case .clip(let clip):
            let sound = clip.render(seed: seed)
            let scale = Float(strength)
            return (sound.L.map { $0 * scale }, sound.R.map { $0 * scale })
        case .pulses(let pulses):
            let preset = HapticPreset(name: "cue", feel: "cue", purpose: "cue", trigger: nil, pulses: pulses)
            let sound = VoiceCoilHaptics.render(preset, feel: feel, strength: strength, materials: materials, voicing: voicing)
            return (sound.L, sound.R)
        case let .asset(path, gain):
            let samples = try asset(path)
            let scale = Float(gain * strength)
            return (samples.L.map { $0 * scale }, samples.R.map { $0 * scale })
        case .envelope(let envelope):
            return envelope.render(strength: strength, pan: place(envelope.pan), seed: seed)
        }
    }

    /// The whole cue: layers added at their starts, cut at 3 s, and held within ±1 (the hardware floor). A single
    /// layer is already within it, so a copy of a built-in cue plays the built-in's samples.
    package func render(_ cue: HapticCueDefinition) throws -> (L: [Float], R: [Float]) {
        var left: [Float] = [], right: [Float] = []
        for layer in cue.layers where !layer.muted {
            let sound = try render(layer)
            let offset = min(Self.maxSamples, Int((layer.at * Self.rate).rounded()))
            let end = min(Self.maxSamples, offset + max(sound.L.count, sound.R.count))
            if end > left.count { left += [Float](repeating: 0, count: end - left.count); right += [Float](repeating: 0, count: end - right.count) }
            for i in 0..<max(0, min(sound.L.count, end - offset)) { left[offset + i] += sound.L[i] }
            for i in 0..<max(0, min(sound.R.count, end - offset)) { right[offset + i] += sound.R[i] }
        }
        if left.isEmpty { return ([0], [0]) }
        let limit = { (x: Float) -> Float in x.isFinite ? max(-1, min(1, x)) : 0 }
        return (left.map(limit), right.map(limit))
    }

    /// How long a layer can sound, for the 3-second check (`HapticCueTiming.seconds`, in the configuration library).
    package static func seconds(_ layer: HapticCueLayer, materials: [String: HapticMaterial], voicing: FeedbackCatalog.Voicing,
                        assetSeconds: (String) throws -> Double) rethrows -> Double {
        try HapticCueTiming.seconds(layer, materials: materials, voicing: voicing, assetSeconds: assetSeconds)
    }
    package init(materials: [String: HapticMaterial], voicing: FeedbackCatalog.Voicing, feel: String, strength: Double, pan: Double = 0, asset: @escaping (String) throws -> (L: [Float], R: [Float]) = HapticAssetCache.shared.samples) {
        self.materials = materials; self.voicing = voicing; self.feel = feel; self.strength = strength; self.pan = pan; self.asset = asset
    }
}
