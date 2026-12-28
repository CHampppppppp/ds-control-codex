import XCTest
@testable import DSConfig

/// FEEL-OWNER: every table says whom it belongs to, and what belongs to something goes with it.
final class BelongingsTests: XCTestCase {
    func testEveryTableSaysWhomItBelongsTo() throws {
        let known = Set(Belongings.rows.map(\.path))
        for table in SchemaV2.appKeyed where table.first != "trash" {
            XCTAssertTrue(known.contains(table), "\(table.joined(separator: ".")): keyed by App; give it a row in Belongings.rows")
        }
        // Whatever sounds, lights or resists and is not one plain setting.
        for row in CLIAttributes.rows where row.file == .config && ["haptics", "triggerEffects", "triggerUses", "light", "reminders"].contains(row.pattern[0]) {
            if case .setting = row.owner { continue }
            XCTAssertTrue(known.contains(row.pattern), "\(row.dotted): give it a row in Belongings.rows")
        }
        let file = try cases()
        XCTAssertEqual(Belongings.rows.map { [$0.path.joined(separator: "."), $0.owner.rawValue] },
                       (file["belongings"] as! [[String: String]]).map { [$0["path"]!, $0["owner"]!] }, "the page's list: ui/src/core/belongings.ts")
    }

    func testWhatBelongsToSomethingGoesWithIt() throws {
        for test in try cases()["letGo"] as! [[String: Any]] {
            func config(_ key: String) throws -> Configuration { try Configuration.validated(JSONSerialization.data(withJSONObject: test[key]!)) }
            let next = try Configuration.following(from: config("before"), to: config("after")).next, name = test["name"] as! String
            XCTAssertEqual(next.light.apps.keys.sorted(), test["light"] as! [String], name)
            XCTAssertEqual(next.macros.keys.filter { $0.hasPrefix("binding:") }.sorted(), test["macros"] as! [String], name)
        }
    }

    private func cases() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: CLIFeelsTests.cases)) as! [String: Any]
    }
}
