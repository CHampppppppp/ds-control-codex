import XCTest
@testable import DSTesting
@testable import ds_pad

/// CFG-CORE: the settings that were in UserDefaults move once into the configuration and `local.json`.
final class SettingsMigrationTests: XCTestCase {
    private var suite = "", defaults: UserDefaults!
    override func setUpWithError() throws {
        suite = "cfg-core-migration-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func fill() {
        defaults.set("wood", forKey: "hapticFeel")
        defaults.set(0.6, forKey: "hapticStrength")
        defaults.set(!Configuration.builtIn.dictation.micLock, forKey: "micLockEnabled")
        defaults.set(!Configuration.builtIn.dictation.memoFeedback, forKey: "memoFeedbackRepository")
        defaults.set("/Users/me/Memos", forKey: "memoFolder")
        defaults.set("left", forKey: "handoffEdge")
        defaults.set("not-a-real-passphrase", forKey: "handoffPassphrase")
    }

    func testValuesMoveOnceAndThePassphraseStays() throws {
        fill()
        let dir = try ConfigFixture.directory(), path = dir.appendingPathComponent("config.json").path
        let local = LocalStore(); local.use(directory: dir.path)
        var writes = 0
        let outcome = SettingsMigration.run(.builtIn, defaults: defaults, local: local, fileSound: true) {
            writes += 1
            try ConfigurationStore.Prepared(path: path, candidate: $0, reset: false, files: .init()).commit()
        }
        XCTAssertTrue(outcome.done)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(outcome.configuration.haptics.feel, "wood")
        XCTAssertEqual(outcome.configuration.haptics.strength, 0.6)
        XCTAssertEqual(outcome.configuration.dictation.micLock, !Configuration.builtIn.dictation.micLock)
        XCTAssertEqual(outcome.configuration.dictation.memoFeedback, !Configuration.builtIn.dictation.memoFeedback)
        XCTAssertEqual(local.string(forKey: "memoFolder"), "/Users/me/Memos")
        XCTAssertEqual(local.string(forKey: "handoffEdge"), "left")
        XCTAssertFalse(outcome.moved.contains("handoffPassphrase"))
        XCTAssertEqual(defaults.integer(forKey: SettingsMigration.flag), 1)
        XCTAssertEqual(defaults.string(forKey: "handoffPassphrase"), "not-a-real-passphrase", "the secret is left where it was")
        XCTAssertEqual(defaults.string(forKey: "hapticFeel"), "wood", "old keys stay for an older version")

        let written = Configuration.resolve(arguments: ["--config", path]).configuration
        XCTAssertEqual(written.haptics.feel, "wood")
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
            XCTAssertFalse(try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8).contains("not-a-real-passphrase"), file)
        }
        XCTAssertFalse(String(decoding: try written.encoded(local: false), as: UTF8.self).contains("not-a-real-passphrase"))

        // Never again.
        defaults.set("rubber", forKey: "hapticFeel")
        let second = SettingsMigration.run(written, defaults: defaults, local: local, fileSound: true) { _ in writes += 1 }
        XCTAssertFalse(second.done); XCTAssertEqual(writes, 1); XCTAssertEqual(second.configuration.haptics.feel, "wood")
    }
    func testInvalidValuesAreSkipped() {
        defaults.set("velvet", forKey: "hapticFeel")
        defaults.set(9.0, forKey: "hapticStrength")
        defaults.set("not a bool", forKey: "micLockEnabled")
        defaults.set("relative/path", forKey: "memoFolder")
        defaults.set("middle", forKey: "handoffEdge")
        let local = LocalStore()
        let outcome = SettingsMigration.run(.builtIn, defaults: defaults, local: local, fileSound: true) { _ in XCTFail("nothing valid to write") }
        XCTAssertTrue(outcome.done)
        XCTAssertEqual(Set(outcome.skipped), ["hapticFeel", "hapticStrength", "micLockEnabled", "memoFolder", "handoffEdge"])
        XCTAssertEqual(outcome.configuration, .builtIn)
        XCTAssertNil(local.string(forKey: "memoFolder"))
    }
    func testABrokenFileIsNeverOverwrittenAndTheMoveIsTriedAgain() {
        fill()
        let outcome = SettingsMigration.run(.builtIn, defaults: defaults, local: LocalStore(), fileSound: false) { _ in XCTFail("must not write") }
        XCTAssertFalse(outcome.done)
        XCTAssertNotEqual(defaults.integer(forKey: SettingsMigration.flag), 1)
    }
    func testAFailedWriteLeavesTheFlagUnset() {
        fill()
        struct Boom: Error {}
        let local = LocalStore()
        let outcome = SettingsMigration.run(.builtIn, defaults: defaults, local: local, fileSound: true) { _ in throw Boom() }
        XCTAssertFalse(outcome.done)
        XCTAssertNotEqual(defaults.integer(forKey: SettingsMigration.flag), 1)
        XCTAssertNil(local.string(forKey: "memoFolder"), "local items wait for the configuration write")
    }
}
