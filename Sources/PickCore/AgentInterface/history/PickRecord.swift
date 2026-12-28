// PICK-EGO history: one record per Agent call, refusals included.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package func recordDiagnostic(snapshot: LoadedSnapshot, tier: AgentTier, action: String, element: CLIPickElement, outcome: String, detail: String? = nil) {
        let target = snapshot.domain ?? snapshot.bundle ?? "?"
        let name = element.label.isEmpty ? element.id : "\(element.id)(\(element.label))"
        let outcomeDesc = (detail?.isEmpty == false) ? "\(outcome) [\(detail!)]" : outcome
        log(L10n.t("app.agentPick.log.record", [
            "target": target,
            "tier": tier.rawValue,
            "action": "\(action) \(name)",
            "outcome": outcomeDesc,
        ]))
    }

    package func recordScrollDiagnostic(snapshot: LoadedSnapshot, tier: AgentTier, request: CLIPickScrollRequest, outcome: String) {
        let target = snapshot.domain ?? snapshot.bundle ?? "?"
        log(L10n.t("app.agentPick.log.record", [
            "target": target,
            "tier": tier.rawValue,
            "action": "scroll \(request.direction) \(request.pages)p",
            "outcome": outcome,
        ]))
    }
}
