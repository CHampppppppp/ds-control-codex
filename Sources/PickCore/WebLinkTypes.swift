// WebLinkTypes.swift — what the browser link's users see of it on every system: which browsers it knows, how a request
// fails, and where an answer's element sits. The link itself is the app's (macOS: ds-pad/WebLink.swift).
import DSBase
import DSConfig
import Foundation

package enum WebBrowsers {
    /// Chrome-family browsers that read native messaging manifests the same way: bundle id → its folder under
    /// ~/Library/Application Support (macOS).
    package static let chromeFamily: [(bundle: String, folder: String)] = [
        ("com.google.Chrome", "Google/Chrome"), ("com.google.Chrome.beta", "Google/Chrome Beta"),
        ("com.google.Chrome.dev", "Google/Chrome Dev"), ("com.google.Chrome.canary", "Google/Chrome Canary"),
        ("org.chromium.Chromium", "Chromium"),
    ]
    package static func contains(_ bundle: String?) -> Bool { bundle.map { b in chromeFamily.contains { $0.bundle == b } } ?? false }
}

package enum WebLinkFailure: Error, Equatable, CustomStringConvertible {
    case notConnected, timeout, disconnected
    /// The extension's error code; `by` names what covers or disables an element (D1 refusals); `reply` is the
    /// rest of the refusal when it carries more (`VALUE_NOT_SET`'s `readBack` / `why`, `NO_SUCH_OPTION`'s `options`).
    case remote(String, by: String? = nil, reply: WebLinkRemoteReply? = nil)
    package var description: String {
        switch self {
        case .notConnected: return L10n.t("app.webLink.notConnected.error")
        case .timeout: return L10n.t("app.webLink.timeout.error")
        case .disconnected: return L10n.t("app.webLink.disconnected.error")
        case .remote(let code, _, _): return L10n.t("app.webLink.remote.error", ["code": code])
        }
    }
}
/// The fields of a refusal beyond `error` / `by`, kept as sent.
package struct WebLinkRemoteReply: Equatable {
    package let fields: [String: Any]
    package static func == (a: WebLinkRemoteReply, b: WebLinkRemoteReply) -> Bool { NSDictionary(dictionary: a.fields).isEqual(to: b.fields) }
    package static let envelope: Set<String> = ["type", "id", "ok", "error", "by"]
    /// nil when the refusal carries nothing beyond the envelope.
    package init?(_ object: [String: Any]) {
        let rest = object.filter { !Self.envelope.contains($0.key) }
        guard !rest.isEmpty else { return nil }
        fields = rest
    }
}

package enum PickWebPan {
    /// Where the selected element sits on the screen, -1 (left edge) … +1 (right edge): its fraction across the page,
    /// placed across the browser window (so page zoom does not matter), then the window's place on its screen. An
    /// extension that does not report the window and the screen gets the fraction across the page.
    package static func of(_ result: [String: Any]) -> Double {
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        guard let selected = result["selected"] as? [String: Any], let rect = selected["rect"] as? [String: Any],
              let left = number(rect["left"]), let width = number(rect["width"]),
              let viewport = result["viewport"] as? [String: Any], let page = number(viewport["width"]), page > 0 else { return 0 }
        var across = (left + width / 2) / page
        if let window = viewport["window"] as? [String: Any], let screen = viewport["screen"] as? [String: Any],
           let windowLeft = number(window["left"]), let windowWidth = number(window["width"]), windowWidth > 0,
           let screenLeft = number(screen["left"]), let screenWidth = number(screen["width"]), screenWidth > 0 {
            across = (windowLeft + across * windowWidth - screenLeft) / screenWidth
        }
        return max(-1, min(1, across * 2 - 1))
    }
}
