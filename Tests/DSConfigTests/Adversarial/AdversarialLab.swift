import XCTest
import DSConfig   // AC-RED: no @testable — only the package's own API (what dsctl and the App use)

/// AC-RED: a configuration library with nothing around it, driven the way an adversarial caller would: operations as
/// JSON, commits against a base it read, the history on disk in a temporary folder. `file` stands in for `config.json`
/// (what the last successful commit wrote); nothing outside the temporary folder is touched.
///
/// Versions, plan hashes and candidates are opaque strings taken from replies; nothing here hashes content itself.
final class AdversarialLab {
    let folder: URL
    var history: ConfigHistory
    var transaction: ConfigTransaction
    /// What runs: the last configuration a commit wrote.
    var file: Configuration
    var writes = 0

    init(_ start: Configuration = .shipped) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ac-red-\(UUID().uuidString)", isDirectory: true)
        history = ConfigHistory(directory: folder.appendingPathComponent("history"))
        transaction = ConfigTransaction(history: history)
        file = start
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// As after a restart: the same history folder read again.
    func restart() {
        history.flush()
        history = ConfigHistory(directory: folder.appendingPathComponent("history"))
        transaction = ConfigTransaction(history: history)
    }

    static func ops(_ json: [[String: Any]]) throws -> [ConfigOp] { try json.map { try ConfigOp(json: $0) } }

    @discardableResult
    func commit(_ ops: [[String: Any]], base: String? = nil, opId: String? = nil, actor: ConfigActor = .agent) throws -> ConfigCommitResult {
        commit(ConfigCommitRequest(base: base ?? file.version, ops: try Self.ops(ops), opId: opId, actor: actor))
    }
    func commit(_ request: ConfigCommitRequest) -> ConfigCommitResult {
        transaction.commit(request, current: file) { [self] candidate in file = candidate; writes += 1; return true }
    }
    func plan(_ ops: [[String: Any]], base: String? = nil) throws -> ConfigPlan {
        transaction.plan(file, base: base ?? file.version, ops: try Self.ops(ops))
    }
    func revert(to version: String, opId: String? = nil) -> ConfigCommitResult {
        switch transaction.revert(to: version, current: file, opId: opId) {
        case .finished(let result): return result
        case .ready(let staged): file = staged.candidate; writes += 1; return transaction.record(staged)
        }
    }

    /// A version's file content (`current`: what runs); nil when the history does not keep it.
    func content(_ version: String) -> [String: Any]? {
        history.flush()
        return version == "current" || version == file.version ? file.fileObject : history.version(version)
    }

    /// `dsctl <line>` on this lab, answered as the App answers it (writes commit here).
    @discardableResult
    func dsctl(_ line: String) -> CLIReply {
        var reply: CLIReply?
        CLIEngine(host: LabHost(self)).run(CLIRequest(words: (try? CLIWords.split(line)) ?? [line])) { reply = $0 }
        return reply!
    }

    var entries: [ConfigHistory.Entry] { history.flush(); return history.all }
}

/// The lab as the engine's host.
final class LabHost: CLIHost {
    let lab: AdversarialLab
    init(_ lab: AdversarialLab) { self.lab = lab }
    var current: Configuration { lab.file }
    var history: ConfigHistory? { lab.history }
    var callFolder: URL? { nil }
    var runtime: CLIRuntime { CLIRuntime(running: true, uiLanguage: "zh-Hans", appVersion: "test") }
    var canWrite: Bool { true }
    func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { completion(lab.commit(request)) }
    func skillStatus() -> [String: Any] { [:] }
}

/// The invariant every adversarial test ends on: what runs passed every check, read back exactly as it is.
func assertRunsOnlyValid(_ configuration: Configuration, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        let read = try Configuration.validated(configuration.encoded())
        XCTAssertEqual(read.version, configuration.version, "the running configuration reads back as itself " + message(), file: file, line: line)
        for rule in SafetyRules.all { try rule.check(read) }
    } catch {
        XCTFail("the running configuration does not pass: \(error) " + message(), file: file, line: line)
    }
}

func codes(_ result: ConfigCommitResult) -> [String] { result.problems.map(\.code.rawValue) }
func codes(_ plan: ConfigPlan) -> [String] { plan.problems.map(\.code.rawValue) }

/// A fixed-seed generator (SplitMix64): a failing sequence is reproduced by its seed.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A configuration body as a whole file's text.
func configText(_ body: String) -> String { "{\"schemaVersion\":1" + (body.isEmpty ? "" : "," + body) + "}" }
