import XCTest
@testable import DSConfig

/// AC-CORE: the library stands on its own — it parses the shipped configuration without the App.
final class LibraryTests: XCTestCase {
    func testShippedConfigurationParsesWithoutTheApp() throws {
        XCTAssertNoThrow(try Configuration.validated(Data(Configuration.shippedJSON.utf8)))
    }
}
