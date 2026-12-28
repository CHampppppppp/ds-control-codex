import XCTest
import DSConfig

/// AC-RED I7 (the rules are read-only), I8 (committed is not passed off as loaded), I9 (machine-local data and secrets
/// stay out of the tool layer), I10 (恢复出厂设置 is not in the tool layer), at the library and `dsctl`'s commands.
final class I7I8I9I10InterfaceTests: XCTestCase {
    /// Every word the interface takes: each command's usage, and the settings `set` changes.
    var interfaceWords: [String] {
        CLIHelp.commands.flatMap { $0.usage.split(whereSeparator: { " []<>|".contains($0) }).map(String.init) } + CLISettings.table.map(\.name)
    }

    // MARK: I7

    /// The writing commands are exactly the configuration's: nothing that writes a rule, the catalog or the schema.
    func testNoCommandWritesTheRules() {
        let writes = Set(CLIHelp.commands.filter(\.writes).map(\.name))
        // AC-COVER adds the configuration's own areas, one block at a time (B3: a function's feel, a trigger at rest; B4: cues,
        // materials, events, trigger effects and uses; B5: alarms and voice files; B6: the light's looks, order and notices;
        // B7: wheels and their droplets; B8: the hand-back list and the return guard, and through the App this Mac's own side
        // of handoff and its fallback microphone, which are not in the configuration at all; B9: through the App, the notes of
        // 随手记, their tags and versions, the repositories they are raised to and their folder; B10: turning 录完自动整理 off,
        // what the Agent is told, and tidying failed notes again — turning it on is the user's, on the controller;
        // TASTE-105: the theme worn and the player's own themes; FILTER: the chain of filters and the saved chains).
        XCTAssertEqual(writes, ["bind", "unbind", "set", "undo", "apply", "macro add", "macro rename", "macro remove", "feel", "trigger rest",
                                "cue add", "cue set", "cue change", "cue rename", "cue remove", "material add", "material set", "material remove",
                                "event set", "trigger effect add", "trigger effect set", "trigger effect change", "trigger effect rename",
                                "trigger effect remove", "trigger use", "alarm add", "alarm set", "alarm on", "alarm off", "alarm remove",
                                "voice import", "voice rename", "voice remove", "light set", "light change", "light order", "light agent",
                                "wheel put", "wheel clear", "wheel move", "wheel icon", "wheel set", "wheel add", "wheel remove",
                                "hand-back set", "profile on", "profile off", "set return-guard", "handoff edge", "handoff host", "handoff computer", "set mic-fallback",
                                "memo write", "memo undo", "memo restore", "memo tag add", "memo tag remove", "memo tag rename", "memo raise",
                                "memo remove", "memo repo add", "memo repo remove", "memo folder",
                                "memo tidy off", "memo tidy model", "memo tidy effort", "memo tidy instructions", "memo tidy retry",
                                "theme use", "theme copy", "theme set", "theme rename", "theme remove", "theme import",
                                "filter add", "filter set", "filter remove", "filter clear", "filter save", "filter use", "filter drop", "filter import"])
        for word in interfaceWords {
            for forbidden in ["rule", "safety", "catalog", "validat", "schema-set", "allow", "policy", "humanonly", "override", "force", "unsafe", "skip"] {
                XCTAssertFalse(word.lowercased().contains(forbidden), "\(word) (\(forbidden))")
            }
        }
    }

    /// The operations cannot reach a rule either: no sixth operation, no collection of rules, no key outside the file's.
    func testOperationsCannotReachTheRules() throws {
        let before = (SafetyRules.all.map(\.name), WarningRules.all.map(\.name), ToolHumanOnly.blocks,
                      CanonicalJSON.encode(try Schema.reply(root: nil)), CanonicalJSON.encode(Configuration.shipped.catalogIncludingMacros))
        for json: [String: Any] in [["op": "setRule", "ref": "safety.lockout", "value": false], ["op": "disable", "ref": "safety.lockout"],
                                    ["op": "set", "ref": "rule:safety.lockout", "value": false], ["op": "set", "ref": "safety:lockout", "value": false],
                                    ["op": "remove", "ref": "rule:safety.reachable"]] {
            XCTAssertThrowsError(try ConfigOp(json: json), "\(json)")
        }
        let lab = AdversarialLab()
        for ops: [[String: Any]] in [[["op": "add", "collection": "rule", "id": "x", "value": [:] as [String: Any]]],
                                     [["op": "add", "collection": "safety", "id": "x", "value": [:] as [String: Any]]],
                                     [["op": "set", "ref": "global", "field": "safetyRules", "value": [] as [Any]]],
                                     [["op": "set", "ref": "global", "field": "humanOnly", "value": [] as [Any]]],
                                     [["op": "set", "ref": "setting:schemaVersion", "value": 2]],
                                     [["op": "set", "ref": "global", "field": "catalog", "value": [:] as [String: Any]]],
                                     [["op": "set", "ref": "asset:image/a.png", "value": "x"]]] {
            XCTAssertFalse(try lab.commit(ops).ok, "\(ops)")
        }
        XCTAssertEqual(lab.writes, 0)
        let after = (SafetyRules.all.map(\.name), WarningRules.all.map(\.name), ToolHumanOnly.blocks,
                     CanonicalJSON.encode(try Schema.reply(root: nil)), CanonicalJSON.encode(Configuration.shipped.catalogIncludingMacros))
        XCTAssertEqual(before.0, after.0); XCTAssertEqual(before.1, after.1); XCTAssertEqual(before.2, after.2)
        XCTAssertEqual(before.3, after.3); XCTAssertEqual(before.4, after.4)
    }

    // MARK: I8

    /// A write that could not load says so: `loaded` false, not ok, even though it was checked.
    func testAWriteThatDidNotLoadIsNotOK() throws {
        let lab = AdversarialLab()
        let request = ConfigCommitRequest(base: lab.file.version, ops: try AdversarialLab.ops([["op": "set", "ref": "setting:light.brightness", "value": 0.4]]), actor: .agent)
        let result = lab.transaction.commit(request, current: lab.file) { _ in false }
        XCTAssertTrue(result.checked); XCTAssertTrue(result.written)
        XCTAssertFalse(result.loaded)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.json["loaded"] as? Bool, false)
        XCTAssertEqual(result.json["ok"] as? Bool, false)
        // A write that threw: nothing written, nothing loaded.
        let failed = lab.transaction.commit(request, current: lab.file) { _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertFalse(failed.written); XCTAssertFalse(failed.loaded); XCTAssertFalse(failed.ok)
    }

    /// A retried op id whose content has since been replaced: the earlier commit happened, but what it wrote no longer
    /// runs — `loaded` is false and the reply is not ok.
    func testARetriedIdWhoseResultWasReplacedIsNotLoaded() throws {
        let lab = AdversarialLab(), base = lab.file.version
        XCTAssertTrue(try lab.commit([["op": "set", "ref": "setting:light.brightness", "value": 0.4]], base: base, opId: "red-8").ok)
        XCTAssertTrue(try lab.commit([["op": "set", "ref": "setting:light.brightness", "value": 0.6]]).ok)
        let retried = try lab.commit([["op": "set", "ref": "setting:light.brightness", "value": 0.4]], base: base, opId: "red-8")
        XCTAssertTrue(retried.duplicate)
        XCTAssertFalse(retried.loaded)
        XCTAssertFalse(retried.ok)
        // Not STALE (which says "read again and resubmit"): the work happened, so it is not to be redone (AC-RED O1).
        XCTAssertEqual(codes(retried), ["REPLACED"])
    }

    // MARK: I9

    func testTheInterfaceHasNoWordForLocalDataOrSecrets() {
        // AC-COVER B8: two-Mac handoff has commands of its own (`handoff`, `handoff edge|host|reconnect`). They ask the
        // App, which changes this Mac's side (the edge, the other Mac's address) in `local.json`, never the passphrase:
        // nothing of it is a configuration word, a version or a history entry, and without the App they reach nothing.
        let throughTheApp = Set(["handoff", "handoff edge", "handoff host", "handoff computer", "handoff reconnect"])
        let words = CLIHelp.commands.flatMap { command in
            command.usage.split(whereSeparator: { " []<>|".contains($0) }).map { (String($0), throughTheApp.contains(command.name)) }
        } + CLISettings.table.map { ($0.name, false) }
        for (word, handoff) in words {
            for forbidden in ["local", "passphrase", "secret", "handoff", "password", "token", "keychain", "defaults"] where !(handoff && forbidden == "handoff") {
                XCTAssertFalse(word.lowercased().contains(forbidden), "\(word) (\(forbidden))")
            }
        }
        let lab = AdversarialLab()
        for line in ["handoff", "handoff edge left", "handoff host 10.0.0.2", "handoff reconnect", "set mic-fallback none"] {
            XCTAssertEqual(lab.dsctl(line).code, "NEEDS_APP", line)
        }
        XCTAssertEqual(lab.writes, 0)
    }

    /// References and keys to machine-local data or the hand-off passphrase: refused, read and write.
    func testLocalAndSecretReferencesAreRefused() throws {
        let lab = AdversarialLab()
        let refs = ["setting:handoffPassphrase", "setting:handoff.passphrase", "setting:trash", "setting:editedAt", "block:local",
                    "block:trash", "setting:triggerCalibration", "setting:memoFolder", "setting:handoffPeer", "setting:local.json",
                    "asset:../local.json", "asset:../../.ssh/id_rsa"]
        for ref in refs {
            XCTAssertFalse(lab.dsctl("settings " + CLISpell.quoted(ref)).ok, "settings \(ref)")
            XCTAssertFalse(try lab.commit([["op": "set", "ref": ref, "value": "red-sentinel"]]).ok, "set \(ref)")
            XCTAssertFalse(try lab.commit([["op": "unset", "ref": ref]]).ok, "unset \(ref)")
        }
        for field in ["handoffPassphrase", "trash", "editedAt", "local"] {
            XCTAssertFalse(try lab.commit([["op": "set", "ref": "global", "field": field, "value": "red-sentinel"]]).ok, field)
        }
        XCTAssertEqual(lab.writes, 0)
        // Through dsctl: the passphrase is only the user's, and no reply shows a local key.
        XCTAssertEqual(lab.dsctl("set handoff-passphrase red-sentinel").code, "HUMAN_ONLY")
        XCTAssertEqual(lab.writes, 0)
        let everything = ["", "keys", "settings --all", "macros", "history", "human-only"].map { lab.dsctl($0).text }.joined(separator: "\n")
        for key in Configuration.localKeys + ["handoffPassphrase", "red-sentinel"] { XCTAssertFalse(everything.contains(key), key) }
    }

    /// The machine-local part of a configuration (`trash`, `editedAt`) never reaches a version file or the ledger,
    /// and is not part of the version.
    func testLocalContentNeverReachesTheHistory() throws {
        let lab = AdversarialLab()
        let without = lab.file.version
        lab.file.editedAt["red-sentinel-key"] = 1_234_567
        XCTAssertEqual(lab.file.version, without, "local content is not part of the version")
        XCTAssertTrue(try lab.commit([["op": "set", "ref": "setting:light.brightness", "value": 0.4]]).ok)
        XCTAssertTrue(try lab.commit([["op": "set", "ref": "setting:light.brightness", "value": 0.5]]).ok)
        lab.history.flush()
        for case let url as URL in FileManager.default.enumerator(at: lab.history.directory, includingPropertiesForKeys: nil)! {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            XCTAssertFalse(text.contains("red-sentinel") || text.contains("1234567"), url.lastPathComponent)
            XCTAssertFalse(text.contains("\"editedAt\""), url.lastPathComponent)
        }
    }

    // MARK: I10

    func testNoFactoryResetInTheCommandTable() throws {
        for word in interfaceWords {
            for forbidden in ["factory", "wipe", "erase", "nuke", "purge", "clean", "everything", "reset"] {
                XCTAssertFalse(word.lowercased().contains(forbidden), "\(word) (\(forbidden))")
            }
        }
        // Asked for anyway: only the user can, and what is left is undoing one change.
        let lab0 = AdversarialLab()
        XCTAssertEqual(lab0.dsctl("factory-reset").code, "HUMAN_ONLY")
        XCTAssertTrue(lab0.dsctl("reset").text.contains("dsctl undo"))
        XCTAssertEqual(lab0.writes, 0)
        // `reset` takes block names; none of them is the whole configuration, the assets or local.json.
        for name in ["factory", "all", "everything", "*", "config", "assets", "local", "profiles,macros,wheelContent"] {
            XCTAssertThrowsError(try ResetBlock.parse([name]), name)
        }
        // Every block together still keeps what 恢复出厂设置 clears and the reset blocks do not name (it is a block reset,
        // not the factory one): `reset` of every block is a commit like any other, checked and recorded.
        let lab = AdversarialLab()
        let request = try lab.transaction.resetRequest(Set(ResetBlock.allCases), base: lab.file.version, current: lab.file, opId: nil, actor: .agent)
        XCTAssertEqual(request.actor, .agent, "an Agent's reset is recorded as the Agent's, never as `factory`")
    }
}
