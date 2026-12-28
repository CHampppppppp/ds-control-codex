import DSConfig
import XCTest
@testable import DSTesting

extension ConfigFixture {
    static func value(_ body: String) -> Configuration {
        let r = resolve("{\"schemaVersion\":1," + body + "}")
        XCTAssertTrue(r.diagnostics.isEmpty, r.diagnostics.joined())
        return r.configuration
    }
}

/// A plan by macOS key codes, as the oldest configuration files name keys. The key table has the same numbers on every
/// system.
extension Configuration.KeyPlan {
    var code: Int? { key.macCode }
    var keys: [Int] { chord.compactMap(\.macCode) }
    var flags: KeyModifiers { modifiers }
    init(keys: [Int], mode: Mode = .tap) { self.init(chord: keys.compactMap { Key(macCode: $0) }, mode: mode) }
}
