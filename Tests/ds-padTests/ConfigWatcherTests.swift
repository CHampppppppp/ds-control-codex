import XCTest
@testable import DSTesting
@testable import ds_pad
import DSConfig

/// The watcher on this system's own file events. Tests of the rest are in DSRuntimeTests.
final class ConfigWatcherTests: XCTestCase {
    /// The real file system: an editor's write reaches the watcher.
    func testAWriteToTheFileIsSeen() throws {
        let dir = try ConfigFixture.directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config.json")
        try Data("{}".utf8).write(to: file)
        let seen = expectation(description: "seen"); seen.assertForOverFulfill = false
        let watcher = ConfigWatcher(path: file.path, environment: .init(
            reload: { done in seen.fulfill(); done(.unchanged) }, fileHash: { nil }, emit: { _ in },
            after: { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }, log: { _ in }))
        let saved = AssetHashes.shared; defer { AssetHashes.shared = saved }
        watcher.start(); defer { watcher.stop() }
        try Data(#"{"schemaVersion":1}"#.utf8).write(to: file, options: .atomic)
        wait(for: [seen], timeout: 5)
    }
}
