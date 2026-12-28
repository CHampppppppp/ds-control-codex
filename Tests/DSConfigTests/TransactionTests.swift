import XCTest
@testable import DSConfig

/// AC-CORE acceptance: the five operations, plan and commit, versions, operation ids, references, history.
final class TransactionTests: XCTestCase {
    var folder: URL!
    var history: ConfigHistory!
    var transaction: ConfigTransaction!
    /// What a commit wrote, standing in for `config.json`.
    var file: Configuration = .shipped
    var writes = 0

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ac-core-\(UUID().uuidString)", isDirectory: true)
        history = ConfigHistory(directory: folder.appendingPathComponent("history"))
        transaction = ConfigTransaction(history: history)
        file = .shipped; writes = 0
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func op(_ json: [String: Any]) throws -> ConfigOp { try ConfigOp(json: json) }
    @discardableResult
    func commit(_ ops: [[String: Any]], base: String? = nil, opId: String? = nil, actor: ConfigActor = .agent) throws -> ConfigCommitResult {
        let request = ConfigCommitRequest(base: base ?? file.version, ops: try ops.map(op), opId: opId, actor: actor)
        return transaction.commit(request, current: file) { [self] candidate in file = candidate; writes += 1; return true }
    }
    func codes(_ result: ConfigCommitResult) -> [String] { result.problems.map(\.code.rawValue) }

    // MARK: The five operations

    func testSet() throws {
        let ok = try commit([["op": "set", "ref": "profile:default/slot:l2", "value": "copy"]])
        XCTAssertTrue(ok.ok, "\(ok.problems)")
        XCTAssertEqual(file.base["l2"], .copy)
        XCTAssertEqual(ok.diff.map { $0.path.joined(separator: "/") }, ["base/l2"])
        let bad = try commit([["op": "set", "ref": "profile:default/slot:l2", "value": "no_such_action"]])
        XCTAssertEqual(codes(bad), ["INVALID_VALUE"])
        XCTAssertFalse(bad.written)
        XCTAssertEqual(bad.json["state"] as? [String: AnyHashable], ["unchanged": true, "version": file.version])
    }

    func testUnsetGoesBackToTheDefault() throws {
        let start = file.version
        XCTAssertTrue(try commit([["op": "set", "ref": "setting:parameters.comboWindow", "value": 0.2]]).ok)
        XCTAssertNotEqual(file.version, start)
        XCTAssertTrue(try commit([["op": "unset", "ref": "setting:parameters.comboWindow"]]).ok)
        XCTAssertEqual(file.parameters.numbers["comboWindow"], Configuration.builtIn.parameters.numbers["comboWindow"])
        XCTAssertEqual(codes(try commit([["op": "unset", "ref": "global"]])), ["UNSUPPORTED_OP"])
    }

    func testAdd() throws {
        let add: [String: Any] = ["op": "add", "collection": "macro", "id": "user:copy", "value": ["keyCodes": [55, 8]]]
        XCTAssertTrue(try commit([add]).ok)
        XCTAssertNotNil(file.macros["user:copy"])
        XCTAssertEqual(codes(try commit([add])), ["ALREADY_EXISTS"])
        XCTAssertEqual(codes(try commit([["op": "add", "collection": "shelf", "id": "x"]])), ["INVALID_OP"])
    }

    func testRemove() throws {
        XCTAssertTrue(try commit([["op": "add", "collection": "macro", "id": "user:copy", "value": ["keyCodes": [55, 8]]]]).ok)
        XCTAssertTrue(try commit([["op": "remove", "ref": "macro:user:copy"]]).ok)
        XCTAssertNil(file.macros["user:copy"])
        XCTAssertEqual(codes(try commit([["op": "remove", "ref": "macro:dictation_toggle"]])), ["BUILTIN_NOT_REMOVABLE"])
        XCTAssertEqual(codes(try commit([["op": "remove", "ref": "wheel:main"]])), ["BUILTIN_NOT_REMOVABLE"])
        // A combo the defaults give is switched off, not dropped (it would come back).
        XCTAssertTrue(try commit([["op": "remove", "ref": "combo:default/double:r1"]]).ok)
        XCTAssertEqual(file.triggers[Bindings.Trigger("double:r1")!].map { $0 == .none } ?? true, true)
    }

    func testRename() throws {
        XCTAssertTrue(try commit([
            ["op": "add", "collection": "macro", "id": "user:copy", "value": ["keyCodes": [55, 8]]],
            ["op": "set", "ref": "profile:default/slot:l2", "value": "user:copy"],
        ]).ok)
        let renamed = try commit([["op": "rename", "ref": "macro:user:copy", "newId": "user:copy2"]])
        XCTAssertTrue(renamed.ok, "\(renamed.problems)")
        XCTAssertNil(file.macros["user:copy"]); XCTAssertNotNil(file.macros["user:copy2"])
        XCTAssertEqual(file.base["l2"]?.rawValue, "user:copy2", "the binding follows the macro")
        XCTAssertEqual(codes(try commit([["op": "rename", "ref": "wheel:main", "newId": "other"]])), ["WHEEL_RENAME"])
        XCTAssertEqual(codes(try commit([["op": "rename", "ref": "macro:dictation_toggle", "newId": "user:x"]])), ["BUILTIN_NOT_REMOVABLE"])
    }

    func testBadOperationsAndReferences() throws {
        XCTAssertThrowsError(try op(["op": "move", "ref": "global"])) { XCTAssertEqual(($0 as? ConfigProblem)?.code, .invalidOp) }
        XCTAssertThrowsError(try op(["op": "set", "ref": "global", "field": "x"])) { XCTAssertEqual(($0 as? ConfigProblem)?.code, .invalidOp) }
        XCTAssertThrowsError(try op(["op": "set", "ref": "slot", "value": 1])) { XCTAssertEqual(($0 as? ConfigProblem)?.code, .invalidRef) }
        XCTAssertEqual(codes(try commit([["op": "set", "ref": "asset:a.wav", "value": 1]])), ["READ_ONLY"])
        XCTAssertEqual(codes(try commit([["op": "set", "ref": "setting:trash", "value": [:]]])), ["UNKNOWN_REF"])
    }

    /// An unknown name is refused with the names that exist.
    func testUnknownReferenceListsWhatExists() throws {
        let result = try commit([["op": "set", "ref": "macro:user:nope", "field": "keyCodes", "value": [1]]])
        XCTAssertEqual(codes(result), ["UNKNOWN_REF"])
        let available = try XCTUnwrap(result.problems.first?.available)
        XCTAssertTrue(available.contains("dictation_toggle"))
        XCTAssertEqual(available, available.sorted())
        let slot = try commit([["op": "set", "ref": "profile:default/slot:nope", "value": "copy"]])
        XCTAssertTrue(slot.problems.first?.available?.contains("l2") == true)
        let profile = try commit([["op": "set", "ref": "profile:com.example.none/slot:l2", "value": "copy"]])
        XCTAssertTrue(profile.problems.first?.available?.contains("default") == true)
    }

    // MARK: Batches, versions, operation ids

    func testABatchThatFailsMidwayChangesNothing() throws {
        let start = file.version
        let result = try commit([
            ["op": "set", "ref": "profile:default/slot:l2", "value": "copy"],
            ["op": "remove", "ref": "macro:dictation_toggle"],
            ["op": "set", "ref": "profile:default/slot:r2", "value": "copy"],
        ])
        XCTAssertFalse(result.ok); XCTAssertFalse(result.written)
        XCTAssertEqual(file.version, start); XCTAssertEqual(writes, 0)
        XCTAssertTrue(history.all.isEmpty)
    }

    func testStaleBaseIsRefused() throws {
        let old = file.version
        XCTAssertTrue(try commit([["op": "set", "ref": "profile:default/slot:l2", "value": "copy"]]).ok)
        let stale = try commit([["op": "set", "ref": "profile:default/slot:r2", "value": "copy"]], base: old)
        XCTAssertEqual(codes(stale), ["STALE"])
        XCTAssertEqual(stale.problems.first?.rule, "transaction.base")
        // reason and next come from the dictionary.
        XCTAssertEqual(stale.problems.first?.reason, L10n.of("app.configTransaction", "stale.error"))
        XCTAssertFalse(stale.problems.first!.reason.hasPrefix("app."), stale.problems.first!.reason)
        XCTAssertFalse(stale.problems.first!.next.hasPrefix("app."), stale.problems.first!.next)
        for code in ConfigProblem.Code.allCases {
            let problem = ConfigProblem(code, rule: "test", ref: "macro:x")
            XCTAssertFalse(problem.reason.hasPrefix("app.") || problem.next.hasPrefix("app."), code.rawValue)
        }
        XCTAssertEqual(writes, 1)
        let plan = transaction.plan(file, base: old, ops: [])
        XCTAssertEqual(plan.problems.map(\.code), [.stale])
    }

    func testOperationIds() throws {
        let set: [String: Any] = ["op": "set", "ref": "profile:default/slot:l2", "value": "copy"]
        let first = try commit([set], opId: "op-1")
        XCTAssertTrue(first.ok); XCTAssertFalse(first.duplicate)
        // The same id and content again (a retry, against the old base): the commit that was made.
        let again = try commit([set], base: first.before, opId: "op-1")
        XCTAssertTrue(again.ok); XCTAssertTrue(again.duplicate)
        XCTAssertEqual(again.version, first.version); XCTAssertEqual(again.seq, first.seq)
        XCTAssertEqual(writes, 1)
        // The same id, other content.
        let other = try commit([["op": "set", "ref": "profile:default/slot:l2", "value": "paste"]], base: first.before, opId: "op-1")
        XCTAssertEqual(codes(other), ["OP_ID_CONFLICT"])
        // Operation ids survive a restart: they are read back from the ledger.
        history.flush()
        let reopened = ConfigTransaction(history: ConfigHistory(directory: history.directory))
        XCTAssertEqual(reopened.duplicate("op-1")?.after, first.version)
    }

    func testPlanWritesNothingAndCommitsByHash() throws {
        let start = file.version
        let plan = transaction.plan(file, base: start, ops: [try op(["op": "set", "ref": "profile:default/slot:l2", "value": "copy"])])
        XCTAssertTrue(plan.ok); XCTAssertNotEqual(plan.version, start)
        XCTAssertEqual(plan.diff.count, 1); XCTAssertEqual(writes, 0); XCTAssertEqual(file.version, start)
        let result = transaction.commit(.init(base: start, plan: plan.hash, opId: "p", actor: .agent), current: file) { [self] in file = $0; return true }
        XCTAssertTrue(result.ok); XCTAssertEqual(result.version, plan.version)
        let missing = transaction.commit(.init(base: file.version, plan: String(repeating: "0", count: 64), actor: .agent), current: file) { _ in true }
        XCTAssertEqual(codes(missing), ["PLAN_NOT_FOUND"])
    }

    /// A version is the hash of the canonical form: the same in every process. Swift seeds dictionary order per
    /// process, so these fixed values only hold if nothing depends on that order.
    func testHashesAreStableAcrossProcesses() throws {
        XCTAssertEqual(CanonicalJSON.encode(["b": 1, "a": [true, 1.5, "x\n", 2.0, NSNull()], "é": ["z": 0, "Z": -3]] as [String: Any]),
                       #"{"a":[true,1.5,"x\n",2,null],"b":1,"é":{"Z":-3,"z":0}}"#)
        XCTAssertEqual(CanonicalJSON.hash(["b": 1, "a": [true, 1.5, "x\n", 2.0, NSNull()], "é": ["z": 0, "Z": -3]] as [String: Any]),
                       CanonicalJSON.sha256(#"{"a":[true,1.5,"x\n",2,null],"b":1,"é":{"Z":-3,"z":0}}"#))
        XCTAssertEqual(CanonicalJSON.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // The same configuration written with keys in another order has the same version.
        let a = try Configuration.validated(Data(#"{"schemaVersion":1,"base":{"l2":"copy","r2":"paste"},"parameters":{"comboWindow":0.2}}"#.utf8))
        let b = try Configuration.validated(Data(#"{"parameters":{"comboWindow":0.2},"base":{"r2":"paste","l2":"copy"},"schemaVersion":1}"#.utf8))
        XCTAssertEqual(a.version, b.version)
        XCTAssertNotEqual(a.version, Configuration.shipped.version)
    }

    /// A local card (trash, edit time) never changes the version.
    func testLocalCardsAreNotPartOfTheVersion() throws {
        var carded = file
        carded.editedAt["base.l2"] = 1_700_000_000
        XCTAssertEqual(carded.version, file.version)
    }

    // MARK: History

    func testRevertAddsACommitAndRemovesNone() throws {
        let start = file.version
        XCTAssertTrue(try commit([["op": "set", "ref": "profile:default/slot:l2", "value": "copy"]]).ok)
        XCTAssertTrue(try commit([["op": "set", "ref": "profile:default/slot:r2", "value": "copy"]]).ok)
        history.flush()
        let before = history.all
        XCTAssertEqual(before.count, 2)
        guard case .ready(let staged) = transaction.revert(to: start, current: file) else { return XCTFail("revert refused") }
        file = staged.candidate
        let result = transaction.record(staged)
        history.flush()
        XCTAssertEqual(result.version, start)
        let after = ConfigHistory(directory: history.directory).all
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(Array(after.prefix(2)), before, "earlier lines stay as they were")
        XCTAssertEqual(after.last?.actor, "revert"); XCTAssertEqual(after.last?.after, start)
        guard case .finished(let missing) = transaction.revert(to: String(repeating: "a", count: 64), current: file) else { return XCTFail() }
        XCTAssertEqual(codes(missing), ["VERSION_NOT_FOUND"])
        XCTAssertNil(history.lastError)
    }

    func testANoOpCommitWritesNoLine() throws {
        let result = try commit([["op": "set", "ref": "profile:default/slot:l2", "value": file.base["l2"]!.rawValue]])
        XCTAssertTrue(result.ok); XCTAssertTrue(result.unchanged)
        history.flush()
        XCTAssertTrue(history.all.isEmpty)
    }

    /// Nothing of `local.json` and no passphrase in the history: the lines and the version files.
    func testHistoryHoldsNoLocalContentAndNoSecret() throws {
        var carded = try Configuration.validated(Data(#"{"schemaVersion":1,"editedAt":{"base.l2":1700000000},"trash":{"double:r1":{"action":"memo_record"}}}"#.utf8))
        XCTAssertFalse(carded.editedAt.isEmpty); XCTAssertFalse(carded.trash.isEmpty)
        file = carded
        let result = try commit([["op": "set", "ref": "profile:default/slot:l2", "value": "copy"]])
        XCTAssertTrue(result.ok, "\(result.problems)")
        XCTAssertEqual(file.editedAt, carded.editedAt, "the cards are carried, not committed")
        history.flush()
        var text = try String(contentsOf: history.ledger, encoding: .utf8)
        for name in try FileManager.default.contentsOfDirectory(atPath: history.versions.path) {
            text += try String(contentsOf: history.versions.appendingPathComponent(name), encoding: .utf8)
        }
        for forbidden in ["editedAt", "trash", "1700000000", "memo", "microphone", "handoff", "assphrase"] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
        let line = try XCTUnwrap(history.all.first)
        XCTAssertEqual(line.actor, "agent")
        XCTAssertEqual(line.ruleVersion, (SafetyRules.all.map(\.name) + WarningRules.all.map(\.name)).joined(separator: ","))
    }

    /// A big value is a pointer in the ledger line; the version file has it.
    func testLedgerLinesStaySmall() throws {
        let big = ["text": String(repeating: "a", count: ConfigHistory.inlineLimit)]
        let short = ConfigHistory.small([["op": "set", "ref": "global", "field": "haptics", "value": big]], after: "v")
        XCTAssertEqual(short.first?["value"] as? [String: String], ["$version": "v"])
        let tiny = ConfigHistory.small([["op": "set", "ref": "global", "field": "x", "value": 1]], after: "v")
        XCTAssertEqual(tiny.first?["value"] as? Int, 1)
    }

    // MARK: App writes

    /// The page's whole-configuration write is recorded as top-level operations; replaying them gives the same version.
    func testAnAppWriteIsRecordedAsOperationsThatReplay() throws {
        let candidate = try Configuration.validated(Data(#"{"schemaVersion":1,"base":{"l2":"copy"},"apps":{"com.example.a":{"base":{"r2":"paste"}}}}"#.utf8))
        guard case .ready(let staged) = transaction.stage(candidate, current: file, actor: .ui) else { return XCTFail() }
        let ops = try staged.ops.map(op)
        XCTAssertEqual(try ConfigTransaction.run(ops, on: file).version, candidate.version)
        XCTAssertTrue(ops.allSatisfy { if case .set(.global, _, _) = $0 { return true }; if case .unset(.global, _) = $0 { return true }; return false })
        let result = transaction.record(staged)
        XCTAssertEqual(result.version, candidate.version)
        history.flush()
        XCTAssertEqual(history.all.last?.actor, "ui")
    }

    func testReferencesRoundTrip() throws {
        for text in ["global", "profile:default", "profile:com.x.y/slot:l2", "profile:default/macro-slot:cross", "macro:user:a b",
                     "combo:default/double:r1", "wheel:main", "wheel:main/item:up", "gesture:double:r1", "block:light",
                     "setting:light.brightness", "setting:light/apps/com.x.y", "asset:sounds/a.wav"] {
            XCTAssertEqual(try ConfigRef.parse(text).description, text)
        }
        // No aliases (BuildArena I6): `profile:global` is a Profile named global, which resolving refuses with a hint.
        XCTAssertEqual(try ConfigRef.parse("profile:global"), .profile("global"))
        XCTAssertThrowsError(try ConfigRef.parse("profile:global").path(in: .shipped))
        for bad in ["", "nope", "profile:", "profile:x/thing:y", "combo:default", "setting:a..b"] {
            XCTAssertThrowsError(try ConfigRef.parse(bad), bad)
        }
    }
}
