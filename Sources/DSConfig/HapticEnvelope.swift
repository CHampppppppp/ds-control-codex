// CFG-HAPTIC 改版（工作台）: a cue layer drawn as curves — the amplitude over time (points, each segment with its own
// bend), the frequency over time (points, glided on a log scale), the timbre as the relative strength of harmonics 1–8,
// a noise share and a side. The workbench edits one of these; the configuration keeps every other layer kind.
//
//   "envelope": { "amp": [{"t": 0, "v": 0}, {"t": 0.004, "v": 1}, {"t": 0.3, "v": 0, "bend": 3}],
//                 "freq": [{"t": 0, "hz": 180}, {"t": 0.3, "hz": 120}],
//                 "harmonics": [1, 0.3], "noise": 0.2, "pan": 0 }
//
// The sound is the sum of the harmonics on the gliding frequency, mixed with low-passed noise as a grain mixes it
// (`GrainVoice`), shaped by the amplitude curve, panned with `panGains` and soft-clipped like grains.
import Foundation
import VoiceCoil

package struct HapticEnvelope: Equatable {
    package struct AmpPoint: Equatable {
        package var t: Double; package var v: Double; package var bend: Double = 1
        package init(t: Double, v: Double, bend: Double = 1) { self.t = t; self.v = v; self.bend = bend }
    }
    package struct FreqPoint: Equatable {
        package var t: Double; package var hz: Double
        package init(t: Double, hz: Double) { self.t = t; self.hz = hz }
    }
    package var amp: [AmpPoint]
    package var freq: [FreqPoint]
    package var harmonics: [Double] = [1]
    package var noise: Double = 0
    package var pan: Double = 0

    package static let points = 2...16, freqPoints = 1...16, harmonicCount = 1...8
    package static let value = 0.0...1.5, hz = 20.0...1000.0, bend = 0.1...10.0

    /// Where the sound ends: the last amplitude point.
    package var seconds: Double { amp.last?.t ?? 0 }

    /// Segment shape: 1 is straight; above 1 it moves fast first and settles (a natural decay), below 1 slow first.
    package static func shape(_ x: Double, bend: Double) -> Double { 1 - pow(1 - max(0, min(1, x)), bend) }

    package func ampAt(_ t: Double) -> Double {
        guard let first = amp.first else { return 0 }
        if t <= first.t { return t < first.t ? 0 : first.v }
        for (a, b) in zip(amp, amp.dropFirst()) where t <= b.t {
            return a.v + (b.v - a.v) * Self.shape((t - a.t) / max(1e-9, b.t - a.t), bend: b.bend)
        }
        return 0
    }
    package func freqAt(_ t: Double) -> Double {
        guard let first = freq.first else { return 100 }
        if t <= first.t { return first.hz }
        for (a, b) in zip(freq, freq.dropFirst()) where t <= b.t {
            return a.hz * pow(b.hz / a.hz, (t - a.t) / max(1e-9, b.t - a.t))
        }
        return freq.last!.hz
    }

    /// The layer's samples at `amp × strength`, placed at `pan` (the layer's own, or the event's when it follows it).
    package func render(strength: Double, pan: Double, seed: UInt32, rate: Double = defaultSampleRate) -> (L: [Float], R: [Float]) {
        let count = max(1, Int(seconds * rate) + 1)
        var left = [Float](repeating: 0, count: count), right = left
        let (gl, gr) = panGains(pan)
        let total = max(1e-9, harmonics.reduce(0, +))
        var rng = Rng(seed: seed), lowpass = VoiceCoil.Biquad(), phase = 0.0, lastCutoff = -1.0
        for i in 0..<count {
            let t = Double(i) / rate
            let f = freqAt(t)
            phase += 2 * .pi * f / rate
            if phase > 2 * .pi * 1000 { phase = phase.truncatingRemainder(dividingBy: 2 * .pi) }
            var tone = 0.0
            for (k, h) in harmonics.enumerated() where h > 0 && Double(k + 1) * f < rate * 0.45 { tone += h * sin(Double(k + 1) * phase) }
            tone /= total
            var s = tone
            if noise > 0 {
                let cutoff = max(200, f * 3)
                if abs(cutoff - lastCutoff) > 1 { lowpass.setLowpass(cutoff, q: 0.7, sampleRate: rate); lastCutoff = cutoff }
                let white: Double = rng.next() * 2 - 1
                let filtered: Double = lowpass.process(white)
                s = tone * (1 - noise) + filtered * noise * 2
            }
            let level: Double = ampAt(t) * strength
            let v: Double = s * level
            left[i] = softClip(Float(v * gl)); right[i] = softClip(Float(v * gr))
        }
        return (left, right)
    }
    package init(amp: [AmpPoint], freq: [FreqPoint], harmonics: [Double] = [1], noise: Double = 0, pan: Double = 0) { self.amp = amp; self.freq = freq; self.harmonics = harmonics; self.noise = noise; self.pan = pan }
}

extension HapticCueParser {
    package static func envelope(_ value: Configuration.JSON, _ path: String) throws -> HapticEnvelope {
        typealias E = HapticEnvelope
        var f = try HapticFields(value, path)
        let ampItems = try f.array("amp", max: E.points.upperBound)
        guard ampItems.count >= E.points.lowerBound else { throw Configuration.Invalid(path + ".amp", L10n.t("app.hapticEnvelope.ampPoints.error", ["points": E.points.lowerBound])) }
        let amp = try ampItems.enumerated().map { i, item -> E.AmpPoint in
            var p = try HapticFields(item, path + ".amp[\(i)]")
            let point = E.AmpPoint(t: try p.number("t", 0...HapticLimits.cueSeconds), v: try p.number("v", E.value),
                                   bend: try p.optionalNumber("bend", E.bend) ?? 1)
            try p.complete()
            return point
        }
        let freqItems = try f.array("freq", max: E.freqPoints.upperBound)
        guard freqItems.count >= E.freqPoints.lowerBound else { throw Configuration.Invalid(path + ".freq", L10n.t("app.hapticEnvelope.freqPoints.error")) }
        let freq = try freqItems.enumerated().map { i, item -> E.FreqPoint in
            var p = try HapticFields(item, path + ".freq[\(i)]")
            let point = E.FreqPoint(t: try p.number("t", 0...HapticLimits.cueSeconds), hz: try p.number("hz", E.hz))
            try p.complete()
            return point
        }
        for (name, times) in [("amp", amp.map(\.t)), ("freq", freq.map(\.t))] where zip(times, times.dropFirst()).contains(where: { $0 >= $1 }) {
            throw Configuration.Invalid(path + "." + name, L10n.t("app.hapticEnvelope.order.error"))
        }
        var harmonics = [1.0]
        if f.has("harmonics") {
            let items = try f.array("harmonics", max: E.harmonicCount.upperBound)
            harmonics = try items.enumerated().map { i, item in try Configuration.number(item, path + ".harmonics[\(i)]", HapticLimits.unit) }
            guard harmonics.contains(where: { $0 > 0 }) else { throw Configuration.Invalid(path + ".harmonics", L10n.t("app.hapticEnvelope.harmonics.error")) }
        }
        let envelope = HapticEnvelope(amp: amp, freq: freq, harmonics: harmonics,
                                      noise: try f.optionalNumber("noise", HapticLimits.unit) ?? 0,
                                      pan: try f.optionalNumber("pan", HapticLimits.pan) ?? 0)
        try f.complete()
        return envelope
    }
}

extension HapticCueJSON {
    package static func envelope(_ e: HapticEnvelope) -> [String: Any] {
        var out: [String: Any] = [
            "amp": e.amp.map { p -> [String: Any] in var o: [String: Any] = ["t": p.t, "v": p.v]; if p.bend != 1 { o["bend"] = p.bend }; return o },
            "freq": e.freq.map { ["t": $0.t, "hz": $0.hz] },
        ]
        if e.harmonics != [1] { out["harmonics"] = e.harmonics }
        if e.noise != 0 { out["noise"] = e.noise }
        if e.pan != 0 { out["pan"] = e.pan }
        return out
    }
}
