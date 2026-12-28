import XCTest
@testable import DSConfig
import DSBase
import Foundation

/// XP-104 (roadmap §7.2, design.md §4.1, §4.2, §5): the neutral key model, the semantic action table and schema 2.
/// The acceptance is hard: every key and every built-in macro reads back as the same macOS key codes after the move to
/// schema 2, and every schema-1 configuration still reads. These run on every system.
final class KeyModelTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func read(_ json: String) throws -> Configuration { try Configuration.candidate(Data(json.utf8), cli: .init()) }
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    // MARK: the table

    func testTheGeneratedTableIsTheDataFile() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("config/keys.json"))
        let rows = try XCTUnwrap((StrictRead.object(data))?["keys"] as? [[String: Any]])
        XCTAssertEqual(rows.count, KeyCatalog.rows.count)
        for (json, row) in zip(rows, KeyCatalog.rows) {
            XCTAssertEqual(json["name"] as? String, row.name)
            XCTAssertEqual((json["hid"] as? NSNumber)?.intValue, row.hid, row.name)
            XCTAssertEqual((json["mac"] as? NSNumber)?.intValue, row.mac, row.name)
            XCTAssertEqual((json["win"] as? NSNumber)?.intValue, row.win, row.name)
            XCTAssertEqual(json["modifier"] as? String, row.modifier?.rawValue, row.name)
        }
    }

    /// Every key code a schema-1 file may hold is a key in the table, and the table has no macOS code the file cannot.
    func testTheTableCoversExactlyTheKeyCodesAFileMayHold() {
        let codes = Set(KeyCatalog.rows.compactMap(\.mac))
        XCTAssertEqual(codes, Configuration.keycodes)
        for code in Configuration.keycodes.sorted() {
            XCTAssertEqual(Key(macCode: code)?.macCode, code, "\(code)")
            XCTAssertEqual(Key(name: Key(macCode: code)!.name)?.macCode, code, "\(code)")
        }
    }

    /// The old Windows branch's table (`WindowsKeyboard.cs`, indexed by macOS code; 0 is "none") agrees wherever it had
    /// a scan code (design.md §4.1: "can be used to check").
    func testTheOldWindowsTableAgrees() {
        let old: [Int] = [
            0x1E, 0x1F, 0x20, 0x21, 0x23, 0x22, 0x2C, 0x2D, 0x2E, 0x2F, 0x56, 0x30, 0x10, 0x11, 0x12, 0x13,
            0x15, 0x14, 0x02, 0x03, 0x04, 0x05, 0x07, 0x06, 0x0D, 0x0A, 0x08, 0x0C, 0x09, 0x0B, 0x1B, 0x18,
            0x16, 0x1A, 0x17, 0x19, 0x1C, 0x26, 0x24, 0x28, 0x25, 0x27, 0x2B, 0x33, 0x35, 0x31, 0x32, 0x34,
            0x0F, 0x39, 0x29, 0x0E, 0, 0x01, 0xE01D, 0x1D, 0x2A, 0x3A, 0x38, 0x1D, 0x36, 0xE038, 0xE01D, 0,
            0x68, 0x53, 0, 0x37, 0, 0x4E, 0, 0x45, 0xE030, 0xE02E, 0xE020, 0xE035, 0xE01C, 0, 0x4A, 0x69,
            0x6A, 0, 0x52, 0x4F, 0x50, 0x51, 0x4B, 0x4C, 0x4D, 0x47, 0x6B, 0x48, 0x49, 0, 0, 0,
            0x3F, 0x40, 0x41, 0x3D, 0x42, 0x43, 0, 0x57, 0, 0x64, 0x67, 0x65, 0, 0x44, 0, 0x58,
            0, 0x66, 0xE052, 0xE047, 0xE049, 0xE053, 0x3E, 0xE04F, 0x3C, 0xE051, 0x3B, 0xE04B, 0xE04D, 0xE050, 0xE048,
        ]
        XCTAssertEqual(old.count, 127)
        for (code, scan) in old.enumerated() where scan != 0 {
            XCTAssertEqual(Key(macCode: code)?.windowsScanCode, scan, "macOS code \(code)")
        }
        // Primary is Ctrl on Windows; System (the Windows key) and Fn are each on one system only.
        XCTAssertEqual(Key.primaryLeft.windowsScanCode, Key.controlLeft.windowsScanCode)
        XCTAssertNil(Key.systemLeft.macCode)
        XCTAssertNil(Key.fn.windowsScanCode)
        XCTAssertTrue(KeyCatalog.System.win.has(.systemLeft))
        XCTAssertFalse(KeyCatalog.System.mac.has(.systemLeft))
    }

    // MARK: schema 2, keys

    /// All the keys: a macro on each key code, alone and under ⌘, reads back from schema 2 as the same codes.
    func testEveryKeyReadsBackAsTheSameCodeFromSchema2() throws {
        // A configuration holds at most 32 user macros: 16 keys at a time, each alone and under ⌘.
        let codes = Configuration.keycodes.sorted()
        var checked = 0
        for start in stride(from: 0, to: codes.count, by: 16) {
            var macros: [String: Any] = [:]
            for code in codes[start..<min(start + 16, codes.count)] {
                macros["user:k\(code)"] = ["keyCodes": [code]]
                if code != 55 { macros["user:c\(code)"] = ["keyCodes": [55, code]] }
            }
            let v1 = try Configuration.candidate(try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "macros": macros]), cli: .init())
            let written = try v1.encoded(differencesOnly: true, schema: 2)
            XCTAssertFalse(text(written).contains("keyCodes"))
            let v2 = try Configuration.candidate(written, cli: .init())
            XCTAssertEqual(v2, v1)
            for (id, plan) in v1.macros where id.hasPrefix("user:") { XCTAssertEqual(v2.macros[id]?.macCodes, plan.macCodes, id); checked += 1 }
            XCTAssertEqual(StrictRead.object(written)?["schemaVersion"] as? NSNumber, 2)
        }
        XCTAssertEqual(checked, codes.count * 2 - 1)
    }

    /// The built-in and shipped configurations (every built-in macro) survive schema 2 unchanged.
    func testTheBuiltInAndShippedConfigurationsSurviveSchema2() throws {
        for (name, configuration) in [("builtIn", Configuration.builtIn), ("shipped", Configuration.shipped)] {
            for differences in [false, true] {
                let again = try Configuration.candidate(try configuration.encoded(differencesOnly: differences, schema: 2), cli: .init())
                XCTAssertEqual(again, configuration, "\(name) differencesOnly \(differences)")
                for (id, plan) in configuration.macros { XCTAssertEqual(again.macros[id]?.macCodes, plan.macCodes, "\(name) \(id)") }
            }
        }
        // Schema 1 is still what is written by default, byte for byte as before.
        XCTAssertEqual(Configuration.writtenSchema, 1)
        XCTAssertEqual(try Configuration.builtIn.encoded(differencesOnly: true), try Configuration.builtIn.encoded(differencesOnly: true, schema: 1))
    }

    /// Every schema-1 configuration kept as a test fixture reads, migrates and reads back as the same configuration.
    func testSchema1FixturesMigrate() throws {
        let folder = Self.root.appendingPathComponent("Tests/DSConfigTests/Fixtures/config-hashes")
        var files = ["empty", "example", "apps", "numbers"].map { folder.appendingPathComponent($0 + ".json") }
        files.append(Self.root.appendingPathComponent("config/ds-pad.example.json"))
        for file in files {
            let data = try Data(contentsOf: file)
            let before = try Configuration.candidate(data, cli: .init())
            let migrated = try SchemaV2.migrate(data)
            let after = try Configuration.candidate(migrated, cli: .init())
            XCTAssertEqual(after, before, file.lastPathComponent)
            XCTAssertEqual(StrictRead.object(migrated)?["schemaVersion"] as? NSNumber, 2, file.lastPathComponent)
        }
    }

    /// The older plan form (`keyCode` + `modifiers`) is read as before and written as names under schema 2.
    func testTheOlderPlanFormMigrates() throws {
        let v1 = try read(#"{"schemaVersion":1,"macros":{"user:x":{"keyCode":8,"modifiers":["command","shift"]}}}"#)
        XCTAssertEqual(v1.macros["user:x"]?.macCodes, [55, 56, 8])
        let written = text(try v1.encoded(differencesOnly: true, schema: 2))
        XCTAssertTrue(written.contains(#""PrimaryLeft""#) && written.contains(#""ShiftLeft""#) && written.contains(#""KeyC""#), written)
        XCTAssertEqual(try read(written), v1)
    }

    // MARK: schema 2, actions

    func testTheRenamedActionsAreWrittenNewAndReadUnderBothNames() throws {
        let v1 = try read(#"{"schemaVersion":1,"base":{"r1":"cmd_grave","l1":"cmd_tab"},"macros":{"cmd_grave":{"keyCodes":[58,50]}}}"#)
        let written = text(try v1.encoded(differencesOnly: true, schema: 2))
        XCTAssertFalse(written.contains("cmd_tab") || written.contains("cmd_grave"), written)
        XCTAssertTrue(written.contains("app_switch") && written.contains("window_cycle"), written)
        XCTAssertEqual(try read(written), v1)
        // The old names stay readable in schema 2, the new ones are read in either.
        XCTAssertEqual(try read(#"{"schemaVersion":2,"base":{"r1":"cmd_grave","l1":"cmd_tab"},"macros":{"cmd_grave":{"keys":["AltLeft","Backquote"]}}}"#), v1)
        XCTAssertEqual(try read(#"{"schemaVersion":1,"base":{"r1":"window_cycle","l1":"app_switch"},"macros":{"window_cycle":{"keyCodes":[58,50]}}}"#), v1)
    }

    // MARK: schema 2, keys per system and keys one system lacks

    func testKeysPerSystemPressThisSystemsAndKeepTheOther() throws {
        let c = try read(#"{"schemaVersion":2,"macros":{"user:talk":{"keys":{"mac":["Fn"],"win":["AltRight"]},"mode":"hold"}}}"#)
        let plan = try XCTUnwrap(c.macros["user:talk"])
        let here = KeyCatalog.System.current
        XCTAssertEqual(plan.chord, [Key(name: here == .mac ? "Fn" : "AltRight")!])
        XCTAssertEqual(plan.otherSystems, [here == .mac ? .win : .mac: [Key(name: here == .mac ? "AltRight" : "Fn")!]])
        // Written back with both lists, under schema 1 as well (schema 1 cannot hold them as codes).
        for schema in [1, 2] {
            let written = try c.encoded(differencesOnly: true, schema: schema)
            let keys = (((StrictRead.object(written)?["macros"] as? [String: Any])?["user:talk"] as? [String: Any])?["keys"]) as? [String: Any]
            XCTAssertEqual(keys?["mac"] as? [String], ["Fn"], "schema \(schema)")
            XCTAssertEqual(keys?["win"] as? [String], ["AltRight"], "schema \(schema)")
            XCTAssertEqual(try Configuration.candidate(written, cli: .init()), c)
        }
        // Only one system's list: whose it is is kept, and the other system presses what does the same there.
        let one = try read(#"{"schemaVersion":2,"macros":{"user:w":{"keys":{"win":["SystemLeft","KeyE"]}}}}"#)
        XCTAssertEqual(one.macros["user:w"]?.chord.map(\.name), ["SystemLeft", "KeyE"])
        XCTAssertEqual(one.macros["user:w"]?.source, .win)
        XCTAssertNil(one.macros["user:w"]?.keys(on: .mac), "Win+E has nothing on a Mac")
        let written = try one.encoded(differencesOnly: true, schema: 1)
        let keys = (((StrictRead.object(written)?["macros"] as? [String: Any])?["user:w"] as? [String: Any])?["keys"]) as? [String: Any]
        XCTAssertEqual(keys?.count, 1, "no copy for the other system is made up")
        XCTAssertEqual(keys?["win"] as? [String], ["SystemLeft", "KeyE"])
    }

    // MARK: a chord written on one system, pressed on the other (2026-12-22)

    private func plan(_ names: [String], _ source: KeyCatalog.System) -> Configuration.KeyPlan {
        Configuration.KeyPlan(chord: names.map { Key(name: $0)! }, source: source)
    }
    func testAnOrdinaryChordIsTheSameRoleOnTheOtherSystem() {
        XCTAssertEqual(plan(["PrimaryLeft", "KeyC"], .mac).keys(on: .win)?.map(\.name), ["PrimaryLeft", "KeyC"])
        XCTAssertEqual(plan(["PrimaryLeft", "ShiftLeft", "KeyT"], .win).keys(on: .mac)?.map(\.name), ["PrimaryLeft", "ShiftLeft", "KeyT"])
    }
    func testTheSystemsOwnShortcutsAreTranslatedBothWays() {
        func on(_ system: KeyCatalog.System, _ names: [String], from source: KeyCatalog.System) -> [String]? {
            plan(names, source).keys(on: system)?.map(\.name)
        }
        XCTAssertEqual(on(.win, ["PrimaryLeft", "Tab"], from: .mac), ["AltLeft", "Tab"])
        XCTAssertEqual(on(.win, ["PrimaryLeft", "KeyQ"], from: .mac), ["AltLeft", "F4"])
        XCTAssertEqual(on(.win, ["PrimaryLeft", "ShiftLeft", "Digit3"], from: .mac), ["SystemLeft", "PrintScreen"])
        XCTAssertEqual(on(.win, ["PrimaryRight", "ShiftLeft", "Digit4"], from: .mac), ["ShiftLeft", "SystemLeft", "KeyS"], "left and right alike")
        XCTAssertEqual(on(.win, ["PrimaryLeft", "Space"], from: .mac), ["SystemLeft"])
        XCTAssertEqual(on(.win, ["ControlLeft", "PrimaryLeft", "KeyQ"], from: .mac), ["SystemLeft", "KeyL"])
        XCTAssertEqual(on(.mac, ["AltLeft", "Tab"], from: .win), ["PrimaryLeft", "Tab"])
        XCTAssertEqual(on(.mac, ["SystemLeft", "KeyL"], from: .win), ["PrimaryLeft", "ControlLeft", "KeyQ"])
        XCTAssertEqual(on(.mac, ["AltLeft", "F4"], from: .win), ["PrimaryLeft", "KeyQ"])
    }
    func testWhatTheOtherSystemHasNothingForIsNotGuessed() {
        XCTAssertNil(plan(["SystemLeft", "KeyD"], .win).keys(on: .mac), "a Windows shortcut without a Mac one")
        XCTAssertNil(plan(["PrimaryLeft", "KeyH"], .mac).keys(on: .win), "hide the app: Windows has nothing")
        XCTAssertNil(plan(["Fn", "F1"], .mac).keys(on: .win), "Windows has no Fn")
        XCTAssertNil(plan(["PrintScreen"], .win).keys(on: .mac), "a Mac has no PrintScreen")
        // Its own system's list always wins, and a plan's own system presses it as written.
        var both = plan(["PrimaryLeft", "KeyH"], .mac); both.otherSystems = [.win: [Key(name: "SystemLeft")!, Key(name: "KeyD")!]]
        XCTAssertEqual(both.keys(on: .win)?.map(\.name), ["SystemLeft", "KeyD"])
        XCTAssertEqual(both.keys(on: .mac)?.map(\.name), ["PrimaryLeft", "KeyH"])
    }
    func testThePageIsToldWhichKeysToChooseAgainHere() throws {
        let c = try read(#"{"schemaVersion":1,"macros":{"user:w":{"keys":{"win":["SystemLeft","KeyD"]}},"user:c":{"keyCodes":[55,8]}}}"#)
        let elsewhere = c.catalogIncludingMacros["keysElsewhere"] as? [String]
        XCTAssertEqual(elsewhere?.contains("user:c"), false)
        XCTAssertEqual(elsewhere?.contains("user:w"), KeyCatalog.System.current == .mac)
    }
    func testOnlyTheFirstFileThatNamesKeysIsKeptBeforeIt() throws {
        XCTAssertFalse(SchemaV2.namesKeys(Data(#"{"schemaVersion":1,"macros":{"copy":{"keyCodes":[55,8]}}}"#.utf8)))
        XCTAssertTrue(SchemaV2.namesKeys(Data(#"{"schemaVersion":1,"macros":{"user:w":{"keys":{"win":["SystemLeft","KeyE"]}}}}"#.utf8)))
        XCTAssertTrue(SchemaV2.namesKeys(Data(#"{"schemaVersion":1,"macros":{"user:m":{"steps":[{"key":{"keys":["SystemLeft"]}}]}}}"#.utf8)))
        // A Mac's plan without a key a Mac lacks is written as before: the file stays readable by older Apps.
        let mac = try read(#"{"schemaVersion":1,"macros":{"user:c":{"keyCodes":[55,8]}}}"#)
        XCTAssertFalse(SchemaV2.namesKeys(try mac.encoded(differencesOnly: true)))
    }

    func testAKeyAMacDoesNotHaveIsWrittenByName() throws {
        let c = try read(#"{"schemaVersion":2,"macros":{"user:w":{"keys":["SystemLeft","KeyE"]}}}"#)
        XCTAssertNil(c.macros["user:w"]?.macCodes)
        let written = text(try c.encoded(differencesOnly: true))
        XCTAssertTrue(written.contains(#""SystemLeft""#), written)
        XCTAssertEqual(try read(written), c)
    }

    func testBadKeyNamesAreRefusedAtTheirPlace() {
        for (json, field) in [(#"{"schemaVersion":2,"macros":{"user:x":{"keys":["PrimaryLeft","Nope"]}}}"#, "macros.user:x.keys[1]"),
                              (#"{"schemaVersion":2,"macros":{"user:x":{"keys":["KeyC","KeyC"]}}}"#, "macros.user:x.keys[1]"),
                              (#"{"schemaVersion":2,"macros":{"user:x":{"keys":{"linux":["KeyC"]}}}}"#, "macros.user:x.keys.linux"),
                              (#"{"schemaVersion":2,"macros":{"user:x":{"keys":[]}}}"#, "macros.user:x.keys"),
                              (#"{"schemaVersion":2,"macros":{"user:x":{"keys":["KeyA","KeyB"],"mode":"hold"}}}"#, "macros.user:x.keys"),
                              (#"{"schemaVersion":3}"#, "schemaVersion")] {
            XCTAssertThrowsError(try read(json), json) { error in
                XCTAssertEqual((error as? Configuration.Invalid)?.field, field, json)
            }
        }
    }

    // MARK: the collision warning

    func testAMacroHoldingPrimaryAndControlIsReported() throws {
        let c = try read(#"{"schemaVersion":2,"macros":{"user:both":{"keys":["PrimaryLeft","ControlLeft","KeyC"]},"user:one":{"keys":["ControlLeft","KeyC"]}}}"#)
        let found = WarningRules.current(c).filter { $0.rule == "warning.keysCollide" }
        XCTAssertEqual(found.map(\.ref), ["macro:user:both"])
        XCTAssertEqual(found.first?.path, "macros.user:both")
        XCTAssertTrue(WarningRules.current(.shipped).filter { $0.rule == "warning.keysCollide" }.isEmpty)
        XCTAssertTrue(WarningRules.current(.builtIn).filter { $0.rule == "warning.keysCollide" }.isEmpty)
    }

    // MARK: the semantic action table

    /// The macOS column is what ships: every shortcut macro and the window cycle.
    func testTheMacColumnIsWhatShips() {
        for shortcut in KeyTable.Shortcut.allCases {
            guard case .chord(let key, let held) = SemanticActions.row(shortcut.rawValue)!.mac else { return XCTFail(shortcut.rawValue) }
            XCTAssertEqual(Configuration.KeyPlan(key: key, modifiers: held), Configuration.defaultMacros[shortcut.rawValue], shortcut.rawValue)
        }
        guard case .chord(let key, let held) = SemanticActions.row("cmd_grave")!.mac else { return XCTFail() }
        XCTAssertEqual(Configuration.KeyPlan(key: key, modifiers: held), Configuration.defaultMacros["cmd_grave"])
        XCTAssertEqual(SemanticActions.row("cmd_tab")?.action, "app_switch")
    }

    func testTheKnownWindowsCollisionIsTheOnlyOne() {
        XCTAssertEqual(SemanticActions.collisions(on: .mac), [])
        XCTAssertEqual(SemanticActions.collisions(on: .win), [["copy", "interrupt"]])
    }

    // MARK: the backup before the first schema-2 write

    func testTheSchema1FileIsKeptOnceBeforeTheFirstSchema2Write() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("schema2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("config.json").path
        XCTAssertNil(try SchemaV2.backUpBeforeFirstWrite(path))   // nothing there yet
        let v1 = Data(#"{"schemaVersion":1,"slashText":" /x"}"#.utf8)
        try v1.write(to: URL(fileURLWithPath: path))
        let backup = try XCTUnwrap(SchemaV2.backUpBeforeFirstWrite(path))
        XCTAssertEqual(URL(fileURLWithPath: backup).lastPathComponent, "config.v1.json")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: backup)), v1)
        // Once kept, it is not written over; a schema-2 file is not kept at all.
        try Data(#"{"schemaVersion":1,"slashText":" /y"}"#.utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertNil(try SchemaV2.backUpBeforeFirstWrite(path))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: backup)), v1)
        try FileManager.default.removeItem(atPath: backup)
        try SchemaV2.migrate(Data(contentsOf: URL(fileURLWithPath: path))).write(to: URL(fileURLWithPath: path))
        XCTAssertNil(try SchemaV2.backUpBeforeFirstWrite(path))
    }
}
