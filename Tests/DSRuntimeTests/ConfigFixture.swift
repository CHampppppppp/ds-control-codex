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

/// The App's name for a plan's main key as a macOS key code (`KeyPlan.code` in ds-pad), which two of the moved tests
/// read. The key table has the same number on every system.
extension Configuration.KeyPlan {
    var code: Int? { key.macCode }
}
