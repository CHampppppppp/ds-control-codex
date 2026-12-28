import DSBase
import DSConfig
import Foundation
import XCTest
@testable import DSRuntime

/// `config.json` and `local.json` on this system's own files (XP-202 step b). The faults and the races are tested in
/// ds-padTests (macOS), where the system calls can be replaced.
final class ConfigurationFilesTests: XCTestCase {
    private var folder = ""
    private var files = ConfigurationFileSystem()
    override func setUpWithError() throws {
        folder = Paths.standardized(Paths.currentFolder) + "/.build-config-" + UUID().uuidString + "/配置 a"
        #if !os(Windows)
        files.directoryRoot = Paths.currentFolder
        #endif
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: Paths.parent(folder)) }
    private func bright(_ value: Double) throws -> Configuration {
        try Configuration.validated(Data(#"{"schemaVersion":1,"light":{"brightness":\#(value)}}"#.utf8))
    }
    private var path: String { folder + "/config.json" }

    func testAConfigurationIsWrittenWithABackupAndReadBack() throws {
        let store = ConfigurationStore(current: .shipped, path: path, files: files)
        let first = try bright(0.5)
        try store.prepare(first, over: .shipped, actor: .ui).prepared.commit()
        XCTAssertTrue(Files.isPrivate(path))
        let written = try Data(contentsOf: URL(fileURLWithPath: path))
        let second = try bright(0.25)
        try store.prepare(second, over: first, actor: .ui).prepared.commit()
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path + ".bak")), written)
        let read = try ConfigurationStore.Prepared(path: path, candidate: nil, reset: false, files: files, readOnly: true)
        XCTAssertEqual(read.candidate.light.brightness, 0.25)
        XCTAssertEqual(read.source, "file")
    }
    func testWithoutAFolderTheShippedConfigurationIsReadAndNothingIsMade() throws {
        let read = try ConfigurationStore.Prepared(path: path, candidate: nil, reset: false, files: files, readOnly: true)
        XCTAssertEqual(read.candidate.version, Configuration.shipped.version)
        XCTAssertEqual(read.source, "builtIn")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder))
    }
    func testAFileChangedSincePreparationIsNotWrittenOver() throws {
        let store = ConfigurationStore(current: .shipped, path: path, files: files)
        let next = try bright(0.5)
        let pending = try store.prepare(next, over: .shipped, actor: .ui)
        try Files.writePrivate(Data("{}".utf8), to: path)
        XCTAssertThrowsError(try pending.prepared.commit()) { XCTAssertEqual($0 as? ConfigurationStore.Failure, .io) }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("{}".utf8))
    }
    func testThisComputersSettingsAreKeptBesideIt() throws {
        let store = LocalStore(); store.use(directory: folder, files: files)
        store.set("handoff", "edge", "left")
        let again = LocalStore(); again.use(directory: folder, files: files)
        XCTAssertEqual(again.string(forKey: "handoffEdge"), "left")
        again.set("handoff", "edge", nil)
        XCTAssertNil(store.string(forKey: "handoffEdge"), "a file changed by another is read again")
    }

    func testAChangeMadeOutsideIsSeenOnceAndNothingAfterStopping() throws {
        try Files.makePrivateFolder(folder)
        let source = PolledFileSource(path: path, interval: 0.01)
        var seen = 0
        let made = expectation(description: "made"), removed = expectation(description: "removed")
        source.start { seen += 1; if seen == 1 { made.fulfill() } else if seen == 2 { removed.fulfill() } }
        try Files.writePrivate(Data("{}".utf8), to: path)
        wait(for: [made], timeout: 5)
        XCTAssertTrue(Files.remove(path))
        wait(for: [removed], timeout: 5)
        source.stop()
        try Files.writePrivate(Data("{}".utf8), to: path)
        let later = expectation(description: "later"); AppEngine.loop.schedule(after: 0.1) { later.fulfill() }
        wait(for: [later], timeout: 5)
        XCTAssertEqual(seen, 2)
    }
    func testTheLogKeepsItsNewestFilesAndStaysPrivate() throws {
        let store = try AppLogStore(root: URL(fileURLWithPath: folder), limit: 16, copies: 2)
        for index in 0..<6 { store.append(line: "line \(index)") }   // seven bytes each
        XCTAssertFalse(store.paused)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder)), ["runtime.log", "runtime.log.1"])
        let kept = try ["runtime.log.1", "runtime.log"].map { try String(decoding: Files.contents(of: folder + "/" + $0, most: 16), as: UTF8.self) }.joined()
        XCTAssertTrue("line 0\nline 1\nline 2\nline 3\nline 4\nline 5\n".hasSuffix(kept), kept)
        XCTAssertTrue(Files.isPrivate(folder + "/runtime.log"))
    }
}
