// CFG-TRIGGER · 扳机效果：实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/effects.ts 与 dsControl.ts 的 Swift 版，
// 逐行移植；效果模型、曲线和 11 字节编码来自 DualSense Haptic Designer（Jellybit/DualSense-Haptic-Designer，提交 e4653e82，
// MIT，见 THIRD_PARTY_NOTICES.md）。
// 改动：实验室在编码时把越界参数夹到范围里；配置是强校验（设计 §2.1），这里在解析时越界就拒收，编码不再夹。
import Foundation

/// A point of a drawn curve: x = zone coordinate 0–10 (zone z spans z..z+1), y = strength 0–8; vibration points may carry
/// their own frequency `f` (Hz), otherwise the effect's `frequency` is used.
package struct TriggerCurvePoint: Equatable {
    package var x: Double, y: Double, f: Double?
    package init(x: Double, y: Double, f: Double? = nil) { self.x = x; self.y = y; self.f = f }
}

/// An effect as the lab's editor (and the `dualsense-trigger-presets` v1 format) describes it.
package enum TriggerZoneEffect: Equatable {
    case off
    case forceCurve([TriggerCurvePoint])
    case vibrationCurve([TriggerCurvePoint], frequency: Int)
    case feedback(position: Int, strength: Int)
    case weapon(start: Int, end: Int, strength: Int)
    case vibration(position: Int, amplitude: Int, frequency: Int)
    case multiFeedback([Int])
    case slope(start: Int, end: Int, startStrength: Int, endStrength: Int, down: Bool)
    case multiVibration(frequency: Int, amplitudes: [Int])
    case bow(start: Int, end: Int, strength: Int, snapForce: Int)
    case galloping(start: Int, end: Int, firstFoot: Int, secondFoot: Int, frequency: Int)
    case machine(start: Int, end: Int, amplitudeA: Int, amplitudeB: Int, frequency: Int, period: Int)
    case raw([UInt8])

    /// The lab's `TriggerMode`.
    package enum Mode {
        package static let off: UInt8 = 0x05, feedback: UInt8 = 0x21, bow: UInt8 = 0x22, galloping: UInt8 = 0x23
        package static let weapon: UInt8 = 0x25, vibration: UInt8 = 0x26, machine: UInt8 = 0x27
        /// Every mode a `raw` effect may start with (0x00: DS Control's own 「关」).
        package static let known: Set<UInt8> = [0x00, 0x05, 0x21, 0x22, 0x23, 0x25, 0x26, 0x27, 0x01, 0x02, 0x06, 0x11, 0x12]
    }
    package static let maxPoints = 32

    package var type: String {
        switch self {
        case .off: "off"
        case .forceCurve: "forceCurve"
        case .vibrationCurve: "vibrationCurve"
        case .feedback: "feedback"
        case .weapon: "weapon"
        case .vibration: "vibration"
        case .multiFeedback: "multiFeedback"
        case .slope(_, _, _, _, let down): down ? "slopeDown" : "slope"
        case .multiVibration: "multiVibration"
        case .bow: "bow"
        case .galloping: "galloping"
        case .machine: "machine"
        case .raw: "raw"
        }
    }
    package var isOff: Bool { if case .off = self { return true }; return false }

    // MARK: Curves (effects.ts)

    /// Straight-line interpolation of a per-point value along x; flat outside the points.
    private static func interpolate(_ points: [TriggerCurvePoint], _ x: Double, _ value: (TriggerCurvePoint) -> Double) -> Double {
        guard let first = points.first else { return 0 }
        if x <= first.x { return value(first) }
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            if x < b.x { return b.x == a.x ? value(b) : value(a) + (value(b) - value(a)) * (x - a.x) / (b.x - a.x) }
        }
        return value(points[points.count - 1])
    }
    /// JavaScript's `Math.round` (halves go up), which the lab's `clamp` uses.
    private static func round(_ v: Double) -> Int { Int((v + 0.5).rounded(.down)) }
    private static func clamp(_ v: Double, _ lo: Int, _ hi: Int) -> Int { max(lo, min(hi, round(v))) }

    package static func curveValue(_ points: [TriggerCurvePoint], _ x: Double) -> Double { interpolate(points, x) { $0.y } }
    /// Per-zone strengths 0–8: the curve's value at each zone's centre, rounded.
    package static func curveStrengths(_ points: [TriggerCurvePoint]) -> [Int] { (0..<10).map { clamp(curveValue(points, Double($0) + 0.5), 0, 8) } }
    /// Per-zone frequency 1–255 Hz of a vibration curve: the interpolated frequency at each zone's centre.
    package static func zoneFrequencies(_ points: [TriggerCurvePoint], fallback: Int) -> [Int] {
        (0..<10).map { z in
            let f = points.isEmpty ? Double(fallback) : interpolate(points, Double(z) + 0.5) { $0.f ?? Double(fallback) }
            return clamp(f, 1, 255)
        }
    }
    /// A vibration curve's frequency for each zone; nil for every other effect (one frequency, nothing to re-send).
    package var zoneFrequencies: [Int]? {
        if case .vibrationCurve(let points, let frequency) = self { return Self.zoneFrequencies(points, fallback: frequency) }
        return nil
    }
    package static func slopeStrengths(_ start: Int, _ end: Int, _ s0: Int, _ s1: Int) -> [Int] {
        let a = max(0, min(8, start)), b = max(a + 1, min(9, end))
        var out = Array(repeating: 0, count: 10)
        for i in a...b { out[i] = clamp(Double(s0) + Double(s1 - s0) * Double(i - a) / Double(b - a), 1, 8) }
        for i in stride(from: b + 1, to: 10, by: 1) { out[i] = max(1, min(8, s1)) }
        return out
    }

    // MARK: Encoding (effects.ts `encodeTrigger`)

    private static func zoneBytes(_ mode: UInt8, _ active: Int, _ packed: UInt32, tail: [Int] = []) -> [UInt8] {
        var out: [UInt8] = [mode, UInt8(active & 0xff), UInt8((active >> 8) & 0xff),
                            UInt8(packed & 0xff), UInt8((packed >> 8) & 0xff), UInt8((packed >> 16) & 0xff), UInt8((packed >> 24) & 0xff),
                            0, 0, 0, 0]
        for (i, b) in tail.enumerated() { out[7 + i] = UInt8(b & 0xff) }
        return out
    }
    private static func packed(_ values: [Int]) -> (active: Int, packed: UInt32) {
        var active = 0, packed: UInt32 = 0
        for i in 0..<10 {
            let s = max(0, min(8, values.indices.contains(i) ? values[i] : 0))
            if s > 0 { packed |= UInt32((s - 1) & 7) << UInt32(3 * i); active |= 1 << i }
        }
        return (active, packed)
    }
    package static let offBytes: [UInt8] = [Mode.off] + Array(repeating: 0, count: 10)
    private static func multiFeedback(_ strengths: [Int]) -> [UInt8] {
        let p = packed(strengths)
        return p.active == 0 ? offBytes : zoneBytes(Mode.feedback, p.active, p.packed)
    }
    private static func multiVibration(_ frequency: Int, _ amplitudes: [Int]) -> [UInt8] {
        let p = packed(amplitudes), f = max(0, min(255, frequency))
        return p.active == 0 || f == 0 ? offBytes : zoneBytes(Mode.vibration, p.active, p.packed, tail: [0, 0, f, 0])
    }

    /// The 11 bytes for the output report. `zone` (0–9, where the trigger is) picks a vibration curve's frequency;
    /// without it, the first vibrating zone's frequency.
    package func bytes(zone: Int? = nil) -> [UInt8] {
        switch self {
        case .off: return Self.offBytes
        case .feedback(let position, let strength):
            guard strength > 0 else { return Self.offBytes }
            return Self.multiFeedback((0..<10).map { $0 >= position ? strength : 0 })
        case .weapon(let start, let end, let strength):
            guard strength > 0 else { return Self.offBytes }
            let zones = (1 << start) | (1 << end)
            return [Mode.weapon, UInt8(zones & 0xff), UInt8((zones >> 8) & 0xff), UInt8(strength - 1), 0, 0, 0, 0, 0, 0, 0]
        case .vibration(let position, let amplitude, let frequency):
            return Self.multiVibration(frequency, (0..<10).map { $0 >= position ? amplitude : 0 })
        case .forceCurve(let points): return Self.multiFeedback(Self.curveStrengths(points))
        case .vibrationCurve(let points, let frequency):
            let amps = Self.curveStrengths(points)
            let z = zone ?? max(0, amps.firstIndex { $0 > 0 } ?? 0)
            return Self.multiVibration(Self.zoneFrequencies(points, fallback: frequency)[max(0, min(9, z))], amps)
        case .multiFeedback(let strengths): return Self.multiFeedback(strengths)
        case .slope(let start, let end, let s0, let s1, _): return Self.multiFeedback(Self.slopeStrengths(start, end, s0, s1))
        case .multiVibration(let frequency, let amplitudes): return Self.multiVibration(frequency, amplitudes)
        case .bow(let start, let end, let strength, let snap):
            let zones = (1 << start) | (1 << end), pair = ((strength - 1) & 7) | (((snap - 1) & 7) << 3)
            return [Mode.bow, UInt8(zones & 0xff), UInt8((zones >> 8) & 0xff), UInt8(pair & 0xff), UInt8((pair >> 8) & 0xff), 0, 0, 0, 0, 0, 0]
        case .galloping(let start, let end, let first, let second, let frequency):
            let zones = (1 << start) | (1 << end), ratio = (second & 7) | ((first & 7) << 3)
            return [Mode.galloping, UInt8(zones & 0xff), UInt8((zones >> 8) & 0xff), UInt8(ratio), UInt8(frequency), 0, 0, 0, 0, 0, 0]
        case .machine(let start, let end, let a, let b, let frequency, let period):
            let zones = (1 << start) | (1 << end), pair = (a & 7) | ((b & 7) << 3)
            return [Mode.machine, UInt8(zones & 0xff), UInt8((zones >> 8) & 0xff), UInt8(pair), UInt8(frequency), UInt8(period), 0, 0, 0, 0, 0]
        case .raw(let bytes): return bytes
        }
    }
    /// What the controller gets: nil when the effect sends nothing (either way of writing 「关」), so whatever sits below
    /// it in `HapticPlayback` shows through.
    package var playedBytes: [UInt8]? {
        let b = bytes()
        return (b[0] == 0x00 || b[0] == Mode.off) && b.dropFirst().allSatisfy { $0 == 0 } ? nil : b
    }

    // MARK: DS Control's old way of writing a trigger (dsControl.ts `toEffect`)

    /// The lab's shape for an old `{"kind": …}` trigger; the bytes stay the same (`dsControl.test.ts`, TriggerEffectTests).
    package init(_ old: HapticTrigger) {
        switch old.kind {
        case "feedback": self = .feedback(position: old.position!, strength: old.strength!)
        case "weapon": self = .weapon(start: old.start!, end: old.end!, strength: old.strength!)
        case "vibration": self = .vibration(position: old.position!, amplitude: old.amplitude!, frequency: old.frequencyHz!)
        case "slope": self = .slope(start: old.start!, end: old.end!, startStrength: old.startStrength!, endStrength: old.endStrength!, down: false)
        case "multiPosition": self = .multiFeedback(old.strengths!)
        case "bow": self = .bow(start: old.start!, end: old.end!, strength: old.strength!, snapForce: old.snapForce!)
        case "galloping": self = .galloping(start: old.start!, end: old.end!, firstFoot: old.firstFoot!, secondFoot: old.secondFoot!, frequency: old.frequency!)
        case "machine": self = .machine(start: old.start!, end: old.end!, amplitudeA: old.amplitudeA!, amplitudeB: old.amplitudeB!, frequency: old.frequency!, period: old.period!)
        default: self = .off
        }
    }
}

// MARK: JSON (the configuration and the page)

extension TriggerZoneEffect {
    package typealias JSON = Configuration.JSON
    private typealias Invalid = Configuration.Invalid

    /// Reads an effect, strictly: a value outside the hardware's range rejects it (design §2.1 rule 2). An old
    /// `{"kind": …}` trigger is read through `HapticTrigger` and converted (design §4.5).
    package static func parse(_ value: JSON, _ path: String) throws -> Self {
        guard let fields = value.fields else { throw Invalid(path, L10n.t("app.triggerZoneEffect.object.error")) }
        if fields["kind"] != nil {
            let data = try JSONSerialization.data(withJSONObject: plain(value))
            do { return Self(try JSONDecoder().decode(HapticTrigger.self, from: data)) }
            catch { throw Invalid(path, L10n.t("app.triggerZoneEffect.legacy.error", ["error": error])) }
        }
        guard let type = fields["type"]?.text else { throw Invalid(path + ".type", L10n.t("app.triggerZoneEffect.typeRequired.error")) }
        func keys(_ names: [String]) throws { _ = try Configuration.object(value, path, keys: Set(names + ["type"])) }
        func int(_ name: String, _ range: ClosedRange<Int>) throws -> Int {
            guard let v = fields[name] else { throw Invalid(path + "." + name, L10n.t("app.triggerZoneEffect.missing.error")) }
            return Int(try Configuration.number(v, path + "." + name, Double(range.lowerBound)...Double(range.upperBound), integer: true))
        }
        func ints(_ name: String, _ range: ClosedRange<Int>) throws -> [Int] {
            guard case .array(let list)? = fields[name], list.count == 10 else { throw Invalid(path + "." + name, L10n.t("app.triggerZoneEffect.tenNumbers.error")) }
            return try list.enumerated().map { i, v in
                Int(try Configuration.number(v, path + ".\(name)[\(i)]", Double(range.lowerBound)...Double(range.upperBound), integer: true))
            }
        }
        func points(vibration: Bool) throws -> [TriggerCurvePoint] {
            guard case .array(let list)? = fields["points"], (1...maxPoints).contains(list.count) else {
                throw Invalid(path + ".points", L10n.t("app.triggerZoneEffect.pointCount.error", ["max": maxPoints]))
            }
            var last = -Double.infinity
            return try list.enumerated().map { i, v in
                let at = path + ".points[\(i)]"
                let p = try Configuration.object(v, at, keys: vibration ? ["x", "y", "f"] : ["x", "y"])
                guard let x = p["x"], let y = p["y"] else { throw Invalid(at, L10n.t("app.triggerZoneEffect.pointShape.error")) }
                let point = TriggerCurvePoint(x: try Configuration.number(x, at + ".x", 0...10), y: try Configuration.number(y, at + ".y", 0...8),
                                              f: try p["f"].map { try Configuration.number($0, at + ".f", 1...255) })
                guard point.x >= last else { throw Invalid(at + ".x", L10n.t("app.triggerZoneEffect.pointOrder.error")) }
                last = point.x
                return point
            }
        }
        func span(_ starts: ClosedRange<Int>, _ ends: ClosedRange<Int>) throws -> (Int, Int) {
            let start = try int("start", starts), end = try int("end", ends)
            guard start < end else { throw Invalid(path + ".end", L10n.t("app.triggerZoneEffect.endAfterStart.error")) }
            return (start, end)
        }
        switch type {
        case "off": try keys([]); return .off
        case "forceCurve": try keys(["points"]); return .forceCurve(try points(vibration: false))
        case "vibrationCurve": try keys(["points", "frequency"]); return .vibrationCurve(try points(vibration: true), frequency: try int("frequency", 1...255))
        case "feedback": try keys(["position", "strength"]); return .feedback(position: try int("position", 0...9), strength: try int("strength", 0...8))
        case "weapon":
            try keys(["start", "end", "strength"]); let (s, e) = try span(2...7, 3...8)
            return .weapon(start: s, end: e, strength: try int("strength", 0...8))
        case "vibration":
            try keys(["position", "amplitude", "frequency"])
            return .vibration(position: try int("position", 0...9), amplitude: try int("amplitude", 0...8), frequency: try int("frequency", 0...255))
        case "multiFeedback": try keys(["strengths"]); return .multiFeedback(try ints("strengths", 0...8))
        case "slope", "slopeDown":
            try keys(["start", "end", "startStrength", "endStrength"]); let (s, e) = try span(0...8, 1...9)
            return .slope(start: s, end: e, startStrength: try int("startStrength", 1...8), endStrength: try int("endStrength", 1...8), down: type == "slopeDown")
        case "multiVibration":
            try keys(["frequency", "amplitudes"]); return .multiVibration(frequency: try int("frequency", 0...255), amplitudes: try ints("amplitudes", 0...8))
        case "bow":
            try keys(["start", "end", "strength", "snapForce"]); let (s, e) = try span(0...8, 1...8)
            return .bow(start: s, end: e, strength: try int("strength", 1...8), snapForce: try int("snapForce", 1...8))
        case "galloping":
            try keys(["start", "end", "firstFoot", "secondFoot", "frequency"]); let (s, e) = try span(0...8, 1...9)
            let first = try int("firstFoot", 0...6), second = try int("secondFoot", 1...7)
            guard first < second else { throw Invalid(path + ".secondFoot", L10n.t("app.triggerZoneEffect.secondFoot.error")) }
            return .galloping(start: s, end: e, firstFoot: first, secondFoot: second, frequency: try int("frequency", 1...255))
        case "machine":
            try keys(["start", "end", "amplitudeA", "amplitudeB", "frequency", "period"]); let (s, e) = try span(0...8, 1...9)
            return .machine(start: s, end: e, amplitudeA: try int("amplitudeA", 0...7), amplitudeB: try int("amplitudeB", 0...7),
                            frequency: try int("frequency", 1...255), period: try int("period", 0...255))
        case "raw":
            try keys(["bytes"])
            guard case .array(let list)? = fields["bytes"], list.count == 11 else { throw Invalid(path + ".bytes", L10n.t("app.triggerZoneEffect.bytes.error")) }
            let bytes = try list.enumerated().map { i, v in UInt8(try Configuration.number(v, path + ".bytes[\(i)]", 0...255, integer: true)) }
            guard Mode.known.contains(bytes[0]) else { throw Invalid(path + ".bytes[0]", L10n.t("app.triggerZoneEffect.mode.error")) }
            return .raw(bytes)
        default: throw Invalid(path + ".type", L10n.t("app.triggerZoneEffect.unknownType.error", ["type": type]))
        }
    }

    /// The lab's JSON for this effect.
    package var json: [String: Any] {
        func pts(_ points: [TriggerCurvePoint]) -> [[String: Any]] {
            points.map { p in var o: [String: Any] = ["x": p.x, "y": p.y]; if let f = p.f { o["f"] = f }; return o }
        }
        var o: [String: Any] = ["type": type]
        switch self {
        case .off: break
        case .forceCurve(let p): o["points"] = pts(p)
        case .vibrationCurve(let p, let f): o["points"] = pts(p); o["frequency"] = f
        case .feedback(let position, let strength): o["position"] = position; o["strength"] = strength
        case .weapon(let s, let e, let strength): o["start"] = s; o["end"] = e; o["strength"] = strength
        case .vibration(let position, let amplitude, let f): o["position"] = position; o["amplitude"] = amplitude; o["frequency"] = f
        case .multiFeedback(let s): o["strengths"] = s
        case .slope(let s, let e, let s0, let s1, _): o["start"] = s; o["end"] = e; o["startStrength"] = s0; o["endStrength"] = s1
        case .multiVibration(let f, let a): o["frequency"] = f; o["amplitudes"] = a
        case .bow(let s, let e, let strength, let snap): o["start"] = s; o["end"] = e; o["strength"] = strength; o["snapForce"] = snap
        case .galloping(let s, let e, let a, let b, let f): o["start"] = s; o["end"] = e; o["firstFoot"] = a; o["secondFoot"] = b; o["frequency"] = f
        case .machine(let s, let e, let a, let b, let f, let p):
            o["start"] = s; o["end"] = e; o["amplitudeA"] = a; o["amplitudeB"] = b; o["frequency"] = f; o["period"] = p
        case .raw(let b): o["bytes"] = b.map { Int($0) }
        }
        return o
    }
}

/// A parsed JSON value back as Foundation objects (to hand an old trigger to `HapticTrigger`'s decoder).
private func plain(_ value: Configuration.JSON) -> Any {
    switch value {
    case .object(let fields): return fields.mapValues(plain)
    case .array(let list): return list.map(plain)
    case .string(let text): return text
    case .number(let raw): return Int(raw).map { $0 as Any } ?? Double(raw) ?? 0
    case .bool(let flag): return flag
    case .null: return NSNull()
    }
}
