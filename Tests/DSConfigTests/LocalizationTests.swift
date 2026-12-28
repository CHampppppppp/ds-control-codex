import DSBase
import XCTest
@testable import DSConfig

final class LocalizationTests: XCTestCase {
    private func tables(_ language: String, current: [String: String], source: [String: String]) -> L10n.Tables {
        L10n.Tables(language: language, current: current, source: source)
    }

    func testFillsPlaceholders() {
        let t = tables("zh-Hans", current: ["a.label": "你好，{name}（{seconds} 秒）"], source: [:])
        XCTAssertEqual(t.text("a.label", ["name": "小明", "seconds": 3]), "你好，小明（3 秒）")
        XCTAssertEqual(t.text("a.label", ["name": "小明"]), "你好，小明（{seconds} 秒）")
    }

    func testFallsBackToChineseThenToTheKey() {
        let t = tables("en", current: ["both.label": "Other"], source: ["both.label": "中文", "only.label": "只有中文"])
        XCTAssertEqual(t.text("both.label"), "Other")
        XCTAssertEqual(t.text("only.label"), "只有中文")
        XCTAssertEqual(t.text("nowhere.label"), "nowhere.label")
    }

    func testPluralFormByCount() {
        let en = tables("en", current: ["n.label": "{count} items", "n.label#one": "{count} item"], source: ["n.label": "{count} 项"])
        XCTAssertEqual([0, 1, 2].map { en.text("n.label", ["count": $0]) }, ["0 items", "1 item", "2 items"])
        let zh = tables("zh-Hans", current: ["n.label": "{count} 项"], source: ["n.label": "{count} 项"])
        XCTAssertEqual(zh.text("n.label", ["count": 1]), "1 项")
    }

    func testPicksTheFirstPreferredLanguageThatHasAFile() {
        let available = ["en", "zh-Hans"]
        let cases: [([String], String)] = [(["en-US", "zh-CN"], "en"), (["zh-CN"], "zh-Hans"), (["zh-Hans-CN"], "zh-Hans"),
                                           (["fr-FR", "en-GB"], "en"), (["ja-JP"], "zh-Hans"), ([], "zh-Hans")]
        for (preferred, expected) in cases { XCTAssertEqual(L10n.pick(preferred, available: available), expected, "\(preferred)") }
    }

    /// A Mac whose first language is en-CN, with an English file that has only some keys: everything stays Chinese
    /// (2026-11-26: the confirmation and reset texts came up in English among Chinese ones).
    func testAPartialLanguageIsNeverPicked() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ table: [String: String]) throws {
            try JSONSerialization.data(withJSONObject: table).write(to: folder.appendingPathComponent("\(name).json"))
        }
        try write("zh-Hans", ["a.label": "甲", "b.label": "乙", "n.label": "{count} 项"])
        try write("en", ["a.label": "A"])
        let partial = L10n.load(preferred: ["en-CN", "zh-Hans-CN"], in: folder)
        XCTAssertEqual(partial.language, "zh-Hans")
        XCTAssertEqual([partial.text("a.label"), partial.text("b.label")], ["甲", "乙"])
        // Complete (a plural form may still be missing): picked.
        try write("en", ["a.label": "A", "b.label": "B", "n.label": "{count} items", "n.label#one": "{count} item"])
        XCTAssertEqual(L10n.load(preferred: ["en-CN"], in: folder).language, "en")
        XCTAssertTrue(L10n.isComplete(["a.label": "A"], source: ["a.label": "甲", "a.label#one": "x"]))
        XCTAssertFalse(L10n.isComplete([:], source: ["a.label": "甲"]))
    }

    /// The Windows packages before 0.6.3 had no dictionary: turning one reminder off there wrote all four under their
    /// keys, and a wheel cell nobody named was saved under its action's. Read now, they have their names again and keep
    /// every other setting; a name the user typed stays, and the next write leaves no key in the file.
    func testNamesWrittenWithoutTheDictionaryAreRestored() throws {
        let file = #"""
        {"schemaVersion":1,
         "reminders":{"items":[
          {"id":"stand","name":"app.config.reminders.stand.label","enabled":false,"rule":{"every":45},"volume":60},
          {"id":"water","name":"多喝水","rule":{"every":60}},
          {"id":"battery-low","name":"app.reminders.kind.batteryLow.name","rule":{"battery":25}},
          {"id":"battery-critical","name":"app.reminders.kind.batteryCritical.name","rule":{"battery":10}},
          {"id":"r1","name":"app.nothing.name","rule":{"every":60}}]},
         "wheel":{"up":{"symbol":"star","name":"app.config.catalog.copy.name","action":"copy"},
                  "downLeft":{"symbol":"star","name":"常用","folder":{"up":{"symbol":"star","name":"app.config.catalog.paste.name","action":"paste"}}}}}
        """#
        // A `dsctl --lang en` call reads the file too: the names are still in the App's language, not the call's.
        let read = try L10n.using("en") { try Configuration.validated(Data(file.utf8)) }
        let items = try XCTUnwrap(read.reminders.items)
        XCTAssertEqual(items.map(\.name), ["起身", "多喝水", "电量低", "电量很低", "app.nothing.name"])
        XCTAssertFalse(items[0].enabled); XCTAssertEqual(items[0].rule, .every(minutes: 45)); XCTAssertEqual(items[0].volume, 60)
        let written = try XCTUnwrap(String(data: read.encoded(differencesOnly: true), encoding: .utf8))
        XCTAssertTrue(written.contains("复制") && written.contains("粘贴") && written.contains("常用"), written)
        for key in ["app.config.", "app.reminders."] { XCTAssertFalse(written.contains(key), written) }
    }

    /// The repository's dictionary is where the tests (and `swift run`) read from, and the tests read Chinese.
    func testReadsTheRepositoryDictionaryInChinese() {
        XCTAssertTrue(L10n.available().contains(L10n.sourceLanguage))
        XCTAssertEqual(L10n.shared.language, L10n.sourceLanguage)
    }

    // TASTE-703: 设置 › 通用 › 语言 locks the language in the configuration file; the App reads it at launch.
    func testTheLanguageLockIsReadFromTheConfigurationFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = URL(fileURLWithPath: AppFolders.configuration(home: home.path))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(L10n.locked(home: home.path))   // no file: follow the system
        for (value, locked) in [("en", "en"), ("zh-Hans", "zh-Hans"), ("system", nil), ("fr", nil)] as [(String, String?)] {
            try Data(#"{"appearance":{"language":"\#(value)"}}"#.utf8).write(to: folder.appendingPathComponent("config.json"))
            XCTAssertEqual(L10n.locked(home: home.path), locked, value)
        }
        XCTAssertEqual(L10n.preferred(locked: "en", system: ["zh-Hans-CN"]), ["en", "zh-Hans-CN"])
        XCTAssertEqual(L10n.preferred(locked: nil, system: ["en-US"]), ["en-US"])
        // A lock to a language whose dictionary is not complete falls back along the system's.
        XCTAssertEqual(L10n.pick(L10n.preferred(locked: "en", system: ["zh-Hans-CN"]), available: [L10n.sourceLanguage]), L10n.sourceLanguage)
    }
}

