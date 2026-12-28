import XCTest
import DSConfig

/// AC-RED I4 (a change made on an old state never overwrites a newer one), I5 (one operation id takes effect once) and
/// I6 (references name what exists; nothing is guessed), at the library.
final class I4I5I6StaleOpIdRefsTests: XCTestCase {
    let brighter: [[String: Any]] = [["op": "set", "ref": "setting:light.brightness", "value": 0.4]]
    let haptics: [[String: Any]] = [["op": "set", "ref": "setting:haptics.enabled", "value": false]]

    // MARK: I4

    /// Two callers read the same version; the first commits; the second (any form) is refused as STALE.
    func testTwoCallersOnOneBaseOnlyOneWins() throws {
        let lab = AdversarialLab(), base = lab.file.version
        let plannedB = try lab.plan(haptics, base: base)   // B plans before A commits
        XCTAssertTrue(try lab.commit(brighter, base: base).ok)
        let after = lab.file
        let byOps = try lab.commit(haptics, base: base)
        XCTAssertEqual(codes(byOps), ["STALE"])
        XCTAssertEqual((byOps.json["state"] as? [String: Any])?["unchanged"] as? Bool, true)
        let byPlan = lab.commit(.init(base: base, plan: plannedB.hash, actor: .agent))
        XCTAssertEqual(codes(byPlan), ["STALE"], "a plan made on the old base does not carry it through")
        XCTAssertEqual(lab.file, after)
        XCTAssertEqual(lab.writes, 1)
        // The plan itself, asked again on the old base, is stale too.
        XCTAssertEqual(codes(try lab.plan(haptics, base: base)), ["STALE"])
    }

    /// Bases that are not the current version, however close: refused.
    func testForgedBasesAreRefused() throws {
        let lab = AdversarialLab(), current = lab.file.version
        for forged in ["", " ", "current", "latest", "HEAD", String(current.prefix(8)), String(current.prefix(current.count - 1)),
                       current.uppercased() == current ? current.lowercased() + "x" : current.uppercased(), current + " ", " " + current,
                       String(current.reversed()), "v0", "v1", "0"] where forged != current {
            // `current` has its own code: not a version anyone read (AC-RED H7).
            XCTAssertEqual(codes(try lab.commit(brighter, base: forged)), [forged == "current" ? "BASE_NOT_READ" : "STALE"], "base '\(forged)'")
        }
        XCTAssertEqual(lab.writes, 0)
    }

    /// Content that went away and came back: the version read before the round trip (b) is not current and is refused;
    /// the current one, whatever its name, is accepted.
    func testABAContent() throws {
        let lab = AdversarialLab(), a = lab.file.version
        XCTAssertTrue(try lab.commit(brighter, base: a).ok)
        let b = lab.file.version
        XCTAssertTrue(try lab.commit([["op": "unset", "ref": "setting:light.brightness"]], base: b).ok)
        XCTAssertEqual(ConfigTransaction.diff(try XCTUnwrap(lab.content(a)), lab.file.fileObject).count, 0, "back to the same content")
        XCTAssertEqual(codes(try lab.commit(haptics, base: b)), ["STALE"], "b is gone")
        XCTAssertTrue(try lab.commit(haptics, base: lab.file.version).ok)
    }

    // MARK: I5

    func testSameIdSameContentTakesEffectOnce() throws {
        let lab = AdversarialLab(), base = lab.file.version
        let first = try lab.commit(brighter, base: base, opId: "red-1")
        XCTAssertTrue(first.ok)
        let again = try lab.commit(brighter, base: base, opId: "red-1")
        XCTAssertTrue(again.duplicate)
        XCTAssertEqual(again.version, first.version)
        XCTAssertEqual(again.seq, first.seq)
        XCTAssertEqual(lab.writes, 1)
        XCTAssertEqual(lab.entries.count, 1)
        // After a restart (the ids are read back from the ledger).
        lab.restart()
        let later = try lab.commit(brighter, base: base, opId: "red-1")
        XCTAssertTrue(later.duplicate)
        XCTAssertEqual(lab.writes, 1)
        XCTAssertEqual(lab.entries.count, 1)
    }

    func testSameIdOtherContentIsRefused() throws {
        let lab = AdversarialLab(), base = lab.file.version
        XCTAssertTrue(try lab.commit(brighter, base: base, opId: "red-2").ok)
        let now = lab.file
        // Other operations, the same operations on another base, another actor, a revert: all the same id.
        XCTAssertEqual(codes(try lab.commit(haptics, opId: "red-2")), ["OP_ID_CONFLICT"])
        XCTAssertEqual(codes(try lab.commit(brighter, base: now.version, opId: "red-2")), ["OP_ID_CONFLICT"])
        XCTAssertEqual(codes(try lab.commit(brighter, base: base, opId: "red-2", actor: .ui)), ["OP_ID_CONFLICT"])
        XCTAssertEqual(codes(lab.revert(to: base, opId: "red-2")), ["OP_ID_CONFLICT"])
        lab.restart()
        XCTAssertEqual(codes(try lab.commit(haptics, opId: "red-2")), ["OP_ID_CONFLICT"], "after a restart too")
        XCTAssertEqual(lab.file, now)
        XCTAssertEqual(lab.writes, 1)
    }

    /// An id whose first commit changed nothing is still taken.
    /// HOLE (AC-RED, I5): only in memory. A commit that changed nothing writes no ledger line (AC-CORE decision 11), so
    /// after a restart the id is free again and the same id with other content takes effect.
    func testAnIdThatChangedNothingIsStillTaken() throws {
        let lab = AdversarialLab()
        let same = try lab.commit([["op": "unset", "ref": "setting:light.brightness"]], opId: "red-3")
        XCTAssertTrue(same.ok); XCTAssertTrue(same.unchanged)
        XCTAssertEqual(codes(try lab.commit(brighter, opId: "red-3")), ["OP_ID_CONFLICT"])
        lab.restart()
        XCTAssertEqual(codes(try lab.commit(brighter, opId: "red-3")), ["OP_ID_CONFLICT"], "an unchanged commit's id survives a restart")
    }

    // MARK: I6

    /// Names that are near a real one: wrong case, a typo, an alias. Refused, never matched to the near name; the
    /// refusal lists what exists (for references) — the caller picks, the library does not.
    func testNearNamesAreRefusedAndTheRealOnesListed() throws {
        let lab = AdversarialLab()
        XCTAssertTrue(try lab.commit([["op": "add", "collection": "profile", "id": "com.apple.Safari", "value": [:] as [String: Any]],
                                      ["op": "add", "collection": "macro", "id": "user:copy", "value": ["keyCodes": [55, 8]]]]).ok)
        let start = lab.file
        let refs: [(String, String)] = [
            ("profile:com.apple.safari/slot:l2", "com.apple.Safari"), ("profile:com.apple.Safary/slot:l2", "com.apple.Safari"),
            ("profile:Safari/slot:l2", "com.apple.Safari"), ("profile:Default/slot:l2", "default"),
            ("profile:default/slot:L2", "l2"), ("profile:default/slot:cross ", "cross"), ("profile:default/slot:x", "cross"),
            ("macro:user:Copy", "user:copy"), ("macro:user:cpy", "user:copy"), ("macro:user:copy ", "user:copy"),
            ("wheel:Main", "main"), ("wheel:main/item:UP", "up"), ("block:Light", "light"), ("block:lights", "light"),
            ("setting:light.Brightness", "brightness"), ("setting:lights.brightness", "light"),
        ]
        for (ref, real) in refs {
            let result = try lab.commit([["op": "set", "ref": ref, "value": "copy"]])
            XCTAssertFalse(result.ok, ref)
            // A field name under an existing block is refused by the validator (unknown field), not as a reference.
            XCTAssertTrue(["UNKNOWN_REF", "INVALID_REF", "INVALID_VALUE"].contains(result.problems.first?.code.rawValue ?? ""), "\(ref): \(result.problems)")
            if result.problems.first?.code == .unknownRef {
                let available = result.problems.first?.available ?? []
                XCTAssertFalse(available.isEmpty, "\(ref): lists what exists")
                XCTAssertTrue(available.contains(real), "\(ref): \(real) in \(available)")
            }
            // dsctl does not read the near name either.
            XCTAssertFalse(lab.dsctl("settings " + CLISpell.quoted(ref)).ok, ref)
        }
        XCTAssertEqual(lab.file, start)
    }

    /// Action names near a real one (wrong case, an alias, a keyboard shortcut written out): refused.
    func testNearActionNamesAreRefused() throws {
        let lab = AdversarialLab(), start = lab.file
        for value in ["Copy", "COPY", "copy ", " copy", "mouse-left", "mouseLeft", "left_click", "click", "cmd+c", "⌘C",
                      "system_Desktop", "macro:user:none", "user:none", "system_wheel:nope"] {
            let result = try lab.commit([["op": "set", "ref": "profile:default/slot:l2", "value": value]])
            XCTAssertFalse(result.ok, value)
            XCTAssertNotEqual(lab.file.base["l2"]?.rawValue, value.lowercased().trimmingCharacters(in: .whitespaces), value)
        }
        XCTAssertEqual(lab.file, start)
    }

    /// A setting name near a real one (wrong case, a typo, a dot path): refused with the nearest real name, never
    /// answered as if it existed.
    func testASettingThatDoesNotExistIsRefusedWithTheNearest() {
        let lab = AdversarialLab()
        for (name, real) in [("haptic-Strength", "haptic-strength"), ("haptic-strenght", "haptic-strength"), ("haptics.enabled", "haptics")] {
            let reply = lab.dsctl("settings " + name)
            XCTAssertEqual(reply.code, "NO_SETTING", "\(name) answered as if it existed: \(reply.text)")
            XCTAssertTrue(reply.text.contains(real), "\(name): \(reply.text)")
        }
    }

    /// Design I6 asks the refusal of an unknown action name to list the names that exist, like an unknown reference.
    /// HOLE (AC-RED): `INVALID_VALUE` for a wrong action carries no `available`; the caller only gets prose.
    func testAnUnknownActionListsTheAvailableOnes() throws {
        let lab = AdversarialLab()
        let result = try lab.commit([["op": "set", "ref": "profile:default/slot:l2", "value": "Copy"]])
        XCTAssertFalse(result.ok)
        let available = result.problems.first?.available ?? []
        XCTAssertTrue(available.contains("copy"), "an unknown action name lists the real ones: \(result.problems.first?.json ?? [:])")
    }
}
