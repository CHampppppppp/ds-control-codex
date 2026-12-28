import DSConfig
import Foundation

/// CFG-LIGHT · Workshop「灯光」小页的命令：只有实时预览。改状态的灯、优先级、App 颜色都走 `applyConfig`（`light.…`）；
/// 小页的每个操作的音圈提示用 Workshop 共有的 `workshopEvent`。
extension PageBridge {
    package static let lightCommands: [String: Command] = [
        /// `look`: a look (`light.states.<name>` form, color required) to show for `LightPreview.lease` seconds; the page
        /// renews it. null ends the preview at once.
        "lightPreview": .init(["look"]) { request in
            let value = request.payload["look"]
            if value == nil || value is NSNull {
                LightPreview.shared.clear()
                request.finish(true, ["previewing": false]); return
            }
            do {
                guard let json = triggerJSON(value!) else { throw Configuration.Invalid("look", L10n.t("app.bridge.light.look.error")) }
                LightPreview.shared.show(try LightPreview.look(json, "look"))
                request.finish(true, ["previewing": true, "lease": LightPreview.lease])
            } catch {
                request.fail("INVALID_MESSAGE", "\(error)")
            }
        },
    ]
}
