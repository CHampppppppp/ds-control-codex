import XCTest
@testable import DSConfig

/// AC-CLI (card rule 6): `docs/config-reference.md` is the validator's own tables, rendered. Regenerate with
/// `DS_WRITE_CONFIG_REFERENCE=1 swift test --filter ConfigReferenceTests`.
final class ConfigReferenceTests: XCTestCase {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/config-reference.md")

    func testReferenceMatchesTheValidator() throws {
        let rendered = SchemaReference.markdown + "\n"
        if ProcessInfo.processInfo.environment["DS_WRITE_CONFIG_REFERENCE"] == "1" { try Data(rendered.utf8).write(to: file) }
        let written = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(written, rendered, "docs/config-reference.md is out of date: DS_WRITE_CONFIG_REFERENCE=1 swift test --filter ConfigReferenceTests")
    }

    func testSchemaComesFromTheTables() throws {
        let schema = Schema.data
        XCTAssertEqual(Set(schema["rootKeys"] as! [String]), Configuration.rootKeys.subtracting(Configuration.localKeys).subtracting(Configuration.recordKeys))
        XCTAssertEqual(schema["recordKeys"] as? [String], ["writtenBy"])
        XCTAssertEqual(schema["safetyRules"] as? [String], SafetyRules.all.map(\.name))
        XCTAssertEqual(schema["addCollections"] as? [String], ConfigOp.collections)
        XCTAssertEqual((schema["ops"] as? [[String: Any]])?.compactMap { $0["op"] as? String }, ["set", "unset", "add", "remove", "rename"])
        let blocks = schema["blocks"] as! [[String: Any]]
        XCTAssertEqual(Set(blocks.compactMap { $0["key"] as? String }), Set(Configuration.blocks.map(\.key)).union(ToolHumanOnly.blocks))
        XCTAssertEqual(blocks.first { $0["key"] as? String == "agent" }?["humanOnly"] as? Bool, true)
        // Every example operation parses.
        for op in schema["ops"] as! [[String: Any]] {
            XCTAssertNoThrow(try ConfigOp(json: try JSONSerialization.jsonObject(with: Data((op["example"] as! String).utf8))))
        }
        XCTAssertThrowsError(try Schema.reply(root: "nope")) { XCTAssertEqual(($0 as? ConfigProblem)?.code, .unknownRef) }
        XCTAssertNotNil(try Schema.reply(root: "light")["schema"])
        XCTAssertNotNil(try Schema.reply(root: "ops")["schema"])
    }
}
