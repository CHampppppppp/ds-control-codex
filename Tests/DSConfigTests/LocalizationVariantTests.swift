import XCTest
@testable import DSConfig

/// XP-118: a system's own words, `key@mac` / `key@win`, resolved the same way as the page's `t()`
/// (ui/src/i18n/variants.test.ts): in each language the system's key (and its plural form) before the neutral one.
final class LocalizationVariantTests: XCTestCase {
    private let zh = ["lock.hint": "锁屏时不动", "lock.hint@mac": "锁屏时 Mac 不动", "lock.hint@win": "锁屏时 Windows 不动", "plain.hint": "中立",
                      "files.label": "{count} 个文件", "files.label@win": "{count} 个 Windows 文件"]
    private let en = ["files.label": "{count} files", "files.label@win": "{count} Windows files", "files.label@win#one": "{count} Windows file"]

    func testTheSystemsWordsComeFirst() {
        XCTAssertEqual(L10n.Tables(language: "zh-Hans", current: zh, source: zh, variant: "mac").text("lock.hint"), "锁屏时 Mac 不动")
        let win = L10n.Tables(language: "zh-Hans", current: zh, source: zh, variant: "win")
        XCTAssertEqual(win.text("lock.hint"), "锁屏时 Windows 不动")
        XCTAssertEqual(win.text("plain.hint"), "中立")
        XCTAssertEqual(win.text("nowhere.hint"), "nowhere.hint")
    }

    func testVariantsStackWithPluralFormsAndFallBackLanguageByLanguage() {
        let win = L10n.Tables(language: "en", current: en, source: zh, variant: "win")
        XCTAssertEqual(win.text("files.label", ["count": 1]), "1 Windows file")
        XCTAssertEqual(win.text("files.label", ["count": 2]), "2 Windows files")
        let mac = L10n.Tables(language: "en", current: en, source: zh, variant: "mac")
        XCTAssertEqual(mac.text("files.label", ["count": 2]), "2 files", "English has no @mac: its neutral key, not the Chinese variant")
    }

    func testTheVariantsAreTheBridgesSystemsAndTheDefaultIsThisOne() {
        XCTAssertEqual(L10n.variants, ["mac", "win"])
        XCTAssertEqual(L10n.Tables(language: "zh-Hans", current: [:], source: [:]).variant, KeyCatalog.System.current.rawValue)
    }

    /// The shipped dictionaries: every `@mac` has its `@win` (and the other way round), next to a neutral key.
    func testEveryShippedVariantHasItsPartner() {
        let source = L10n.table(L10n.sourceLanguage)
        for language in L10n.available() {
            let table = L10n.table(language)
            for key in table.keys {
                guard let at = key.firstIndex(of: "@") else { continue }
                let base = String(key[..<at]), rest = key[key.index(after: at)...]
                let system = String(rest.prefix { $0 != "#" }), form = String(rest.dropFirst(system.count))
                XCTAssertTrue(L10n.variants.contains(system), "\(language): \(key)")
                for other in L10n.variants { XCTAssertNotNil(table["\(base)@\(other)\(form)"], "\(language): \(key) needs @\(other)") }
                XCTAssertNotNil(source[base], "\(language): \(key) needs \(base) in the Chinese dictionary")
            }
        }
    }
}
