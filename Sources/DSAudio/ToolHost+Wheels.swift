import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B7: `dsctl wheel icon` brings a droplet's picture in the way the wheel page does (`WheelImages.importImage`:
/// PNG or SVG, at most 256 KB, into `assets/wheel/`), from the copy `dsctl` put in the inbox, never from the Agent's path.
extension StoreToolHost: CLIWheelImages {
    package func importWheelImage(_ inbox: String, stem: String) throws -> String {
        ToolInbox.sweep()
        let url = try ToolInbox.file(inbox)
        defer { ToolInbox.remove(inbox) }
        return try WheelImages.importImage(url, into: Assets.shared, stem: stem)
    }

    /// Only a picture in `assets/wheel/` (one this call brought in).
    package func removeWheelImage(_ path: String) {
        guard path.hasPrefix("assets/wheel/"), !path.contains(".."), let url = try? Assets.shared.file(path, .image) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
