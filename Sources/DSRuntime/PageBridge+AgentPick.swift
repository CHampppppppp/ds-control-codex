import DSConfig
import Foundation

/// PICK-AGENT: page bridge for reading Agent permission confirmation state and triggering / cancelling physical
/// controller confirmation (`AgentPermissions.shared`).
extension PageBridge {
    package static let agentPickCommands: [String: Command] = [
        "agentPermissions": .init(["action"]) { request in
            let perms = AgentPermissions.shared
            switch request.payload["action"] as? String {
            case "status":
                request.finish(true, perms.state)
            case "confirm":
                let started = perms.requestConfirmation()
                var reply = perms.state
                reply["started"] = started
                request.finish(true, reply)
            case "guardOff":
                // N2: the switch only asks; the three warnings and their confirmations run here.
                let started = perms.requestGuardOff()
                var reply = perms.state
                reply["started"] = started
                request.finish(true, reply)
            case "cancel":
                perms.cancelConfirmation()
                request.finish(true, perms.state)
            default:
                request.fail("INVALID_MESSAGE", L10n.t("app.agentPermissions.action.error"))
            }
        },
    ]
}
