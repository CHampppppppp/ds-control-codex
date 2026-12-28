// CFG-TRIGGER · 扳机行程和按区重发：实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/calibration.ts 的
// `travelToZone` / `DEFAULT_ZONES` 和 live.ts 的 `zoneAt` / `ZoneResender`，逐行移植；原始出处 DualSense Haptic Designer
// （Jellybit/DualSense-Haptic-Designer，提交 e4653e82，MIT，见 THIRD_PARTY_NOTICES.md）。
// 改动：实验室只在扳机页打开时由页面重发；这里在 Swift 运行时做（任务卡不得违背第 6 条），并加节流（`ZoneResend.gap`）。
import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Where each of the 10 effect zones begins along a trigger's analog travel (0…1). Effect zones are trigger-motor
/// positions, not sensor percent, so this comes from the wall test (`ui/src/triggers/CalibrationWizard.tsx`).
package enum TriggerTravel {
    /// Uncalibrated: zone z begins at z/10.
    package static let defaultZones: [Double] = (0..<10).map { Double($0) / 10 }

    /// The fractional zone coordinate 0…10 at analog travel `t` (0…1).
    package static func zone(at t: Double, zones: [Double] = defaultZones) -> Double {
        let pts = zones + [1]
        if t <= pts[0] { return 0 }
        for i in 0..<10 where t <= pts[i + 1] {
            return pts[i + 1] > pts[i] ? Double(i) + (t - pts[i]) / (pts[i + 1] - pts[i]) : Double(i)
        }
        return 10
    }
    /// The zone (0–9) the trigger is in.
    package static func zoneIndex(at analog: Double, zones: [Double] = defaultZones) -> Int {
        max(0, min(9, Int(zone(at: analog, zones: zones).rounded(.down))))
    }
}

/// CFG-TRIGGER: the travel calibration, in `local.json` (`triggerCalibration`): it belongs to this controller's
/// hardware, so it never goes in the shareable configuration (task card rule 5).
package struct TriggerCalibration: Equatable {
    package static let section = "triggerCalibration"
    package static let maxHolds = TriggerCalibrationCheck.maxHolds
    package var l2: [Double]?, r2: [Double]?

    package func zones(_ side: TriggerSide) -> [Double] { (side == .left ? l2 : r2) ?? TriggerTravel.defaultZones }

    /// One field of the section, read and written: the app's `local.json` (nothing is kept until it says so).
    package static var stored: (String) -> Any? = { _ in nil }
    package static var store: (String, Any?) -> Void = { _, _ in }

    /// What the store holds now (cached; `save` / `clear` refresh it).
    package static var current: TriggerCalibration {
        if let cached { return cached }
        let read = TriggerCalibration(l2: zones(stored("l2")), r2: zones(stored("r2")))
        cached = read
        return read
    }
    private static var cached: TriggerCalibration?
    package static func forget() { cached = nil }

    /// Ten starts, 0…1, never decreasing.
    package static func zones(_ value: Any?) -> [Double]? {
        guard let list = value as? [Any], list.count == 10 else { return nil }
        let numbers = list.compactMap { ($0 as? NSNumber)?.doubleValue }
        guard numbers.count == 10, numbers.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              zip(numbers, numbers.dropFirst()).allSatisfy({ $0 <= $1 }) else { return nil }
        return numbers
    }
    /// The page's record: `{l2?, r2?, measuredAt?, holds?}`; nil when it does not fit.
    package static func checked(_ value: [String: Any]) -> [String: Any]? {
        guard Set(value.keys).isSubset(of: ["l2", "r2", "measuredAt", "holds"]) else { return nil }
        for side in ["l2", "r2"] where value[side] != nil && !(value[side] is NSNull) { guard zones(value[side]) != nil else { return nil } }
        if let at = value["measuredAt"], !(at is NSNull) { guard let text = at as? String, text.count <= 40 else { return nil } }
        if let holds = value["holds"], !(holds is NSNull) {
            guard let list = holds as? [[String: Any]], list.count <= maxHolds else { return nil }
            for hold in list {
                guard Set(hold.keys) == ["zone", "side", "value"], let zone = hold["zone"] as? Int, (0...9).contains(zone),
                      let side = hold["side"] as? String, ["L2", "R2"].contains(side),
                      let v = (hold["value"] as? NSNumber)?.doubleValue, v.isFinite, (0...1).contains(v) else { return nil }
            }
        }
        return value.filter { !($0.value is NSNull) }
    }
    /// `local.json`'s section, as the store reads it back (AC-CORE: the check is in the library).
    package static func check(_ value: Configuration.JSON, _ path: String) throws { try TriggerCalibrationCheck.check(value, path) }
    package static func read() -> [String: Any] {
        var out: [String: Any] = [:]
        for field in ["l2", "r2", "measuredAt", "holds"] { if let v = stored(field) { out[field] = v } }
        return out
    }
    /// Replaces the stored calibration (an empty record clears it).
    package static func save(_ value: [String: Any]) {
        for field in ["l2", "r2", "measuredAt", "holds"] { store(field, value[field]) }
        cached = nil
    }
    package init(l2: [Double]? = nil, r2: [Double]? = nil) {
        self.l2 = l2; self.r2 = r2
    }
}

/// The lab's `ZoneResender`, with a rate limit: the controller takes one frequency per effect, so a vibration curve is
/// re-sent with the frequency of the zone the trigger is in, whenever that changes — at most once per `gap` per
/// trigger; a change inside the gap is sent when it ends, so the frequency is right once the trigger stops.
package struct ZoneResend {
    package static let gap = 0.016
    package private(set) var sent: Int?
    package private(set) var at = -Double.infinity
    /// Something changed inside the gap and waits for it to end.
    package private(set) var waiting = false

    package enum Decision: Equatable { case none, now, after(Double) }
    /// `frequency`: what the zone the trigger is in wants now (nil: the effect is not a vibration curve).
    package mutating func check(_ frequency: Int?, now: Double) -> Decision {
        guard let frequency, frequency != sent else { if frequency == nil { sent = nil }; return .none }
        if now - at >= Self.gap { return .now }
        if waiting { return .none }
        waiting = true
        return .after(at + Self.gap - now)
    }
    /// The frequency just written (nil for anything but a vibration curve).
    package mutating func wrote(_ frequency: Int?, now: Double) {
        sent = frequency; waiting = false
        if frequency != nil { at = now }
    }
    package init() {}
}
