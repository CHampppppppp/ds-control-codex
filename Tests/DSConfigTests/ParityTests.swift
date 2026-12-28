import XCTest
@testable import DSConfig

/// AC-CORE: the library validates exactly as the App does. The same cases are checked in ds-padTests
/// (`ConfigParityTests`), with the App's own name tables loaded; both read `Tests/Fixtures/config-parity.json`.
final class ParityTests: XCTestCase {
    static func cases() throws -> [(name: String, data: Data, error: String?)] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/config-parity.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(root["cases"] as? [[String: Any]]).map { item in
            let config = item["config"]!
            let data = config as? String == "$shipped" ? Data(Configuration.shippedJSON.utf8) : try JSONSerialization.data(withJSONObject: config)
            return (item["name"] as! String, data, item["error"] as? String)
        }
    }
    static func result(_ data: Data) -> String? {
        do { _ = try Configuration.validated(data); return nil } catch { return (error as? Configuration.Invalid)?.field ?? String(describing: error) }
    }
    func testTheLibraryAloneGivesTheFixtureResults() throws {
        for item in try Self.cases() {
            if ProcessInfo.processInfo.environment["DS_PARITY_PRINT"] != nil { print("PARITY", item.name, Self.result(item.data) ?? "null") }
            XCTAssertEqual(Self.result(item.data), item.error, item.name)
        }
    }
}
