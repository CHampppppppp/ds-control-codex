import DSBase
import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// AC-CORE in the App: every write of the configuration goes through the transaction and into the history; the library
/// validates as it does inside the App.
final class ConfigurationTransactionTests: XCTestCase {
    private var root: URL { Repository.root }

    // MARK: Structure

    /// The only place that writes `config.json` is the store's transaction path: `Prepared(` is made in
    /// DSRuntime/ConfigurationStore.swift alone, and each write there is followed by `transaction.record`. main.swift's one-time
    /// settings move goes through `commitAtLaunch`.
    func testEveryAppWriteGoesThroughTheTransaction() throws {
        let sources = root.appendingPathComponent("Sources/ds-pad")
        // The shared halves are the app's too; the store itself is the one place that makes and commits them.
        let files = try ["ds-pad", "DSRuntime", "DSAudio", "DSApp"].flatMap {
            try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Sources/" + $0), includingPropertiesForKeys: nil)
        }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "ConfigurationStore.swift" }
        for file in files {
            let name = file.lastPathComponent, text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("Prepared("), "\(name) makes its own Prepared: write through ConfigurationStore")
            XCTAssertFalse(Self.commitsFiles(text), "\(name) commits files itself")
            XCTAssertFalse(text.range(of: #"(write|createFile)\(.*config\.json"#, options: .regularExpression) != nil, name)
        }
        let store = try String(contentsOf: root.appendingPathComponent("Sources/DSRuntime/ConfigurationStore.swift"), encoding: .utf8)
        // Prepared made for writing: in `pending` (apply / reset / replace / launch) and `run` (agent commits, revert);
        // the refresh read and the watcher's read of config.json (AC-SAFE `reloadFromFile`) are read-only.
        let made = store.components(separatedBy: "Prepared(path:").count - 1
        XCTAssertEqual(made, 4)
        XCTAssertEqual(store.components(separatedBy: "readOnly:true)").count - 1, 2)
        // Each commit is recorded: the store's mutate, the launch write, the refresh's reload and the watcher's reload
        // (both actor file), and an agent commit that changed nothing (no file written, its op id kept: AC-RED H6).
        XCTAssertEqual(store.components(separatedBy: "transaction.record(").count - 1, 5)
        let main = try String(contentsOf: sources.appendingPathComponent("main.swift"), encoding: .utf8)
        XCTAssertTrue(main.contains("ConfigurationStore.commitAtLaunch("))
        XCTAssertTrue(main.contains("transaction:transaction)"))
        // The page's writes (applyConfig, resetBlocks, writeSettings, import, restore) reach the store's entries; the
        // factory reset (AC-SAFE) commits through the store's own `factoryReset`.
        let bridge = try ["DSRuntime/PageBridge.swift", "DSRuntime/PageBridge+Commands.swift", "DSRuntime/PageBridge+Settings.swift", "DSRuntime/PageBridge+Setup.swift", "DSRuntime/PageBridge+Reset.swift"].map {
            try String(contentsOf: root.appendingPathComponent("Sources").appendingPathComponent($0), encoding: .utf8)
        }.joined()
        for call in ["store.apply(config!", "store.reset(blocks:", "store.apply(data", "store.replace("] { XCTAssertTrue(bridge.contains(call), call) }
        let factory = try String(contentsOf: root.appendingPathComponent("Sources/DSRuntime/FactoryReset.swift"), encoding: .utf8)
        XCTAssertTrue(factory.contains("store.factoryReset("))
    }

    /// A `.commit()` call other than Core Animation's (`CATransaction.commit()`, PICK-PAD's overlay) and the
    /// light output's (`feedback.commit()`, ConnectionRuntime).
    static func commitsFiles(_ text: String) -> Bool {
        text.range(of: #"(?<!CATransaction|feedback)\.commit\(\)"#, options: .regularExpression) != nil
    }
    func testTheCommitCheckSkipsCoreAnimation() {
        XCTAssertFalse(Self.commitsFiles("CATransaction.begin(); layer.opacity = 1; CATransaction.commit()"))
        XCTAssertTrue(Self.commitsFiles("try prepared.commit()"))
        XCTAssertTrue(Self.commitsFiles("try ConfigurationStore.Prepared(path: p, candidate: c, reset: false, files: .init()).commit()"))
    }

    // MARK: Parity

    /// The fixture `DSConfigTests.ParityTests` checks with the library alone gives the same results here.
    func testTheAppValidatesLikeTheLibrary() throws {
        let url = root.appendingPathComponent("Tests/Fixtures/config-parity.json")
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for item in try XCTUnwrap(fixture["cases"] as? [[String: Any]]) {
            let config = item["config"]!
            let data = config as? String == "$shipped" ? Data(Configuration.shippedJSON.utf8) : try JSONSerialization.data(withJSONObject: config)
            var field: String?
            do { _ = try Configuration.validated(data) } catch { field = (error as? Configuration.Invalid)?.field ?? "\(error)" }
            XCTAssertEqual(field, item["error"] as? String, item["name"] as? String ?? "")
        }
        // And the library's name tables are the App's own.
        XCTAssertEqual(try ConfigNames.fromApp().json(), ConfigNames.shipped.json())
    }

    // MARK: Store

    private func directory() throws -> URL {
        let url = try ConfigFixture.directory()
        return url
    }
    private func store(_ dir: URL, history: ConfigHistory) -> ConfigurationStore {
        let files = ConfigFixture.files
        return ConfigurationStore(current: .shipped, path: dir.appendingPathComponent("config.json").path, source: "builtIn",
                                  files: files, transaction: ConfigTransaction(history: history))
    }
    private func wait<T>(_ body: (@escaping (T) -> Void) -> Void) -> T {
        let done = expectation(description: "store operation")
        var value: T!
        body { value = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return value
    }

    func testPageAgentAndRevertWritesAreRecorded() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let subject = store(dir, history: history), rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        let start = subject.current.version
        XCTAssertEqual(subject.revision.version, start)

        // The page.
        let changed = ConfigFixture.value(#""base":{"l2":"copy"}"#)
        let applied: Result<Configuration, Error> = wait { done in
            subject.apply(try! changed.encoded(), expectedRevision: subject.revision, runtime: rig.runtime, completion: done)
        }
        XCTAssertEqual(try applied.get(), changed)
        XCTAssertEqual(subject.revision.version, changed.version)

        // An agent, against the version it read.
        let op = try ConfigOp(json: ["op": "set", "ref": "profile:default/slot:r2", "value": "copy"])
        let agent: ConfigCommitResult = wait { done in
            subject.commit(.init(base: subject.current.version, ops: [op], opId: "a-1", actor: .agent), runtime: rig.runtime, completion: done)
        }
        XCTAssertTrue(agent.ok, "\(agent.problems)")
        XCTAssertEqual(subject.current.base["r2"], .copy)
        XCTAssertEqual(try Configuration.validated(Data(contentsOf: dir.appendingPathComponent("config.json"))).version, agent.version)
        // The same call again: the commit already made, nothing written twice.
        let again: ConfigCommitResult = wait { done in
            subject.commit(.init(base: agent.before, ops: [op], opId: "a-1", actor: .agent), runtime: rig.runtime, completion: done)
        }
        XCTAssertTrue(again.duplicate); XCTAssertTrue(again.ok)
        // An old base.
        let stale: ConfigCommitResult = wait { done in
            subject.commit(.init(base: start, ops: [op], actor: .agent), runtime: rig.runtime, completion: done)
        }
        XCTAssertEqual(stale.problems.map(\.code), [.stale])

        // Back to where it started: a new commit.
        let reverted: ConfigCommitResult = wait { done in subject.revert(to: start, runtime: rig.runtime, completion: done) }
        XCTAssertTrue(reverted.ok, "\(reverted.problems)")
        XCTAssertEqual(subject.current.version, start)
        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["ui", "agent", "revert"])
        XCTAssertNil(history.lastError)
    }

    /// Two quick writes of the cards alone (edit times, in local.json): the version stays, the counter moves, so a page
    /// still holding the first revision is refused as stale.
    func testCardWritesMoveTheCounterNotTheVersion() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let subject = store(dir, history: ConfigHistory(directory: dir.appendingPathComponent("history")))
        let rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        let first = subject.revision
        for seconds in [1_700_000_000, 1_700_000_001] {
            var carded = subject.current
            carded.editedAt["base.l2"] = seconds
            let result: Result<Configuration, Error> = wait { done in
                subject.apply(try! carded.encoded(), expectedRevision: subject.revision, runtime: rig.runtime, completion: done)
            }
            XCTAssertNoThrow(try result.get())
        }
        XCTAssertEqual(subject.revision.counter, first.counter + 2)
        XCTAssertEqual(subject.revision.version, first.version, "the content did not change")
        let late: Result<Configuration, Error> = wait { done in
            subject.apply(try! subject.current.encoded(), expectedRevision: first, runtime: rig.runtime, completion: done)
        }
        guard case .failure(let error) = late else { return XCTFail("an old revision was accepted") }
        XCTAssertEqual(error as? ConfigurationStore.Failure, .stale)
    }

    /// The one-time move at launch is a commit too (actor `import`).
    func testTheLaunchMoveIsRecorded() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let moved = ConfigFixture.value(#""parameters":{"cursorSpeed":3100}"#)
        let files = ConfigFixture.files
        try ConfigurationStore.commitAtLaunch(moved, over: .shipped, path: dir.appendingPathComponent("config.json").path, actor: .import,
                                              transaction: ConfigTransaction(history: history), files: files)
        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["import"])
        XCTAssertEqual(history.all.first?.after, moved.version)
        XCTAssertNotNil(history.version(moved.version))
    }
}
