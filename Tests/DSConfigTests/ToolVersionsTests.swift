import XCTest
@testable import DSConfig

/// AC-POLISH: versions are named by when they were made, and a content the history has not seen gets a line first.
final class ToolVersionsTests: XCTestCase {
    var folder: URL!
    var history: ConfigHistory!
    var transaction: ConfigTransaction!
    var file: Configuration = .shipped

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ac-polish-\(UUID().uuidString)", isDirectory: true)
        history = ConfigHistory(directory: folder.appendingPathComponent("history"))
        transaction = ConfigTransaction(history: history)
        file = .shipped
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    func commit(_ ops: [[String: Any]], opId: String? = nil) throws -> ConfigCommitResult {
        let request = ConfigCommitRequest(base: file.version, ops: try ops.map { try ConfigOp(json: $0) }, opId: opId, actor: .agent)
        return transaction.commit(request, current: file) { [self] candidate in file = candidate; return true }
    }

    // MARK: Versions

    func testVersionsAreNamedByWhenTheyWereMade() throws {
        let v0 = file.version
        XCTAssertEqual(ToolVersions(history: history, current: v0).currentName, "original", "before the first line")
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        transaction.now = { clock }
        try commit([["op": "set", "ref": "setting:light.brightness", "value": 0.4]])
        let first = file.version
        clock += 75
        try commit([["op": "set", "ref": "setting:light.brightness", "value": 0.5]])
        let second = file.version
        try commit([["op": "set", "ref": "setting:light.brightness", "value": 0.6]])   // the same second
        let names = ToolVersions(history: history, current: file.version)
        let firstName = try XCTUnwrap(names.name(first)), secondName = try XCTUnwrap(names.name(second))
        XCTAssertEqual(firstName, ToolVersions.name(time: history.all[0].time))
        XCTAssertTrue(firstName.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$"#, options: .regularExpression) != nil, firstName)
        XCTAssertEqual(names.currentName, secondName + ".2", "two in one second: single unquoted token")
        XCTAssertEqual(CLISpell.quoted(names.currentName), names.currentName, "never needs shell quotes")
        XCTAssertEqual(names.hash(firstName), first)
        XCTAssertEqual(names.hash(firstName.replacingOccurrences(of: "T", with: " ")), first, "legacy space input still resolves")
        XCTAssertEqual(names.hash(String(firstName.suffix(8))), first, "the time alone, when only one matches")
        XCTAssertEqual(names.hash(String(firstName.suffix(8).prefix(5))), first, "without the seconds")
        XCTAssertEqual(names.hash(String(secondName.suffix(8))), second, "the name as shown is the first of that second")
        XCTAssertEqual(names.hash(String((secondName + ".2").suffix(10))), file.version, "and with its .2 mark the second")
        XCTAssertEqual(names.hash(String(secondName.suffix(8)) + " (2)"), file.version, "legacy ' (2)' mark also resolves")
        XCTAssertNil(names.hash(String(secondName.suffix(8).prefix(5))), "the minute both were made in: not a guess")
        XCTAssertNil(names.line(String(secondName.suffix(8).prefix(5))))
        XCTAssertEqual(names.line(firstName), history.all[0].seq)
        XCTAssertNil(names.line("original"), "no line made it")
        XCTAssertEqual(names.hash("original"), v0)
        XCTAssertEqual(names.hash("current"), file.version)
        XCTAssertEqual(names.hash(first), first, "a full hash still works")
        XCTAssertNil(names.hash("yesterday"))
    }

    func testAnUnrecordedContentIsRecordedFirst() throws {
        try commit([["op": "set", "ref": "setting:light.brightness", "value": 0.4]])
        var outside = file
        outside.base["l2"] = .copy
        XCTAssertEqual(ToolVersions(history: history, current: outside.version).currentName, ToolVersions.unrecorded)
        XCTAssertTrue(transaction.observe(outside))
        XCTAssertFalse(transaction.observe(outside), "once")
        XCTAssertNotEqual(ToolVersions(history: history, current: outside.version).currentName, ToolVersions.unrecorded)
        let line = history.all.last!
        XCTAssertEqual(line.actor, "file")
        XCTAssertEqual(line.ops.compactMap { $0["field"] as? String }, ["base.l2"], "the one value that changed")
    }
}
