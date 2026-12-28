import DSBase
import DSConfig
import DSProtocol
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// AC-SAFE (design 7): 恢复出厂设置 runs only after the controller's physical confirmation, backs everything up first,
/// and keeps `local.json`. The confirmation is PICK-GUARD's (driven here through `ConfirmRig` and a simulated hand).
final class FactoryResetTests: XCTestCase {
    private final class Fake {
        let rig: ConfirmRig
        var backups = 0, resets = 0, removed = 0
        var backupFails = false, resetFails = false
        var cues: [ConfigCue] = [], delays: [Double] = []
        lazy var subject = FactoryReset(environment: .init(
            confirm: { [unowned self] in rig.confirm },
            backup: { [unowned self] in backups += 1; if backupFails { throw CocoaError(.fileWriteNoPermission) }; return "20261126-120000" },
            reset: { [unowned self] _, done in resets += 1; done(resetFails ? .failure(ConfigurationStore.Failure.io) : .success(.shipped)) },
            removeAssets: { [unowned self] in removed += 1 },
            emit: { [unowned self] in cues.append($0) }, after: { [unowned self] in delays.append($0); $1() },
            now: { Date(timeIntervalSince1970: 0) }, log: { _ in }))
        init(targets: [Int] = [2, 6]) { rig = ConfirmRig(targets: targets) }
        var touched: Bool { backups + resets + removed > 0 }
    }
    /// The default targets [2, 6]: right for the left stick, left for the right stick. Held past the 5 s asked for.
    private func gesture(_ transport: ControllerTransport = .usb) -> [Frame] {
        var hand = Hand(seed: 7); hand.transport = transport
        return hand.gesture(left: 90, right: 270, holdSeconds: FactoryReset.hold + 0.4)
    }

    func testConfirmedBacksUpResetsRemovesAssetsAndCues() throws {
        let f = Fake()
        XCTAssertTrue(f.subject.start())
        XCTAssertTrue(f.subject.running)
        XCTAssertFalse(f.subject.start(), "one at a time")
        XCTAssertFalse(f.touched, "nothing before the confirmation")
        f.rig.feed(gesture())
        XCTAssertEqual(f.rig.emitted.last, "confirm-done")
        XCTAssertEqual([f.backups, f.resets, f.removed], [1, 1, 1])
        XCTAssertEqual(f.cues, [.factoryResetDone]); XCTAssertEqual(f.delays, [FactoryReset.doneCueDelay])
        XCTAssertEqual(f.subject.last?.outcome, "done"); XCTAssertEqual(f.subject.last?.backup, "20261126-120000")
        XCTAssertFalse(f.subject.running)
    }

    func testTheRequestIsTheSharedServicesWithItsOwnSubject() {
        let f = Fake(); f.subject.start()
        XCTAssertEqual(f.rig.confirm.status.prompt, FactoryReset.prompt)
        f.rig.confirm.cancel()
        XCTAssertEqual(f.subject.last?.outcome, "cancelled"); XCTAssertEqual(f.subject.last?.reason, "user")
        XCTAssertFalse(f.touched)
    }

    func testCancelledUntrustedOrUnavailableTouchNothing() {
        let cancelled = Fake(); cancelled.subject.start(); cancelled.rig.feed(Array(gesture().prefix(300))); cancelled.rig.confirm.cancel()
        XCTAssertEqual(cancelled.subject.last?.outcome, "cancelled"); XCTAssertFalse(cancelled.touched)

        let untrusted = Fake(); untrusted.subject.start(); untrusted.rig.feed(gesture(), as: .remote)
        XCTAssertEqual(untrusted.subject.last?.outcome, "untrusted"); XCTAssertFalse(untrusted.touched)
        XCTAssertEqual(untrusted.subject.last?.reason, "source"); XCTAssertEqual(untrusted.subject.last?.detail, "remote", "the page names what failed")
        XCTAssertEqual(untrusted.rig.emitted.last, "confirm-untrusted")

        let unavailable = Fake(); unavailable.rig.link = nil
        XCTAssertFalse(unavailable.subject.start())
        XCTAssertEqual(unavailable.subject.last?.outcome, "unavailable"); XCTAssertEqual(unavailable.subject.last?.reason, "noController")
        XCTAssertFalse(unavailable.subject.running); XCTAssertFalse(unavailable.touched)
        XCTAssertEqual(unavailable.subject.state["unavailable"] as? String, "noController")
    }

    func testAFailedBackupResetsNothing() {
        let f = Fake(); f.backupFails = true; f.subject.start(); f.rig.feed(gesture())
        XCTAssertEqual(f.subject.last?.outcome, "failed"); XCTAssertEqual([f.backups, f.resets, f.removed], [1, 0, 0])
        XCTAssertEqual(f.cues, [])
        let g = Fake(); g.resetFails = true; g.subject.start(); g.rig.feed(gesture())
        XCTAssertEqual(g.subject.last?.outcome, "failed"); XCTAssertEqual([g.backups, g.resets, g.removed], [1, 1, 0])
    }

    /// No timing, gesture or anti-forgery of its own: the service decides; only the bridge's page commands and the
    /// diagnostics page reach it (not the tool service, not `dsctl`).
    func testItOwnsNoConfirmationLogicAndOnlyThePageReachesIt() throws {
        let root = Repository.root
        let own = try String(contentsOf: root.appendingPathComponent("Sources/DSRuntime/FactoryReset.swift"), encoding: .utf8)
        for forbidden in ["receive(", "RawReport", "tremor", "Timer", "DispatchTime.now() + hold"] { XCTAssertFalse(own.contains(forbidden), forbidden) }
        XCTAssertTrue(own.contains("redeem(proof, subject: Self.subject)"))
        let sources = root.appendingPathComponent("Sources")
        var callers: [String] = []
        for case let url as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("factoryReset.start(") || text.contains("FactoryReset(environment") { callers.append(url.lastPathComponent) }
        }
        XCTAssertEqual(callers.sorted(), ["PageBridge+Reset.swift"])
    }

    // MARK: Against the real store

    private func directory() throws -> URL {
        let url = try ConfigFixture.directory()
        return url
    }

    func testTheStoreGoesBackToShippedKeepsTheCardsAndCanBeReverted() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let files = ConfigFixture.files
        let path = dir.appendingPathComponent("config.json")
        let subject = ConfigurationStore(current: .shipped, path: path.path, source: "builtIn", files: files,
                                         transaction: ConfigTransaction(history: history))
        let rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        func run(_ body: (@escaping (Result<Configuration, Error>) -> Void) -> Void) throws -> Configuration {
            let done = expectation(description: "store"); var result: Result<Configuration, Error>!
            body { result = $0; done.fulfill() }; wait(for: [done], timeout: 5); return try result.get()
        }
        let changed = ConfigFixture.value(#""base":{"l2":"copy"},"parameters":{"cursorSpeed":2100},"apps":{"com.x":{"base":{"l2":"paste"}}}"#)
        _ = try run { subject.apply(try! changed.encoded(), expectedRevision: subject.revision, runtime: rig.runtime, completion: $0) }
        let local = dir.appendingPathComponent("local.json"), localBefore = try? Data(contentsOf: local)
        let trash = subject.current.trash, edited = subject.current.editedAt

        XCTAssertEqual(try run { subject.factoryReset(runtime: rig.runtime, completion: $0) }.version, Configuration.shipped.version)
        XCTAssertEqual(subject.current.trash, trash); XCTAssertEqual(subject.current.editedAt, edited)
        XCTAssertEqual(try? Data(contentsOf: local), localBefore, "local.json untouched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path), "config.json goes, as a reset does")
        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["ui", "factory"])

        // The version before it is in the history: 回退 brings it back.
        let done = expectation(description: "revert"); var reverted: ConfigCommitResult!
        subject.revert(to: changed.version, runtime: rig.runtime) { reverted = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(reverted.ok, "\(reverted.problems)")
        XCTAssertEqual(subject.current.version, changed.version)
    }

    /// The way back is the backup, not 回退: once `assets/` is gone, a version from before that names an asset is
    /// refused (`safety.assets`), and the refusal says which backup to restore — also after a relaunch.
    func testRevertingPastTheFactoryResetPointsAtTheBackup() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let savedAssets = Assets.shared; Assets.shared = Assets(root: dir); defer { Assets.shared = savedAssets }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("assets/wheel"), withIntermediateDirectories: true)
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle r="4" cx="5" cy="5"/></svg>"#.utf8)
            .write(to: dir.appendingPathComponent("assets/wheel/a.svg"))
        let history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let files = ConfigFixture.files
        let path = dir.appendingPathComponent("config.json").path
        let subject = ConfigurationStore(current: .shipped, path: path, source: "builtIn", files: files,
                                         transaction: ConfigTransaction(history: history))
        let rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        func block<T>(_ body: (@escaping (T) -> Void) -> Void) -> T {
            let done = expectation(description: "store"); var value: T!
            body { value = $0; done.fulfill() }; wait(for: [done], timeout: 5); return value
        }
        let withAsset = ConfigFixture.value(#""wheel":{"up":{"image":"assets/wheel/a.svg","name":"图","action":"copy"}}"#)
        let applied: Result<Configuration, Error> = block { subject.apply(try! withAsset.encoded(), expectedRevision: subject.revision, runtime: rig.runtime, completion: $0) }
        let before = try applied.get().version
        let reset: Result<Configuration, Error> = block { subject.factoryReset(runtime: rig.runtime, backup: "20261126-120000", completion: $0) }
        XCTAssertNoThrow(try reset.get())
        try FileManager.default.removeItem(at: dir.appendingPathComponent("assets"))   // as FactoryReset does next
        history.flush()

        let refused: ConfigCommitResult = block { subject.revert(to: before, runtime: rig.runtime, completion: $0) }
        XCTAssertFalse(refused.ok)
        XCTAssertFalse(refused.problems.contains { $0.code == .versionNotFound }, "the version is there: it says why it cannot come back")
        let problem = try XCTUnwrap(refused.problems.first, "\(refused.problems)")
        XCTAssertEqual(problem.next, L10n.t("app.configTransaction.safety.assets.factory.hint", ["backup": "20261126-120000"]))
        XCTAssertTrue(problem.next.contains("20261126-120000"))
        XCTAssertTrue(subject.current.wheel.isEmpty, "nothing changed")

        // After a relaunch the backup's name is gone, but the history still knows the version came before a factory reset.
        history.flush()
        let relaunched = ConfigurationStore(current: subject.current, path: path, source: "builtIn", files: files,
                                            transaction: ConfigTransaction(history: history))
        let again: ConfigCommitResult = block { relaunched.revert(to: before, runtime: rig.runtime, completion: $0) }
        XCTAssertEqual(again.problems.first?.next, L10n.t("app.configTransaction.safety.assets.factoryUnknown.hint"))
        // A version that came before no factory reset keeps the usual advice.
        XCTAssertNotEqual(L10n.t("app.configTransaction.safety.assets.hint"), problem.next)
    }

    /// The page's block reset: Profiles, user macros and wheel content stay; recorded as `reset`, and revertable.
    func testABlockResetKeepsTheUsersOwnAndCanBeReverted() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let files = ConfigFixture.files
        let subject = ConfigurationStore(current: .shipped, path: dir.appendingPathComponent("config.json").path, source: "builtIn",
                                         files: files, transaction: ConfigTransaction(history: history))
        let rig = ConnectionRig(configuration: subject.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { subject.current }; rig.connect()
        let changed = ConfigFixture.value(#""base":{"l2":"copy","r2":"user:copy"},"macros":{"user:copy":{"keyCodes":[55,8]}},"parameters":{"cursorSpeed":2100},"apps":{"com.x":{"base":{"l2":"paste"}}},"wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}"#)
        let applied = expectation(description: "apply")
        subject.apply(try changed.encoded(), expectedRevision: subject.revision, runtime: rig.runtime) { _ in applied.fulfill() }
        wait(for: [applied], timeout: 5)
        let reset = expectation(description: "reset"); var result: Result<Configuration, Error>!
        subject.reset(blocks: [.input], expectedRevision: subject.revision, runtime: rig.runtime) { result = $0; reset.fulfill() }
        wait(for: [reset], timeout: 5)
        let now = try result.get()
        XCTAssertEqual(now.parameters.numbers["cursorSpeed"], Configuration.shipped.parameters.numbers["cursorSpeed"])
        XCTAssertEqual(now.base["l2"], .copy); XCTAssertNotNil(now.macros["user:copy"]); XCTAssertNotNil(now.apps["com.x"])
        XCTAssertEqual(now.wheel.count, 1)

        // The agent's entry (AC-CLI): against a base version; a stale base or a refused result changes nothing.
        let stale = expectation(description: "stale"); var refused: ConfigCommitResult!
        subject.reset(blocks: [.keys], base: changed.version, runtime: rig.runtime) { refused = $0; stale.fulfill() }
        wait(for: [stale], timeout: 5)
        XCTAssertEqual(refused.problems.map(\.code), [.stale])
        let cut = expectation(description: "cut loose"); var cutLoose: ConfigCommitResult!
        subject.reset(blocks: [.macros], base: subject.current.version, runtime: rig.runtime) { cutLoose = $0; cut.fulfill() }
        wait(for: [cut], timeout: 5)
        XCTAssertFalse(cutLoose.ok); XCTAssertEqual(subject.current, now)

        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["ui", "reset"])
        let back = expectation(description: "revert"); var reverted: ConfigCommitResult!
        subject.revert(to: changed.version, runtime: rig.runtime) { reverted = $0; back.fulfill() }
        wait(for: [back], timeout: 5)
        XCTAssertTrue(reverted.ok, "\(reverted.problems)"); XCTAssertEqual(subject.current.version, changed.version)
    }
}
