import DSBase
import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// AC-SAFE (design 1): config.json changed from outside — refused when it does not pass (the configuration before it
/// keeps running), loaded and recorded as actor `file` when it does; the watcher's debounce, retries and cues.
final class ConfigWatcherTests: XCTestCase {
    // MARK: The store's reload

    private func directory() throws -> URL {
        let url = try ConfigFixture.directory()
        return url
    }
    private func store(_ dir: URL, history: ConfigHistory) -> ConfigurationStore {
        let files = ConfigFixture.files
        return ConfigurationStore(current: .shipped, path: dir.appendingPathComponent("config.json").path, source: "builtIn",
                                  files: files, transaction: ConfigTransaction(history: history))
    }
    private func reload(_ subject: ConfigurationStore, _ rig: ConnectionRig) -> ConfigurationStore.ReloadOutcome {
        let done = expectation(description: "reload")
        var outcome: ConfigurationStore.ReloadOutcome!
        subject.reloadFromFile(runtime: rig.runtime) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return outcome
    }

    func testAnInvalidFileIsNeverAppliedAndAValidOneIsRecordedAsFile() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let subject = store(dir, history: history), rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        let file = dir.appendingPathComponent("config.json"), revision = subject.revision

        // Not JSON, a wrong value, a refused safety rule: none of them runs.
        for bad in [#"{"schemaVersion":1,"#, #"{"schemaVersion":1,"slashText":7}"#,
                    #"{"schemaVersion":1,"input":{"gestures":{"seq:r3>r2Full":"none"}}}"#] {
            try Data(bad.utf8).write(to: file)
            XCTAssertEqual(reload(subject, rig), .rejected, bad)
            XCTAssertEqual(subject.current, .shipped, bad)
            XCTAssertEqual(subject.revision, revision, bad)
            XCTAssertFalse(subject.diagnostics.isEmpty, bad)
            let change = try XCTUnwrap(subject.status().lastExternalChange)
            XCTAssertFalse(change.accepted); XCTAssertNil(change.version); XCTAssertFalse(change.problems.isEmpty)
        }
        XCTAssertTrue(rig.runtime.accepting)

        // A good one: loaded, counted, recorded.
        let changed = ConfigFixture.value(#""base":{"l2":"copy"}"#)
        try changed.encoded().write(to: file)
        XCTAssertEqual(reload(subject, rig), .loaded)
        XCTAssertEqual(subject.current, changed)
        XCTAssertEqual(Desk.control.coordinator.configuration, changed)
        XCTAssertEqual(subject.revision.counter, revision.counter + 1)
        XCTAssertTrue(subject.diagnostics.isEmpty)
        let change = try XCTUnwrap(subject.status().lastExternalChange)
        XCTAssertTrue(change.accepted); XCTAssertEqual(change.version, changed.version)
        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["file"])
        XCTAssertEqual(history.all.last?.after, changed.version)

        // The same file again (the App's own write coming back): nothing.
        XCTAssertEqual(reload(subject, rig), .unchanged)
        history.flush()
        XCTAssertEqual(history.all.count, 1)
        XCTAssertEqual(subject.revision.counter, revision.counter + 1)

        // The status's shape (the page and `dsctl status` read this).
        let json = subject.status().json
        XCTAssertEqual(Set(json.keys), ["warnings", "lastExternalChange", "historyError"])
        XCTAssertEqual(Set((json["lastExternalChange"] as? [String: Any] ?? [:]).keys), ["at", "accepted", "version", "problems"])
    }

    /// A page save that lands while the watcher reads waits for it (never BUSY for a read the user did not start), then
    /// runs against what is current: applied when the file changed nothing, refused as stale when it loaded a change.
    func testAPageSaveDuringAReloadWaitsForIt() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let subject = store(dir, history: ConfigHistory(directory: dir.appendingPathComponent("history")))
        let rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        let file = dir.appendingPathComponent("config.json")
        func save(during reload: () -> Void) -> (ConfigurationStore.ReloadOutcome?, Result<Configuration, Error>?, [String]) {
            var order: [String] = [], outcome: ConfigurationStore.ReloadOutcome?, saved: Result<Configuration, Error>?
            let both = expectation(description: "both"); both.expectedFulfillmentCount = 2
            reload()
            subject.reloadFromFile(runtime: rig.runtime) { outcome = $0; order.append("reload"); both.fulfill() }
            let draft = ConfigFixture.value(#""base":{"r2":"paste"}"#)
            subject.apply(try! draft.encoded(), expectedRevision: subject.revision, runtime: rig.runtime) {
                saved = $0; order.append("save"); both.fulfill()
            }
            wait(for: [both], timeout: 5)
            return (outcome, saved, order)
        }
        // The file holds what runs: the save goes through after the read.
        let same = save { try! subject.current.encoded().write(to: file) }
        XCTAssertEqual(same.0, .unchanged); XCTAssertEqual(same.2, ["reload", "save"])
        XCTAssertEqual(try same.1?.get().base["r2"], .paste)
        // The file brought a change: the normal check refuses the save as stale (its draft was made before).
        let changed = ConfigFixture.value(#""base":{"l2":"copy"}"#)
        let other = save { try! changed.encoded().write(to: file) }
        XCTAssertEqual(other.0, .loaded); XCTAssertEqual(other.2, ["reload", "save"])
        XCTAssertEqual((try? other.1?.get()).flatMap { $0 }, nil)
        if case .failure(let error)? = other.1 { XCTAssertEqual(error as? ConfigurationStore.Failure, .stale) } else { XCTFail("not refused") }
        XCTAssertEqual(subject.current, changed)
    }

    /// Only past the bound does the save answer BUSY (a read stuck behind a slow disk).
    func testAPageSaveGivesUpOnlyAfterTheBound() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let subject = store(dir, history: ConfigHistory(directory: dir.appendingPathComponent("history")))
        let rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        let saved = ConfigurationStore.reloadWait; ConfigurationStore.reloadWait = 0.05; defer { ConfigurationStore.reloadWait = saved }
        let disk = DispatchSemaphore(value: 0); subject.worker.async { disk.wait() }
        let read = expectation(description: "read"), gaveUp = expectation(description: "busy")
        subject.reloadFromFile(runtime: rig.runtime) { _ in read.fulfill() }
        var answers = 0
        subject.apply(try ConfigFixture.value(#""base":{"r2":"paste"}"#).encoded(), expectedRevision: subject.revision, runtime: rig.runtime) {
            answers += 1
            if case .failure(let error) = $0 { XCTAssertEqual(error as? ConfigurationStore.Failure, .busy) } else { XCTFail("applied") }
            gaveUp.fulfill()
        }
        wait(for: [gaveUp], timeout: 5)
        disk.signal()
        wait(for: [read], timeout: 5)
        XCTAssertEqual(answers, 1, "answered once, not again when the read ends")
        XCTAssertEqual(subject.current, .shipped)
    }

    // MARK: The watcher

    private final class Rig {
        var outcomes: [ConfigurationStore.ReloadOutcome] = []
        var reloads = 0, hash: String? = "a"
        var cues: [ConfigCue] = []
        var timers: [(Double, () -> Void)] = []
        lazy var watcher = ConfigWatcher(path: "/nonexistent/config.json", environment: .init(
            reload: { [unowned self] done in reloads += 1; done(outcomes.isEmpty ? .unchanged : outcomes.removeFirst()) },
            fileHash: { [unowned self] in hash }, emit: { [unowned self] in cues.append($0) },
            after: { [unowned self] in timers.append(($0, $1)) }, log: { _ in }), source: PolledFileSource(path: "/nonexistent/config.json"))
        /// Runs the timers due now (the debounce, a retry).
        func settle() { while !timers.isEmpty { let due = timers; timers = []; due.forEach { $0.1() } } }
    }

    func testChangesSettleBeforeOneRead() {
        let rig = Rig()
        rig.watcher.changed(); rig.watcher.changed(); rig.watcher.changed()
        XCTAssertEqual(rig.timers.map(\.0), [0.5, 0.5, 0.5])
        rig.settle()
        XCTAssertEqual(rig.reloads, 1, "only the last change reads")
    }

    func testCues() {
        let rig = Rig()
        rig.outcomes = [.rejected]; rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.cues, [.fileRejected])
        // The same mistake saved again: quiet.
        rig.outcomes = [.rejected]; rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.cues, [.fileRejected])
        // Another mistake: heard.
        rig.hash = "b"; rig.outcomes = [.rejected]; rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.cues, [.fileRejected, .fileRejected])
        rig.outcomes = [.loaded]; rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.cues, [.fileRejected, .fileRejected, .fileLoaded])
        // The App's own write: nothing.
        rig.outcomes = [.unchanged]; rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.cues.count, 3)
    }

    func testBusyOrHalfWrittenTriesThreeMoreTimes() {
        let rig = Rig()
        rig.outcomes = [.busy, .unreadable, .busy, .busy, .loaded]
        rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.reloads, 4, "one read and three retries")
        XCTAssertEqual(rig.cues, [])
        rig.outcomes = [.busy, .loaded]; rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.cues, [.fileLoaded])
    }

    func testStoppedReadsNothing() {
        let rig = Rig()
        rig.watcher.changed(); rig.watcher.stop(); rig.settle()
        XCTAssertEqual(rig.reloads, 0)
        rig.watcher.changed(); rig.settle()
        XCTAssertEqual(rig.reloads, 0)
    }

    func testEveryCueIsRegistered() {
        for cue in ConfigCue.allCases {
            XCTAssertNotNil(Names.table.events[cue.event], cue.event)
            let rendered = cue.render(strength: 1)
            XCTAssertFalse(rendered.L.isEmpty, cue.event)
            XCTAssertLessThanOrEqual(rendered.L.map(abs).max() ?? 0, 1, cue.event)
        }
    }
}
