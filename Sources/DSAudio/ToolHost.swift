import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-CLI, AC-TEXT: what the App does with a `dsctl` call, on the main thread (the store's). It runs the same engine
/// `dsctl` runs offline (`CLIEngine`), with the store as its host, so a write goes through AC-CORE with actor `agent`
/// after the human-only checks. An Agent's write is felt: the commit cue when it changed something, the refused cue
/// when it was turned away (or tried something only the user may change). Reads, `--check` and "already so" are silent.
package final class ToolCommandHandler {
    package let host: AppToolHost
    package var humanOnly: Set<String> = ToolHumanOnly.blocks
    /// The voice-coil event of an Agent's write (`tool-commit` / `tool-refused`, or the reply's own).
    package var cue: (String) -> Void = { HapticEvents.shared.emit($0) }
    package var now: () -> Date = { AppEngine.clock.wallNow }

    package init(host: AppToolHost) { self.host = host }

    package func handle(_ request: CLIRequest, onProgress: ((String) -> Void)? = nil, done: @escaping (CLIReply) -> Void) {
        precondition(AppEngine.loop.isOnEngine)
        // A content the history has not seen (an edit by hand the watcher has not read yet) gets its version first.
        host.observe()
        let engine = CLIEngine(host: host)
        engine.humanOnly = humanOnly
        engine.now = now
        engine.run(request, onProgress: onProgress) { reply in
            if let cue = Self.cue(request, reply) { self.cue(cue) }
            done(reply)
        }
    }

    package static func cue(_ request: CLIRequest, _ reply: CLIReply) -> String? {
        switch reply.code {
        case "UNCHANGED", "CHECKED": return nil
        case "OK": return reply.cue ?? (CLIEngine.isWrite(request.words) ? ToolCue.commit.rawValue : nil)
        case "HUMAN_ONLY": return ToolCue.refused.rawValue
        default: return CLIEngine.isWrite(request.words) ? ToolCue.refused.rawValue : nil
        }
    }
}

/// The App as the engine's host; `observe` records the running content's version before a call.
package protocol AppToolHost: CLIHost {
    func observe()
}

/// The running App: its store, the controller connection, the Agent Skill.
package final class StoreToolHost: AppToolHost {
    /// What the trials (`dsctl try …`) need of the controller; the app gives it. Until then there is none to try on.
    package struct Controller {
        /// This machine's program holds it and it is not driving another machine.
        package var free: () -> Bool
        /// Desktop control is on.
        package var desktop: () -> Bool
        package var haptics: () -> HapticPlayback?
        package init(free: @escaping () -> Bool, desktop: @escaping () -> Bool, haptics: @escaping () -> HapticPlayback?) {
            self.free = free; self.desktop = desktop; self.haptics = haptics
        }
    }
    package static var controller = Controller(free: { false }, desktop: { false }, haptics: { nil })

    package let store: ConfigurationStore, connection: ConnectionRuntime, skills: AgentSkill
    package var uiLanguage: String { L10n.appLanguage }
    package init(store: ConfigurationStore, runtime: ConnectionRuntime, skills: AgentSkill = .shared) {
        self.store = store; self.connection = runtime; self.skills = skills
    }
    package var current: Configuration { store.current }
    package var history: ConfigHistory? { store.transaction.history }
    package var callFolder: URL? { store.transaction.history?.directory }
    package var canWrite: Bool { true }
    package var runtime: CLIRuntime {
        let status = store.status()
        // An outside edit that was refused: its first reason (the configuration before it still runs).
        let outside = status.lastExternalChange.flatMap { $0.accepted ? nil : ($0.problems.first?.reason ?? "") }
        return CLIRuntime(running: true, controller: connection.device?.transport.rawValue, handedBack: connection.handedBack,
                          frontApp: connection.frontApp, uiLanguage: uiLanguage,
                          appVersion: AppBundle.version() ?? "dev",   // l10n: data (a version for builds without one)
                          historyError: status.historyError, outsideEdit: outside)
    }
    package func observe() { store.transaction.observe(store.current) }
    package func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) {
        store.commit(request, runtime: connection, completion: completion)
    }
    package func skillStatus() -> [String: Any] { skills.status() }
}
