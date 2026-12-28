import XCTest
@testable import DSConfig

/// TASTE-103: native code has the scale from the one source, and reads exactly what the page sends for a theme.
final class DerivedThemeTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// ui/src/theme/scale.json, flattened the way ThemeScale.entries names it (`text.option`, `space.0`…).
    private func scaleJSON() throws -> [String: Double] {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("ui/src/theme/scale.json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var flat: [String: Double] = [:]
        for (group, value) in object where group != "$comment" {
            if let table = value as? [String: NSNumber] { for (name, number) in table { flat["\(group).\(name)"] = number.doubleValue } }
            else if let list = value as? [NSNumber] { for (i, number) in list.enumerated() { flat["\(group).\(i)"] = number.doubleValue } }
            else { XCTFail("scale.json: \(group) is neither a table nor a list") }
        }
        return flat
    }

    func testScaleIsGeneratedFromTheOneSource() throws {
        let generated = Dictionary(uniqueKeysWithValues: ThemeScale.entries.map { ($0.path, $0.value) })
        XCTAssertEqual(generated, try scaleJSON(), "Sources/DSConfig/ThemeScale.swift is stale: run `node scripts/gen-theme.mjs`")
        XCTAssertEqual(ThemeScale.Text.option, generated["text.option"])
        XCTAssertEqual(ThemeScale.Height.option, generated["height.option"])
        XCTAssertEqual(ThemeScale.Motion.page, generated["motion.page"])
        XCTAssertEqual(ThemeScale.space, (0..<ThemeScale.space.count).map { generated["space.\($0)"]! })
    }

    func testColourRolesAreTheOnesThePagePutsOnTheRoot() throws {
        let apply = try String(contentsOf: Self.root.appendingPathComponent("ui/src/theme/apply.ts"), encoding: .utf8)
        let start = try XCTUnwrap(apply.range(of: "export const colorKeys"))
        let open = try XCTUnwrap(apply.range(of: "= [", range: start.upperBound..<apply.endIndex))
        let close = try XCTUnwrap(apply.range(of: "]", range: open.upperBound..<apply.endIndex))
        let list = String(apply[open.upperBound..<close.lowerBound])
        let keys = list.components(separatedBy: "'").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        XCTAssertEqual(ThemeColorRole.allCases.map(\.rawValue), keys)
    }

    /// Tests/Fixtures/theme-shown.json is what the page sends for each preset (ui/src/theme/native.test.ts keeps it current).
    private func shown() throws -> [[String: Any]] {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Tests/Fixtures/theme-shown.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    func testReadsWhatThePageSendsForEveryPreset() throws {
        let all = try shown()
        XCTAssertEqual(all.count, 7)
        for entry in all {
            let id = entry["id"] as! String
            let theme = try XCTUnwrap(DerivedTheme(theme: entry["theme"], derived: entry["derived"]), id)
            let derived = entry["derived"] as! [String: Any]
            XCTAssertEqual(theme.dark, derived["dark"] as? Bool, id)
            XCTAssertEqual(theme.texture.rawValue, derived["tex"] as? String, id)
            for role in ThemeColorRole.allCases {
                XCTAssertEqual(theme[role], DerivedTheme.RGBA(css: derived[role.rawValue] as! String), "\(id) \(role)")
            }
            let source = try XCTUnwrap(JSONSerialization.jsonObject(with: theme.source) as? NSDictionary)
            XCTAssertEqual(source, entry["theme"] as? NSDictionary, id)
        }
        let clearSky = try XCTUnwrap(all.first { $0["id"] as? String == "clearSky" })
        let sky = try XCTUnwrap(DerivedTheme(theme: clearSky["theme"], derived: clearSky["derived"]))
        XCTAssertEqual(sky[.slab], .init(red: 0, green: 0x62 / 255, blue: 0xf2 / 255))
        XCTAssertFalse(sky.dark)
    }

    func testParsesTheThreeColourForms() {
        XCTAssertEqual(DerivedTheme.RGBA(css: "#FF0080"), .init(red: 1, green: 0, blue: 128 / 255))
        XCTAssertEqual(DerivedTheme.RGBA(css: "rgba(255,0,51,0.6)"), .init(red: 1, green: 0, blue: 0.2, alpha: 0.6))
        XCTAssertEqual(DerivedTheme.RGBA(css: "transparent"), .clear)
        for bad in ["#fff", "#gggggg", "rgb(1,2,3)", "rgba(256,0,0,1)", "rgba(1,2,3,1.5)", "rgba(1,2,3)", "red", ""] {
            XCTAssertNil(DerivedTheme.RGBA(css: bad), bad)
        }
    }

    func testRefusesAnIncompleteOrMalformedTheme() throws {
        let entry = try XCTUnwrap(shown().first)
        let theme = entry["theme"] as! [String: Any], derived = entry["derived"] as! [String: Any]
        XCTAssertNotNil(DerivedTheme(theme: theme, derived: derived))
        var missing = derived; missing["onSlab"] = nil
        XCTAssertNil(DerivedTheme(theme: theme, derived: missing))
        var badColour = derived; badColour["slab"] = "blue"
        XCTAssertNil(DerivedTheme(theme: theme, derived: badColour))
        var numberDark = derived; numberDark["dark"] = 1
        XCTAssertNil(DerivedTheme(theme: theme, derived: numberDark))
        var otherTexture = derived; otherTexture["tex"] = "glow"
        XCTAssertNil(DerivedTheme(theme: theme, derived: otherTexture), "derived and theme disagree on the texture")
        var steep = theme; steep["angle"] = 45
        XCTAssertNil(DerivedTheme(theme: steep, derived: derived))
        var extra = theme; extra["name"] = "x"
        XCTAssertNil(DerivedTheme(theme: extra, derived: derived))
        XCTAssertNil(DerivedTheme(theme: nil, derived: derived))
    }
}
