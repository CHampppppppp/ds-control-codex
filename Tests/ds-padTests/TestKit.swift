@_exported import PALTesting
import XCTest
@testable import DSTesting
@testable import ds_pad

extension ConfigFixture {
    static func value(_ body: String) -> Configuration {
        let r = resolve("{\"schemaVersion\":1," + body + "}")
        XCTAssertTrue(r.diagnostics.isEmpty, r.diagnostics.joined())
        return r.configuration
    }
}
