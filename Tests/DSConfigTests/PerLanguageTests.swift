import XCTest
@testable import DSConfig

/// AC-TEXT: a table of dictionary texts read inside a `dsctl` call (English) and in the App's window (the UI's
/// language, Chinese in tests) gives each its own language, whichever reads first. With `static let` tables the first
/// reader's language stayed: the window's setting labels turned English after an Agent's first call.
final class PerLanguageTests: XCTestCase {
    func testATableReadsInTheLanguageOfItsReader() throws {
        func labels() -> [String?] {
            let haptics = Configuration.blocks.first { $0.key == "haptics" }?.settings.first?["label"] as? String
            return [haptics, Configuration.parameterLabels["cursorSpeed"], LightNames.labels["off"], Configuration.Input.actionLabels["system_desktop"],
                    Configuration.parameterSpecs.first?.label, Configuration.Dictation.locales["en_US"]]
        }
        func expected() -> [String?] {
            [L10n.t("app.config.haptics.enabled.label"), L10n.t("app.config.input.cursorSpeed.label"), L10n.t("app.config.light.off.name"),
             L10n.t("app.config.input.gesture.desktop.name"), L10n.t("app.config.input.cursorSpeed.label"), L10n.t("app.config.dictation.en_US.name")]
        }
        let english = L10n.using("en") { (labels(), expected()) }
        let window = (labels(), expected())
        XCTAssertEqual(english.0, english.1)
        XCTAssertEqual(window.0, window.1)
        XCTAssertNotEqual(english.0, window.0, "the two languages read the same texts")
        // A whole `dsctl` call first, then the window: still the window's language.
        XCTAssertTrue(CLILab().dsctl("settings --all").ok)
        XCTAssertEqual(labels(), expected())
    }
}
