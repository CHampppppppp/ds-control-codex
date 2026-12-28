import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// AC-SAFE × AC-CLI × AC-TEXT: the engine with the real store as its host — `dsctl` status reads the store's own
/// status (warnings, an outside edit that was not loaded) and a write goes through the store's commit as the Agent.
final class ToolStoreHostTests: XCTestCase {
    private var dir: URL!, history: ConfigHistory!, store: ConfigurationStore!, rig: ConnectionRig!
    private var handler: ToolCommandHandler!

    override func setUpWithError() throws {
        dir = try ConfigFixture.directory()
        history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        let files = ConfigFixture.files
        store = ConfigurationStore(current: .shipped, path: dir.appendingPathComponent("config.json").path, source: "builtIn",
                                   files: files, transaction: ConfigTransaction(history: history))
        rig = ConnectionRig(configuration: store.current)
        Desk.control.coordinator.useConfiguration { [unowned self] in store.current }; rig.connect()
        handler = ToolCommandHandler(host: StoreToolHost(store: store, runtime: rig.runtime))
        handler.cue = { _ in }
    }
    override func tearDownWithError() throws { rig.close(); try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    private func dsctl(_ line: String) -> CLIReply {
        var reply: CLIReply?
        handler.handle(CLIRequest(words: line.split(separator: " ").map(String.init), agent: "Test")) { reply = $0 }
        let deadline = Date().addingTimeInterval(5)
        while reply == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return reply ?? CLIReply(code: "NO_REPLY", lines: [])
    }
    private func apply(_ body: String) throws {
        let done = expectation(description: "apply"); var result: Result<Configuration, Error>!
        store.apply(try ConfigFixture.value(body).encoded(), expectedRevision: store.revision, runtime: rig.runtime) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        _ = try result.get()
    }

    func testStatusHasTheWarningsAndAnOutsideEditThatWasNotLoaded() throws {
        try apply(#""macros":{"user:copy":{"keyCodes":[55,8]}}"#)
        XCTAssertFalse(dsctl("").text.contains("outside DS Control"), "no outside edit yet")
        try Data(#"{"schemaVersion":1,"slashText":7}"#.utf8).write(to: dir.appendingPathComponent("config.json"))
        let read = expectation(description: "reload")
        store.reloadFromFile(runtime: rig.runtime) { XCTAssertEqual($0, .rejected); read.fulfill() }
        wait(for: [read], timeout: 5)

        let status = dsctl("")
        XCTAssertEqual(status.code, "OK")
        XCTAssertTrue(status.text.contains("1 warning: "), status.text)
        XCTAssertEqual((status.data["warnings"] as? [String])?.count, 1)
        XCTAssertTrue(status.text.contains("An edit of config.json made outside DS Control was not loaded: "), status.text)
        XCTAssertEqual(status.data["outsideEdit"] as? String, store.status().lastExternalChange?.problems.first?.reason)
        XCTAssertEqual(status.version, store.current.version, "what runs is the configuration before the edit")

        // A good edit after it loads, and the line goes.
        var good = store.current; good.haptics.strength = 0.5
        try good.encoded().write(to: dir.appendingPathComponent("config.json"))
        let loaded = expectation(description: "reload good")
        store.reloadFromFile(runtime: rig.runtime) { _ in loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        XCTAssertFalse(dsctl("").text.contains("outside DS Control"))
    }

    /// A write goes through the store as the Agent's, and `undo` takes it back the same way.
    func testAWriteGoesThroughTheStoreAsTheAgent() throws {
        try apply(#""parameters":{"cursorSpeed":2100}"#)
        let before = store.current.version
        let set = dsctl("set haptic-strength 40%")
        XCTAssertEqual(set.code, "OK", set.text)
        XCTAssertEqual(store.current.haptics.strength, 0.4, accuracy: 0.0001)
        XCTAssertEqual(store.current.parameters.numbers["cursorSpeed"], 2100, "only what was named")
        XCTAssertEqual(set.version, store.current.version)
        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["ui", "agent"])
        XCTAssertEqual(history.all.last?.parent, before)
        let name = try XCTUnwrap(set.data["version"] as? String)
        let back = dsctl("undo " + name)
        XCTAssertEqual(back.code, "OK", back.text)
        XCTAssertEqual(store.current.version, before)
        history.flush()
        XCTAssertEqual(history.all.map(\.actor), ["ui", "agent", "agent"])
        XCTAssertEqual(dsctl("undo " + name).code, "UNCHANGED", "taken back already")
    }

    /// What only the user may change is refused before the store, by name and by what the change would touch.
    func testWhatOnlyTheUserChangesNeverReachesTheStore() throws {
        let now = store.current
        history.flush(); let lines = history.all.count
        XCTAssertEqual(dsctl("set agent-permissions open").code, "HUMAN_ONLY")
        handler.humanOnly = ["base"]
        let bind = dsctl("bind l2 keys cmd+c --replace")
        XCTAssertEqual(bind.code, "HUMAN_ONLY", bind.text)
        XCTAssertEqual(store.current, now, "refused before the store")
        history.flush(); XCTAssertEqual(history.all.count, lines)
        // A change that leaves the human-only block alone still goes through.
        XCTAssertEqual(dsctl("set haptic-strength 40%").code, "OK")
    }
}
