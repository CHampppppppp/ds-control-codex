import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B10: `dsctl memo tidy` and the tidy job's `memo write --tidied`, from the notes session's tidying
/// (`MemoSession.shared.tidy` / `tidyRunner`, set up at launch). Turning on and choosing the Agent are not here: only
/// the page asks for them, with the controller's confirmation.
extension StoreToolHost: CLIMemoTidyService {
    private var tidy: MemoTidy? { MemoSession.shared.tidy }
    private var runner: MemoTidyRunner? { MemoSession.shared.tidyRunner }

    package var memoTidyState: CLIMemoTidyState {
        guard let tidy else { return CLIMemoTidyState(enabled: false, agent: nil, effective: false, instructions: "", agents: [], entries: []) }
        let s = tidy.settings, knownAgents = tidy.agents.all
        let entries = (runner?.list ?? []).map { CLIMemoTidyEntry(note: $0.id, name: $0.entry.name, state: $0.entry.state, reason: $0.entry.reason, detail: $0.entry.detail, agent: $0.entry.agent) }
        return CLIMemoTidyState(enabled: s.enabled, agent: s.agent, model: s.model, effort: s.effort,
                                effective: tidy.effective, instructions: s.instructions,
                                agents: knownAgents, entries: entries)
    }
    package func memoTidyOff() { tidy?.turnOff() }
    package func memoTidyModel(_ model: String?) throws {
        guard let tidy else { return }
        try tidy.setModel(model)
    }
    package func memoTidyEffort(_ effort: String?) throws {
        guard let tidy else { return }
        try tidy.setEffort(effort)
    }
    package func memoTidyInstructions(_ text: String) throws {
        guard let tidy else { return }
        try tidy.setInstructions(text)
    }
    package func memoTidyRetry() -> [String] { runner?.retry() ?? [] }
    package func memoTidyJob(agent: String) -> CLIMemoTidyJob? { runner?.job(agent: agent) }
    package func memoTidied(_ id: String) { runner?.tidied(id) }
    package func memoTidyPage(_ id: String, page: Int, text: String, title: String?) { runner?.page(id, page: page, text: text, title: title) }
}
