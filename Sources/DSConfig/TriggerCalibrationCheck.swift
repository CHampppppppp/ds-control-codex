import Foundation

// AC-CORE: moved from TriggerZoneResend.swift: `local.json`'s `triggerCalibration` is checked by the configuration
// library (the App's `TriggerCalibration` reads and writes it).
package enum TriggerCalibrationCheck {
    package static let maxHolds = 400
    /// `local.json`'s section, as the store reads it back.
    package static func check(_ value: Configuration.JSON, _ path: String) throws {
        let fields = try Configuration.object(value, path, keys: ["l2", "r2", "measuredAt", "holds"])
        for side in ["l2", "r2"] {
            guard let list = fields[side] else { continue }
            guard case .array(let items) = list, items.count == 10 else { throw Configuration.Invalid(path + "." + side, L10n.t("app.triggerZoneResend.starts.error")) }
            var last = 0.0
            for (i, item) in items.enumerated() {
                let v = try Configuration.number(item, path + ".\(side)[\(i)]", 0...1)
                guard v >= last else { throw Configuration.Invalid(path + ".\(side)[\(i)]", L10n.t("app.triggerZoneResend.startsOrder.error")) }
                last = v
            }
        }
        if let at = fields["measuredAt"] { _ = try Configuration.text(at, path + ".measuredAt", matching: "^[0-9T:.Z+-]{1,40}$", maxLength: 40) }
        if let holds = fields["holds"] {
            guard case .array(let items) = holds, items.count <= maxHolds else { throw Configuration.Invalid(path + ".holds", L10n.t("app.triggerZoneResend.holdsMax.error", ["max": maxHolds])) }
            for (i, item) in items.enumerated() {
                let at = path + ".holds[\(i)]"
                let hold = try Configuration.object(item, at, keys: ["zone", "side", "value"])
                guard let zone = hold["zone"], let side = hold["side"], let v = hold["value"] else { throw Configuration.Invalid(at, L10n.t("app.triggerZoneResend.holdShape.error")) }
                _ = try Configuration.number(zone, at + ".zone", 0...9, integer: true)
                _ = try Configuration.choice(side, at + ".side", ["L2", "R2"])
                _ = try Configuration.number(v, at + ".value", 0...1)
            }
        }
    }
}
