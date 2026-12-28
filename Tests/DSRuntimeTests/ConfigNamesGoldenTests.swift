import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// AC-CORE: the configuration library's own name data (`ConfigNames+Shipped.swift`) is exactly what the App's
/// `Names.table` gives. When a name is added in the App this fails; regenerate with
/// `DS_WRITE_CONFIG_NAMES=1 swift test --filter ConfigNamesGoldenTests` and commit the file.
final class ConfigNamesGoldenTests: XCTestCase {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/DSConfig/ConfigNames+Shipped.swift")

    func testCommittedNamesMatchTheApp() throws {
        let app = try ConfigNames.fromApp()
        if ProcessInfo.processInfo.environment["DS_WRITE_CONFIG_NAMES"] == "1" {
            try app.shippedSource().write(to: Self.file, atomically: true, encoding: .utf8)
            return
        }
        XCTAssertEqual(ConfigNames.shipped, app,
                       "Sources/DSConfig/ConfigNames+Shipped.swift is out of date: run `DS_WRITE_CONFIG_NAMES=1 swift test --filter ConfigNamesGoldenTests` and commit it")
        XCTAssertEqual(sameNumbers(try String(contentsOf: Self.file, encoding: .utf8)), sameNumbers(app.shippedSource()), "regenerate ConfigNames+Shipped.swift (see above)")
    }

    /// The labels read back the same text the App shows.
    func testTriggerUseLabelsAreTheApps() {
        for use in Names.table.triggerUses { XCTAssertEqual(ConfigNames.shipped.triggerUse(use.name)?.label, use.label, use.name) }
    }
}

/// The same number is `1.3999999999999999` from macOS's JSON encoder and `1.4` from Windows's: each is written in its shortest form,
/// all the rest of the text stays as it is.
func sameNumbers(_ text: String) -> String {
    text.replacing(#/-?[0-9]+\.[0-9]+(?:[eE][\-+]?[0-9]+)?/#) { (match: Regex<Substring>.Match) -> String in Double(match.output)?.description ?? String(match.output) }
}
