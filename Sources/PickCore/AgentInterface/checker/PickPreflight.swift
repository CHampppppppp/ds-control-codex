// PICK-EGO checker: the checks made before any window switch, cue or action. Pure functions of the values they are
// given (the request, the effective tier, the snapshot): no service, no session, no adapter, no side effects.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package enum PickPreflight {
    package typealias TargetEntry = AgentPickService.TargetEntry
    package typealias LoadedSnapshot = AgentPickService.LoadedSnapshot

    package static func cliMsg(_ key: String, _ values: [String: Any] = [:]) -> String { AgentPickService.cliMsg(key, values) }

    /// Before any window activation or controller cue: candidate count, tier policy, `--why`, element handle
    /// existence and supported action against `snapshot`, under the effective `tier`.
    package static func act(_ request: CLIPickActRequest, tier: AgentTier, against snapshot: LoadedSnapshot) -> CLIPickOutcome? {
        if let refused = tierRefusal(request, tier: tier) { return refused }
        if case .failure(let refused) = match(request, in: snapshot) { return refused.outcome }
        return nil
    }

    /// Candidate count and `--why` against the effective tier. The one copy of these rules (single acts, run steps).
    package static func tierRefusal(_ request: CLIPickActRequest, tier: AgentTier) -> CLIPickOutcome? {
        guard !request.ids.isEmpty else {
            return .refused(code: "USAGE", reason: cliMsg("cli.pick.err.idRequired.error"), otherElement: nil)
        }
        if tier != .guide, request.ids.count > 1 {
            return .refused(code: "TIER_POLICY", reason: cliMsg("cli.pick.err.multiIdGuideOnly.error", ["tier": tier.rawValue]), otherElement: nil)
        }
        if request.ids.count > PickRegistry.maxIdsPerAction {
            return .refused(code: "TIER_POLICY", reason: cliMsg("cli.pick.err.maxThreeIds.error"), otherElement: nil)
        }
        if tier == .guide, (request.why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty {
            return .refused(code: "NEEDS_WHY", reason: cliMsg("cli.pick.err.whyRequiredGuide.error"), otherElement: nil)
        }
        return nil
    }

    package static func executableHint(for el: CLIPickElement) -> String {
        let preferred = el.actions.first(where: { $0 == "press" }) ?? el.actions.first ?? "press"
        let suffix = (preferred == "fill" || preferred == "insert") ? " \"<text>\"" : ""
        return "dsctl pick \(el.id) \(preferred)\(suffix)"
    }

    package static func validateEntryAction(_ entry: TargetEntry, action: String) -> (code: String, reason: String)? {
        guard !entry.cli.actions.contains(action) else { return nil }
        let id = entry.cli.id
        let label = AgentPickService.labelOrUnnamed(entry.cli.label)
        if action == "menu" && entry.cli.actions.contains("press") {
            return ("MENU_NOT_OPENED", cliMsg("cli.pick.err.menuUsePress.error", [
                "id": id,
                "kind": entry.cli.kind,
                "label": label,
            ]))
        }
        return ("UNSUPPORTED_ACTION", cliMsg("cli.pick.err.actionNotOffered.error", [
            "id": id,
            "kind": entry.cli.kind,
            "action": action,
            "available": entry.cli.actions.joined(separator: ", "),
            "tryCmd": executableHint(for: entry.cli),
        ]))
    }

    /// The requested ids in `snapshot`, each offering `request.action`; or the refusal for the first that does not.
    package static func match(_ request: CLIPickActRequest, in snapshot: LoadedSnapshot) -> Result<[TargetEntry], RefusedOutcome> {
        var matched: [TargetEntry] = []
        for id in request.ids {
            guard let found = snapshot.entries.first(where: { $0.cli.id == id }) else {
                return .failure(RefusedOutcome(.refused(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.elementStaleGen.error", ["id": id]),
                                                        otherElement: nil)))
            }
            if let rejected = validateEntryAction(found, action: request.action) {
                return .failure(RefusedOutcome(.refused(code: rejected.code, reason: rejected.reason, otherElement: nil)))
            }
            matched.append(found)
        }
        return .success(matched)
    }

    /// Whether an Agent action may go ahead with this Mac's controller where it is (2026-12-03 maintainer decision).
    package enum ControllerVerdict: Equatable {
        /// The controller is here: the cues play, and a cue that fails refuses.
        case here
        /// The controller is not here, and the target is full-auto (effective tier `direct`, stillness guard off, which
        /// the person confirmed three times): the action goes ahead without haptic cues.
        case unattended
        /// The controller is not here and the tier or the guard needs it: refused `CONTROLLER_AWAY`.
        case away
    }

    /// `tier`: the effective tier, nil when it is not known yet (a browser page not read): decided again once it is.
    package static func controller(present: Bool, tier: AgentTier?, stillnessGuard: Bool) -> ControllerVerdict {
        if present { return .here }
        if stillnessGuard { return .away }
        return tier == nil || tier == .direct ? .unattended : .away
    }

    package static func controllerAway() -> CLIPickListError {
        CLIPickListError(code: "CONTROLLER_AWAY", reason: cliMsg("cli.pick.err.controllerAway.error"))
    }

    /// A refusal as an `Error`, so `match` can answer with a `Result`.
    package struct RefusedOutcome: Error { let outcome: CLIPickOutcome; init(_ outcome: CLIPickOutcome) { self.outcome = outcome } }
}
