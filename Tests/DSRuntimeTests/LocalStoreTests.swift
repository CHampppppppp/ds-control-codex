import DSAudio
import DSBase
import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-CORE · Local: this Mac's own items go to `local.json`, never into the shareable `config.json`.
final class LocalStoreTests: XCTestCase {
    private func commit(_ c: Configuration, _ path: String) throws {
        try ConfigurationStore.Prepared(path: path, candidate: c, reset: false, files: .init()).commit()
    }
    private func json(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private var edited: Configuration {
        var c = Configuration.builtIn
        c.editedAt["base.cross"] = 1_700_000_000
        c.trash["hold:cross"] = .init(action: .cut)
        return c
    }

    func testCardsAreWrittenToLocalJSONAndReadBack() throws {
        let dir = try ConfigFixture.directory(), path = dir.appendingPathComponent("config.json").path
        try commit(edited, path)
        let config = try json(dir.appendingPathComponent("config.json"))
        XCTAssertNil(config["editedAt"]); XCTAssertNil(config["trash"])
        let local = try json(dir.appendingPathComponent("local.json"))
        let cards = try XCTUnwrap(local["cards"] as? [String: Any])
        XCTAssertEqual((cards["editedAt"] as? [String: Any])?["base.cross"] as? Int, 1_700_000_000)
        XCTAssertNotNil((cards["trash"] as? [String: Any])?["hold:cross"])
        XCTAssertEqual(local["schemaVersion"] as? Int, 1)

        let read = Configuration.resolve(arguments: ["--config", path])
        XCTAssertEqual(read.diagnostics, [])
        XCTAssertEqual(read.configuration.editedAt, edited.editedAt)
        XCTAssertEqual(read.configuration.trash, edited.trash)
    }
    func testAStoreWithoutCardsNeverWritesLocalJSON() throws {
        let dir = try ConfigFixture.directory()
        try commit(.builtIn, dir.appendingPathComponent("config.json").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("local.json").path))
    }
    func testAnOldFileWithCardsIsReadAndMovedOnTheNextWrite() throws {
        let dir = try ConfigFixture.directory(), url = dir.appendingPathComponent("config.json")
        try Data(#"{"schemaVersion":1,"editedAt":{"base.cross":42}}"#.utf8).write(to: url)
        let read = Configuration.resolve(arguments: ["--config", url.path])
        XCTAssertEqual(read.diagnostics, [])
        XCTAssertEqual(read.configuration.editedAt["base.cross"], 42)
        try commit(read.configuration, url.path)
        XCTAssertNil(try json(url)["editedAt"])
        XCTAssertEqual(((try json(dir.appendingPathComponent("local.json"))["cards"] as? [String: Any])?["editedAt"] as? [String: Any])?["base.cross"] as? Int, 42)
        XCTAssertEqual(Configuration.resolve(arguments: ["--config", url.path]).configuration.editedAt["base.cross"], 42)
    }
    func testABrokenLocalJSONRejectsTheConfiguration() throws {
        let dir = try ConfigFixture.directory(), url = dir.appendingPathComponent("config.json")
        try Data(#"{"schemaVersion":1}"#.utf8).write(to: url)
        try Data(#"{"schemaVersion":1,"handoff":{"edge":"middle"}}"#.utf8).write(to: dir.appendingPathComponent("local.json"))
        XCTAssertFalse(Configuration.resolve(arguments: ["--config", url.path]).diagnostics.isEmpty)
    }
    func testShareableEncodingHasNoLocalKeys() throws {
        let shared = try XCTUnwrap(JSONSerialization.jsonObject(with: edited.encoded(differencesOnly: true, local: false)) as? [String: Any])
        for key in Configuration.localKeys { XCTAssertNil(shared[key], key) }
        let full = try XCTUnwrap(JSONSerialization.jsonObject(with: edited.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertNotNil(full["editedAt"])
    }

    func testOldKeysMapToLocalSectionsAndKeepTheCards() throws {
        let dir = try ConfigFixture.directory()
        try commit(edited, dir.appendingPathComponent("config.json").path)
        let store = LocalStore()
        store.use(directory: dir.path)
        store.set("/Users/me/Memos", forKey: "memoFolder")
        store.set("right", forKey: "handoffEdge")
        store.set("other-mac.local", forKey: "handoffHost")
        store.set("Built-in Microphone", forKey: "micLockFallback")
        let repos = try JSONEncoder().encode([MemoRepository]())
        store.set(repos, forKey: "memoRepositories")
        let local = try json(dir.appendingPathComponent("local.json"))
        XCTAssertEqual((local["memo"] as? [String: Any])?["folder"] as? String, "/Users/me/Memos")
        XCTAssertEqual((local["handoff"] as? [String: Any])?["edge"] as? String, "right")
        XCTAssertEqual((local["microphone"] as? [String: Any])?["fallback"] as? String, "Built-in Microphone")
        XCTAssertNotNil(local["cards"], "the cards section is kept")
        XCTAssertNoThrow(try Configuration.localRoot(Data(contentsOf: dir.appendingPathComponent("local.json"))))

        let again = LocalStore(); again.use(directory: dir.path)
        XCTAssertEqual(again.string(forKey: "memoFolder"), "/Users/me/Memos")
        XCTAssertEqual(again.string(forKey: "handoffEdge"), "right")
        XCTAssertNotNil(again.data(forKey: "memoRepositories"))
        // Nil removes the field.
        again.set(nil, forKey: "handoffHost")
        XCTAssertNil(LocalStore().then { $0.use(directory: dir.path) }.string(forKey: "handoffHost"))
    }
    func testConfiguredKeysReadTheConfigurationAndIgnoreWrites() {
        let store = LocalStore()
        XCTAssertEqual(store.bool(forKey: "micLockEnabled"), Configuration.live.dictation.micLock)
        store.set(!Configuration.live.dictation.micLock, forKey: "micLockEnabled")
        XCTAssertEqual(store.bool(forKey: "micLockEnabled"), Configuration.live.dictation.micLock)
        XCTAssertNil(store.object(forKey: "somethingElse"))
    }
}

private extension LocalStore {
    func then(_ body: (LocalStore) -> Void) -> LocalStore { body(self); return self }
}
