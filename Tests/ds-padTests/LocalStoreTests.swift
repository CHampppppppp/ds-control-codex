import XCTest
@testable import DSTesting
@testable import ds_pad

/// CFG-CORE · Local: this Mac's own items go to `local.json`, never into the shareable `config.json`.
final class LocalStoreTests: XCTestCase {
    func testThePassphraseOnlyEverGoesToTheSecretsStore() throws {
        let dir = try ConfigFixture.directory()
        let suite = "cfg-core-test-\(UUID().uuidString)", secrets = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { secrets.removePersistentDomain(forName: suite) }
        let store = LocalStore(secrets: secrets)
        store.use(directory: dir.path)
        store.set("host", forKey: "handoffHost")
        store.set("not-a-real-passphrase", forKey: "handoffPassphrase")
        XCTAssertEqual(secrets.string(forKey: "handoffPassphrase"), "not-a-real-passphrase")
        XCTAssertEqual(store.string(forKey: "handoffPassphrase"), "not-a-real-passphrase")
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
            let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.contains("not-a-real-passphrase"), file)
        }
    }
}
