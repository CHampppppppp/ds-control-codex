import DSConfig
import Foundation

/// AC-CLI: the settings page's Agent section (`ui/src/settings/sections/agent.tsx`): the Skill switch and where it is.
extension PageBridge {
    package static let agentCommands: [String: Command] = [
        "agentSkill": .init(["action"]) { request in
            let skills = AgentSkill.shared
            do {
                switch request.payload["action"] as? String {
                case "status": request.finish(true, skills.status())
                case "enable": request.finish(true, try skills.enable())
                case "disable": request.finish(true, try skills.disable())
                default: request.fail("INVALID_MESSAGE", L10n.t("app.tool.skill.action.error"))
                }
            } catch let problem as ToolProblem {
                // On, but no Agent here yet: not a failure for the page, the status says so.
                if problem.code == .skillNoTarget { request.finish(true, skills.status()) } else { request.fail(problem.code.rawValue, problem.reason) }
            } catch {
                request.fail("SKILL_WRITE", String(describing: error))
            }
        },
    ]
}
