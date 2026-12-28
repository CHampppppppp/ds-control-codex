// PICK-EGO state/adapters/web: the link to the browser extension. Every page request of the Agent path goes through
// `PickWebPage`, and the one place that turns a page error into a refusal code is `PickWebError` (no string matching
// on error descriptions anywhere else). The real click a D1 `hints.activate` asks for is made here too, for the Agent
// and for the person's own selection layer alike.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// Minimal interface onto the browser extension link so unit tests can stand in without Unix sockets.
    package protocol WebBridge: AnyObject {
        func peer(forApp pid: ProcessID) -> Int?
        func openURL(_ url: String, appPid: ProcessID) -> Bool
        func request(_ peer: Int, _ command: String, _ args: [String: Any], _ done: @escaping (Result<[String: Any], Error>) -> Void)
    }

    package static func classifyWebFailure(_ error: Error?, appName: String?, fallbackKey: String) -> CLIPickListError {
        PickWebError.classify(error, appName: appName, fallbackKey: fallbackKey)
    }
}

/// The one classifier of page errors (`PROTOCOL.md` error codes and D1 refusals).
package enum PickWebError {
    /// The extension's own error code and, for a D1 refusal, what covers or disables the element.
    package static func remote(_ error: Error?) -> (code: String, by: String?)? {
        guard let failure = error as? WebLinkFailure, case let .remote(code, by, _) = failure else { return nil }
        return (code, by)
    }

    /// The rest of a refusal the page sent (`readBack`, `why`, `options`, …), when it sent more than its code.
    package static func remoteReply(_ error: Error?) -> [String: Any]? {
        guard let failure = error as? WebLinkFailure, case let .remote(_, _, reply) = failure else { return nil }
        return reply?.fields
    }

    /// A page-level failure (reading, listing, the link itself).
    package static func classify(_ error: Error?, appName: String?, fallbackKey: String) -> CLIPickListError {
        let browser = appName ?? "Browser"
        func refuse(_ code: String, _ key: String) -> CLIPickListError {
            CLIPickListError(code: code, reason: AgentPickService.cliMsg(key, ["app": browser]))
        }
        guard let error else { return refuse("EXTENSION_DISCONNECTED", "cli.pick.err.extDisconnectedApp.error") }
        guard let failure = error as? WebLinkFailure else { return refuse("NOT_PICKABLE", fallbackKey) }
        switch failure {
        case .notConnected, .disconnected: return refuse("EXTENSION_DISCONNECTED", "cli.pick.err.extDisconnectedApp.error")
        case .timeout: return refuse("NOT_PICKABLE", "cli.pick.err.webTimeout.error")
        case .remote(let code, _, _):
            switch baseCode(code) {
            case "unknown-command": return refuse("EXTENSION_OUTDATED", "cli.pick.err.extensionOutdated.error")
            case "no-content-script", "unavailable": return refuse("TAB_NEEDS_REFRESH", "cli.pick.err.tabNeedsRefresh.error")
            case "restricted-url": return refuse("RESTRICTED_PAGE", "cli.pick.err.restrictedPage.error")
            case "no-tab": return refuse("NO_BROWSER_TAB", "cli.pick.err.noBrowserTab.error")
            case "tab-changed": return refuse("STALE_ELEMENT", "cli.pick.err.tabChanged.error")
            default: return refuse("NOT_PICKABLE", fallbackKey)
            }
        }
    }

    /// A failure while acting on (or highlighting) one element: the object, why, and — through the refusal code — the
    /// next step. D1 refusals (`obscured`, `hidden`, `disabled`, `inert`, `offscreen`) are said as they are, never retried.
    package static func element(_ error: Error?, element el: CLIPickElement, appName: String?, fallbackKey: String) -> CLIPickListError {
        guard let (raw, by) = remote(error) else { return classify(error, appName: appName, fallbackKey: fallbackKey) }
        let values: [String: Any] = ["id": el.id, "kind": el.kind, "label": AgentPickService.labelOrUnnamed(el.label),
                                     "by": by ?? AgentPickService.cliMsg("cli.pick.obscuredByUnknown.label")]
        func refuse(_ code: String, _ key: String) -> CLIPickListError {
            CLIPickListError(code: code, reason: AgentPickService.cliMsg(key, values))
        }
        switch baseCode(raw) {
        case "stale-id", "tab-changed", "nothing-selected": return refuse("STALE_ELEMENT", "cli.pick.err.webElementGone.error")
        case "obscured": return refuse("OBSCURED", "cli.pick.err.obscured.error")
        case "hidden": return refuse("HIDDEN", "cli.pick.err.hidden.error")
        case "disabled": return refuse("DISABLED", by == nil ? "cli.pick.err.disabled.error" : "cli.pick.err.disabledBy.error")
        case "inert": return refuse("DISABLED", "cli.pick.err.inert.error")
        case "offscreen": return refuse("OFFSCREEN", "cli.pick.err.offscreen.error")
        case "hit-test-unavailable": return refuse("NOT_PICKABLE", "cli.pick.err.hitTestUnavailable.error")
        case "not-editable", "no-focused-input": return refuse("UNSUPPORTED_ACTION", "cli.pick.err.webNotEditable.error")
        case "not-a-link": return refuse("UNSUPPORTED_ACTION", "cli.pick.err.noLinkUrl.error")
        case "option-not-found":
            // F9: never the nearest option; the page's own list (or, from an older extension, the one in the code).
            let sent = (remoteReply(error)?["options"] as? [String])?.joined(separator: ", ")
            let options = sent ?? optionList(raw)
            return options.isEmpty
                ? refuse("NO_SUCH_OPTION", "cli.pick.err.optionNotFound.error")
                : CLIPickListError(code: "NO_SUCH_OPTION", reason: AgentPickService.cliMsg("cli.pick.err.optionNotFoundWithList.error",
                                                                                          values.merging(["options": options]) { $1 }))
        default: return classify(error, appName: appName, fallbackKey: fallbackKey)
        }
    }

    /// `option-not-found:<a, b>` → `option-not-found`.
    package static func baseCode(_ raw: String) -> String {
        String(raw.split(separator: ":", maxSplits: 1).first ?? Substring(raw)).trimmingCharacters(in: .whitespaces)
    }

    package static func optionList(_ raw: String) -> String {
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return "" }
        return parts[1].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\")")))
    }
}

/// A D1 `hints.activate` / `element.locate` answer: the element passed the page's clickability check.
package struct PickWebActivation {
    /// A text field was focused in the page; no click needed.
    package var focused: Bool
    /// The screen point (top-left global, CGEvent space) to click for real.
    package var realClick: CGPoint?

    package init(_ reply: [String: Any]) {
        focused = reply["focused"] as? Bool ?? false
        if let point = reply["realClick"] as? [String: Any], let x = (point["x"] as? NSNumber)?.doubleValue,
           let y = (point["y"] as? NSNumber)?.doubleValue, x.isFinite, y.isFinite {
            realClick = CGPoint(x: x, y: y)
            guard let place = Self.place else { return }
            func number(_ value: Any?, _ key: String) -> Double? { ((value as? [String: Any])?[key] as? NSNumber)?.doubleValue }
            guard let left = number(reply["viewportPoint"], "x"), let top = number(reply["viewportPoint"], "y"),
                  let width = number(reply["viewport"], "width"), let height = number(reply["viewport"], "height") else { realClick = nil; return }
            realClick = place(CGPoint(x: left, y: top), CGSize(width: width, height: height))
        }
    }
    /// Where a point of the page in front is on the screen, given the page's size, on a system that knows better than the
    /// page (Windows: the page counts in its own units). nil: not to be told, nothing is clicked. Set once, at startup.
    nonisolated(unsafe) package static var place: ((CGPoint, CGSize) -> CGPoint?)?

    /// The real click (D1): the person's selection layer and the Agent both end here. False: nothing to click.
    @discardableResult
    package func click(using click: (CGPoint) -> Void) -> Bool {
        guard !focused, let realClick else { return false }
        click(realClick)
        return true
    }
}

/// One browser app's page as the Agent path talks to it.
package struct PickWebPage {
    package let bridge: AgentPickService.WebBridge
    package let peer: Int
    package var pid: ProcessID
    package var tabId: Int?
    package var appName: String?
    package var log: (String) -> Void

    /// `expectedTabId` rides on every element / overlay command, so a switched tab answers `tab-changed`.
    package func args(_ base: [String: Any]) -> [String: Any] {
        var out = base
        if let tabId { out["expectedTabId"] = tabId }
        return out
    }

    package func request(_ command: String, _ args: [String: Any], _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        bridge.request(peer, command, args, done)
    }

    /// Page-level reads: status, the element list, the text.
    package func read(_ command: String, _ args: [String: Any] = [:], fallbackKey: String,
              _ done: @escaping (Result<[String: Any], CLIPickListError>) -> Void) {
        bridge.request(peer, command, args) { reply in
            done(reply.mapError { PickWebError.classify($0, appName: appName, fallbackKey: fallbackKey) })
        }
    }

    /// Element commands (activate, input, scroll, highlight): failures classified with the element named.
    package func act(_ command: String, _ args: [String: Any], element: CLIPickElement, fallbackKey: String,
             _ done: @escaping (Result<[String: Any], CLIPickListError>) -> Void) {
        bridge.request(peer, command, self.args(args)) { reply in
            done(reply.mapError { PickWebError.element($0, element: element, appName: appName, fallbackKey: fallbackKey) })
        }
    }

    /// Overlay upkeep (close, banner, select) whose failure changes nothing the Agent is told: logged, never dropped.
    package func upkeep(_ command: String, _ args: [String: Any] = [:]) {
        bridge.request(peer, command, self.args(args)) { reply in
            if case .failure(let error) = reply { log(L10n.t("app.agentPick.log.webUpkeepFailed", ["command": command, "error": "\(error)"])) }
        }
    }

    package func openURL(_ href: String) -> Bool { bridge.openURL(href, appPid: pid) }

    /// `element.resolve` (a read): the item a bound id names now. `.success(nil)`: the page no longer holds it
    /// (`stale-id`); a failure: the page could not say.
    package func resolve(_ id: String, _ done: @escaping (Result<[String: Any]?, CLIPickListError>) -> Void) {
        bridge.request(peer, "element.resolve", args(["id": id])) { reply in
            switch reply {
            case .success(let dict): done(.success(dict["item"] as? [String: Any]))
            case .failure(let error) where PickWebError.remote(error).map({ PickWebError.baseCode($0.code) }) == "stale-id":
                done(.success(nil))
            case .failure(let error):
                done(.failure(PickWebError.classify(error, appName: appName, fallbackKey: "cli.pick.err.webElementGone.error")))
            }
        }
    }
}
