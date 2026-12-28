import DSConfig
import Foundation

/// CFG-CORE: the settings commands that predate the configuration and need nothing of a system: the look, the voice-coil
/// feel, the key log; and AC-SAFE's 恢复默认 (chosen blocks) and the configuration's status.
extension PageBridge {
    package static let settingsCommands: [String: Command] = [
        "setAppearance": .init(["shell", "follow"]) { request in
            guard let value = PageBridge.appearance(request.payload) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.theme.error")); return
            }
            request.bridge.writeSettings(request, {
                $0.appearance.shell = value["shell"] as! String; $0.appearance.follow = value["follow"] as! Bool
            }) { value }
        },
        "setHaptics": .init(["feel", "strength"]) { request in
            // Design COIL 返工三: the voice-coil feel and its strength.
            guard let feel = request.payload["feel"] as? String, let strength = (request.payload["strength"] as? NSNumber)?.doubleValue,
                  VoiceCoilHaptics.shared.configure(feel: feel, strength: strength) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.feel.error", ["feels": VoiceCoilHaptics.feels.joined(separator: "/")])); return
            }
            request.bridge.writeSettings(request, { $0.haptics.feel = feel; $0.haptics.strength = strength }) { VoiceCoilHaptics.shared.status }
        },
        "getKeyLog": .init([]) { $0.finish(true, ["lines": KeyLog.shared.recent, "enabled": KeyLog.shared.enabled]) },
        "setKeyLog": .init(["enabled"]) { request in
            guard let enabled = request.payload["enabled"] as? Bool else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.switch.error")); return }
            KeyLog.shared.enabled = enabled; request.finish(true, ["enabled": enabled])
        },
        /// `blocks`: the `ResetBlock` names chosen; `expectedRevision` as `applyConfig`.
        "resetBlocks": .init(["expectedRevision", "blocks"]) { request in
            guard let revision = revision(request.payload["expectedRevision"]) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.revision.error")); return
            }
            guard let names = request.payload["blocks"] as? [String], !names.isEmpty, names.count <= ResetBlock.allCases.count,
                  let blocks = try? ResetBlock.parse(names) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            let bridge = request.bridge
            bridge.store.reset(blocks: blocks, expectedRevision: revision, runtime: bridge.runtime) { result in
                switch result {
                case .success: ConfigCue.resetDone.emit(); request.finish(true, bridge.configuration)
                case .failure(let error): request.finish(false, failure(error))
                }
            }
        },
        "configStatus": .init([]) { request in request.finish(true, request.bridge.store.status().json) },
    ]
}
