import DSConfig
import Foundation

/// CFG-TRIGGER · 扳机小页（Workshop「扳机」）的命令：试听、Local 里的行程校准、效果 JSON 文件进出、本页的音圈提示。
/// 效果本身由页面编辑；存进效果库、改用途走 `applyConfig`（`triggerEffects` / `triggerUses`）。
extension PageBridge {
    /// A page value (from `JSONSerialization`) as the configuration's JSON, to go through the same checks as the file.
    package static func triggerJSON(_ value: Any) -> Configuration.JSON? {
        guard JSONSerialization.isValidJSONObject(["v": value]),
              let data = try? JSONSerialization.data(withJSONObject: ["v": value]),
              var parser = try? Configuration.Parser(data), let parsed = try? parser.parse() else { return nil }
        return parsed.fields?["v"]
    }

    /// `haptics`: the controller's triggers. `openFile` / `saveFile`: this system's panels, one JSON file (≤ 256 KiB).
    package static func triggerCommands(haptics: @escaping () -> HapticPlayback, openFile: @escaping () -> Data?,
                                        saveFile: @escaping (_ data: Data, _ name: String) -> Bool) -> [String: Command] { [
        /// `l2` / `r2`: an effect (the lab's JSON), or null to stop that side; a side left out is not touched.
        "triggerAudition": .init([], optional: ["l2", "r2"]) { request in
            func side(_ key: String) throws -> TriggerZoneEffect?? {
                guard let value = request.payload[key] else { return .none }
                if value is NSNull { return .some(nil) }
                guard let json = triggerJSON(value) else { throw Configuration.Invalid(key, L10n.t("app.bridge.triggers.effect.error")) }
                return .some(try TriggerZoneEffect.parse(json, key))
            }
            do {
                let left = try side("l2"), right = try side("r2")
                haptics().audition(left: left, right: right)
                request.finish(true, ["auditioning": haptics().auditioning])
            } catch {
                request.fail("INVALID_MESSAGE", "\(error)")
            }
        },
        /// `get`; `set` with `value` (`{l2?, r2?, measuredAt?, holds?}`); `clear`. Local only (task card rule 5).
        "triggerCalibration": .init(["action"], optional: ["value"]) { request in
            switch request.payload["action"] as? String {
            case "get": request.finish(true, ["calibration": TriggerCalibration.read()])
            case "set":
                guard let value = request.payload["value"] as? [String: Any], let checked = TriggerCalibration.checked(value) else {
                    request.fail("INVALID_MESSAGE", L10n.t("app.bridge.triggers.calibration.error")); return
                }
                TriggerCalibration.save(checked)
                request.finish(true, ["calibration": TriggerCalibration.read()])
            case "clear":
                TriggerCalibration.save([:])
                request.finish(true, ["calibration": [String: Any]()])
            default: request.fail("INVALID_MESSAGE", L10n.t("app.bridge.triggers.calibrationAction.error"))
            }
        },
        /// `open`: the open panel, one JSON file (≤ 256 KiB), back as text. `save` with `name` and `text`: the save panel.
        /// The page builds and checks the content (`dualsense-trigger-presets` v1); these only touch the disk.
        "triggerFile": .init(["action"], optional: ["name", "text"]) { request in
            switch request.payload["action"] as? String {
            case "open":
                guard let data = openFile(), let text = String(data: data, encoding: .utf8) else {
                    request.finish(true, ["text": NSNull()]); return
                }
                request.finish(true, ["text": text])
            case "save":
                guard let name = request.payload["name"] as? String, name.count <= 80, !name.contains("/"),
                      let text = request.payload["text"] as? String, let data = text.data(using: .utf8), data.count <= Configuration.maxBytes else {
                    request.fail("INVALID_MESSAGE", L10n.t("app.bridge.triggers.file.error")); return
                }
                request.finish(true, ["saved": saveFile(data, name)])
            default: request.fail("INVALID_MESSAGE", L10n.t("app.bridge.triggers.fileAction.error"))
            }
        },
        /// This page's own voice-coil cues (`TriggerZoneCues.swift`).
        "triggerEvent": .init(["name"]) { request in
            guard let name = request.payload["name"] as? String, TriggerCue.allCases.contains(where: { $0.event == name }) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.triggers.unknown.error")); return
            }
            request.finish(true, ["played": HapticEvents.shared.emit(name)])
        },
    ] }
}
