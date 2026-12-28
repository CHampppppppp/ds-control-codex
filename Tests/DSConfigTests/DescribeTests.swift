import XCTest
@testable import DSConfig

/// AC-CLI: `describe` and the gesture sentences, which the settings page says the same way (combos.ts).
final class DescribeTests: XCTestCase {
    struct Shared: Decodable { let language: String; let cases: [Case]; struct Case: Decodable { let key, sentence, label: String } }

    func testGestureSentencesMatchThePage() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/gesture-sentences.json")
        let shared = try JSONDecoder().decode(Shared.self, from: Data(contentsOf: url))
        XCTAssertEqual(shared.language, "zh-Hans")
        XCTAssertGreaterThan(shared.cases.count, 10)
        for item in shared.cases {
            XCTAssertEqual(DescribeGesture.sentence(item.key), item.sentence, item.key)
            XCTAssertEqual(DescribeGesture.label(item.key), item.label, item.key)
        }
    }

    func testFactsInPlainWords() throws {
        let c = Configuration.shipped
        let cross = try Describe.lines(.slot(profile: "default", slot: "cross", macro: false), in: c)
        XCTAssertEqual(cross.count, 1)
        XCTAssertTrue(cross[0].contains("鼠标左键"), cross[0])
        let global = try Describe.lines(.profile("default"), in: c)
        XCTAssertTrue(global[0].hasPrefix("全局"))
        let gestures = c.input.gestures.keys.map(\.key)
        let held = try XCTUnwrap(gestures.first { $0.contains("@") })
        let line = try Describe.lines(.gesture(held), in: c)[0]
        XCTAssertTrue(line.contains("秒") && line.contains("："), line)
        XCTAssertThrowsError(try Describe.lines(.macro("user:none"), in: c))
    }

    func testDescribeFollowsTheRequestedLanguage() throws {
        let c = Configuration.shipped
        let lines = L10n.using("zh-Hans") { try? Describe.lines(.setting(["light", "enabled"]), in: c) }
        XCTAssertEqual(lines?.count, 1)
    }
}
