import DSAudio
import DSConfig
import DSRuntime
import Foundation
import PAL

/// A stand-in for the store behind `dsctl`: what it commits is kept in memory.
final class FakeToolHost: AppToolHost {
    var current = Configuration.shipped
    let transaction: ConfigTransaction
    var history: ConfigHistory? { transaction.history }
    var callFolder: URL? { nil }
    var canWrite: Bool { true }
    var outsideEdit: String?
    var runtime: CLIRuntime {
        CLIRuntime(running: true, controller: "usb", uiLanguage: "zh-Hans", appVersion: "9.9", outsideEdit: outsideEdit)
    }
    var commits = 0, observed = 0
    var busy = false
    init(history: ConfigHistory?) { transaction = ConfigTransaction(history: history) }
    func observe() { observed += 1; transaction.observe(current) }
    func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) {
        commits += 1
        if busy {
            var result = ConfigCommitResult(before: current.version, version: current.version)
            result.checked = true; result.problems = [.init(.invalidValue, rule: "transaction.write", reason: "busy")]
            completion(result); return
        }
        let result = transaction.commit(request, current: current) { self.current = $0; return true }
        AppEngine.loop.post { completion(result) }
    }
    func skillStatus() -> [String: Any] { ["targets": [[String: Any]](), "agents": [["id": "claude", "label": "Claude Code", "state": "current"]]] }
}
