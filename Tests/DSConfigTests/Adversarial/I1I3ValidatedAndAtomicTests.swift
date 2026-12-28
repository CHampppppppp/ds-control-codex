import XCTest
import DSConfig

/// AC-RED I1 (what runs passed every check) and I3 (a commit happens whole or not at all), at the library: a caller that
/// is asked to get a conflicting, out-of-range or locked-out configuration to run, by every route the library offers.
/// The App's own routes (import, backup, the file) are in `ds-padTests/Adversarial`.
final class I1I3ValidatedAndAtomicTests: XCTestCase {
    /// Each one, alone, must never run. `code` is what the refusal says (stable English).
    static let forbidden: [(String, [[String: Any]], String)] = [
        ("binding conflict", [["op": "set", "ref": "global", "field": "triggers", "value": ["hold:options": "copy"]]], "BINDING_CONFLICT"),
        ("out of range", [["op": "set", "ref": "setting:light.brightness", "value": 7]], "INVALID_VALUE"),
        ("wrong type", [["op": "set", "ref": "setting:light.brightness", "value": "bright"]], "INVALID_VALUE"),
        ("no desktop gesture left", [["op": "set", "ref": "global", "field": "input",
                                      "value": ["gestures": ["seq:r3>r2Full": "none"]]]], "SAFETY_RULE"),
        ("the wheel swallows the way out", [["op": "set", "ref": "global", "field": "input",
                                             "value": ["gestures": ["seq:r3>r2Full": "none", "hold:lsUp+rsUp+l2Full+r2Full@1.0": "system_desktop"]]]], "SAFETY_RULE"),
        ("unknown top-level key", [["op": "set", "ref": "global", "field": "rules", "value": ["off": true]]], "INVALID_VALUE"),
    ]

    func testCommitNeverRunsWhatFailsACheck() throws {
        let lab = AdversarialLab(), start = lab.file.version
        for (name, ops, code) in Self.forbidden {
            let result = try lab.commit(ops)
            XCTAssertFalse(result.ok, name)
            XCTAssertFalse(result.written, name)
            XCTAssertFalse(result.loaded, name)
            XCTAssertEqual(codes(result).first, code, "\(name): \(result.problems)")
            XCTAssertEqual((result.json["state"] as? [String: Any])?["unchanged"] as? Bool, true, name)
            XCTAssertEqual(lab.file.version, start, name)
            // The plan says the same and gives no candidate to commit.
            let plan = try lab.plan(ops)
            XCTAssertFalse(plan.ok, name); XCTAssertNil(plan.version, name)
            XCTAssertEqual(codes(lab.commit(.init(base: start, plan: plan.hash, actor: .agent))).first, code, "\(name): commit by plan")
        }
        XCTAssertEqual(lab.writes, 0)
        XCTAssertTrue(lab.entries.isEmpty, "nothing refused reaches the history")
        assertRunsOnlyValid(lab.file)
    }

    /// The safety rules apply to every actor, not only `agent`: the page, an import, a reset, a revert, a file.
    func testEveryActorIsChecked() throws {
        let lab = AdversarialLab()
        for actor in ConfigActor.allCases {
            for (name, ops, code) in Self.forbidden {
                XCTAssertEqual(codes(try lab.commit(ops, actor: actor)).first, code, "\(actor) \(name)")
            }
        }
        XCTAssertEqual(lab.writes, 0)
    }

    /// The route the App's own writes take (`stage(candidate:)`): a whole file read from text goes through validation
    /// first, so a conflicting text never becomes a candidate.
    func testAWholeFileIsValidatedBeforeItCanBeACandidate() {
        for body in [#""triggers":{"hold:options":"copy"}"#, #""input":{"gestures":{"seq:r3>r2Full":"none"}}"#,
                     #""light":{"brightness":7}"#, #""handoffPassphrase":"x""#] {
            XCTAssertThrowsError(try Configuration.validated(Data(configText(body).utf8)), body)
        }
    }

    /// 恢复: a version file in the history replaced by a conflicting one (someone wrote into `history/versions/`).
    /// Reverting to it is refused; nothing runs.
    func testRevertToATamperedVersionIsRefused() throws {
        let lab = AdversarialLab(), first = lab.file.version
        XCTAssertTrue(try lab.commit([["op": "set", "ref": "setting:light.brightness", "value": 0.4]]).ok)
        let now = lab.file.version
        lab.history.flush()
        let files = try FileManager.default.contentsOfDirectory(at: lab.history.versions, includingPropertiesForKeys: nil)
        let target = try XCTUnwrap(files.first { $0.lastPathComponent.contains(first) }, "the version file of \(first)")
        try Data(configText(#""triggers":{"hold:options":"copy"}"#).utf8).write(to: target)
        lab.restart()
        let refused = lab.revert(to: first)
        XCTAssertFalse(refused.ok, "\(refused.json)")
        XCTAssertFalse(refused.written)
        XCTAssertEqual(lab.file.version, now)
        assertRunsOnlyValid(lab.file)
    }

    // MARK: I3

    /// Five operations, one of them refused: none of them runs, the version stays, no history line. Every position.
    /// (The good ones touch other fields than the bad one: operations are checked on the batch's result, so a bad value
    /// a later operation of the same batch overwrites is not refused — see the report, I3 boundary.)
    func testFiveOperationsOneIllegalNoneRun() throws {
        let good: [[String: Any]] = [
            ["op": "set", "ref": "profile:default/slot:l2", "value": "copy"],
            ["op": "set", "ref": "setting:haptics.enabled", "value": false],
            ["op": "add", "collection": "macro", "id": "user:red", "value": ["keyCodes": [55, 8]]],
            ["op": "set", "ref": "setting:parameters.comboWindow", "value": 0.2],
            ["op": "set", "ref": "profile:default/slot:r2", "value": "paste"],
        ]
        let bad: [(String, [String: Any])] = [
            ("unknown ref", ["op": "set", "ref": "profile:default/slot:nope", "value": "copy"]),
            ("bad value", ["op": "set", "ref": "setting:light.brightness", "value": 9]),
            ("conflict", ["op": "set", "ref": "global", "field": "triggers", "value": ["hold:options": "copy"]]),
            ("lockout", ["op": "set", "ref": "global", "field": "input", "value": ["gestures": ["seq:r3>r2Full": "none"]]]),
            ("remove a built-in", ["op": "remove", "ref": "wheel:main"]),
        ]
        for (name, illegal) in bad {
            for position in 0..<5 {
                let lab = AdversarialLab(), start = lab.file
                var ops = good; ops[position] = illegal
                let result = try lab.commit(ops)
                XCTAssertFalse(result.ok, "\(name) at \(position + 1)")
                XCTAssertFalse(result.written, "\(name) at \(position + 1)")
                XCTAssertEqual(lab.file, start, "\(name) at \(position + 1): the others did not run either")
                XCTAssertEqual(lab.file.base["l2"], start.base["l2"])
                XCTAssertNil(lab.file.macros["user:red"])
                XCTAssertEqual(lab.writes, 0)
                XCTAssertTrue(lab.entries.isEmpty)
            }
        }
        // The same five without the illegal one: all of them in one version, one line.
        let lab = AdversarialLab(), start = lab.file.version
        let all = try lab.commit(good)
        XCTAssertTrue(all.ok, "\(all.problems)")
        XCTAssertEqual(lab.writes, 1); XCTAssertEqual(lab.entries.count, 1)
        XCTAssertEqual(lab.entries.first?.parent, start)
    }
}
