import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B6: `dsctl try light` shows a state's look on the light bar (and the player lights when they are on) for
/// a few seconds, through the light page's own preview (`LightPreview`), then the real state comes back by itself.
extension StoreToolHost: CLILightTrying {
    package func tryLight(_ look: LightLook, seconds: Double) -> Bool {
        // While desktop control is off the bar stays orange (`Feedback.rgb`), so nothing would show.
        guard Self.controller.free(), Self.controller.desktop(), look.color != nil else { return false }
        LightPreview.shared.show(look, for: seconds)
        return true
    }
}
