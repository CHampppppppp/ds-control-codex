// Aida+Mac.swift — how AIDA's Agents are started on the Mac. What AIDA does is `AidaFlow`
// (DSAudio), its window DSApp's `AidaPage`.

import DSAudio
import DSConfig
import Foundation

enum MacAida {
    /// How an Agent is started for a message.
    static func launch(_ agents: MemoTidyAgents, _ id: String, _ text: String, _ front: String?, _ thread: String?, _ options: AidaSettings.Options) -> MemoTidyRunner.Launch? {
        agents.aida(id, text: text, front: front, thread: thread, model: options.model, effort: options.effort, shell: MemoTidyAgents.shell())
            .map { .init(executable: $0.executable, arguments: $0.arguments, environment: $0.environment) }
    }

    /// Before 0.6.1 its place was kept in the preferences, as the bottom left corner of a window counted from the bottom of
    /// the primary screen, which is so many points high.
    static func bringPlace(from old: UserDefaults, to local: LocalStore, height: Double) {
        guard local.string(forKey: "aidaPlace") == nil, let at = old.array(forKey: "Aida.panelPlace") as? [Double], at.count == 2 else { return }
        local.set([at[0], height - at[1] - AidaShape.size.height].map { String(Int($0.rounded())) }.joined(separator: ","), forKey: "aidaPlace")
        old.removeObject(forKey: "Aida.panelPlace")
    }
}
