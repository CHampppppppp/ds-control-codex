import XCTest
@testable import DSConfig

/// FILTER: the chain of filters in `config.json` — an old file reads as the empty chain and gains no block, what is
/// stored reads back the same, the reader and the share text agree with the page (`ui/src/filter/cases.json`), and
/// `dsctl filter …` does every step.
final class FilterConfigTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let cases: [String: Any] = {
        let data = try! Data(contentsOf: root.appendingPathComponent("ui/src/filter/cases.json"))
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }()

    func config(_ block: Any) throws -> Configuration {
        let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "filter": block])
        return try Configuration.validated(data)
    }
    /// A chain as the cases write it, for comparing (numbers as Doubles).
    func steps(_ list: Any?) -> [FilterStep] {
        ((list as? [[String: Any]]) ?? []).map { raw in
            FilterStep(id: raw["id"] as! String, params: raw.filter { $0.key != "id" }.mapValues { ($0 as! NSNumber).doubleValue })
        }
    }

    func testAFileWithoutAFilterHasTheEmptyChainAndStaysAsItWas() throws {
        let old = try Configuration.validated(Data(#"{"schemaVersion":1,"parameters":{"cursorSpeed":2100}}"#.utf8))
        XCTAssertEqual(old.filter, Configuration.Filter())
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: old.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertNil(written["filter"], "nothing chosen: the file gains no filter block")
        XCTAssertEqual(Configuration.shipped.filter, Configuration.Filter())
    }

    func testTheChainSurvivesARestart() throws {
        var c = Configuration.shipped
        c.filter.current = [FilterStep(id: "real"), FilterStep(id: "comic", params: ["ink": 2, "dots": 0.35])]
        c.filter.mine["night-comic"] = SavedChain(name: "夜里的漫画", chain: [FilterStep(id: "oil", params: ["swirl": 1])])
        for differencesOnly in [true, false] {
            let next = try Configuration.validated(c.encoded(differencesOnly: differencesOnly))
            XCTAssertEqual(next.filter, c.filter)
        }
        let text = String(decoding: try c.encoded(differencesOnly: true), as: UTF8.self)
        XCTAssertTrue(text.contains(#""ink" : 2"#) || text.contains(#""ink":2"#), "integers without a point: \(text)")
    }

    func testTheReaderAgreesWithThePage() throws {
        for entry in Self.cases["validBlocks"] as! [[String: Any]] {
            let c = try config(entry["block"]!)
            XCTAssertEqual(c.filter.current, steps(entry["current"]), "\(entry["block"]!)")
        }
        for entry in Self.cases["invalidBlocks"] as! [[String: Any]] {
            XCTAssertThrowsError(try config(entry["block"]!), entry["why"] as! String)
        }
    }

    func testTheShareTextIsThePages() throws {
        for entry in Self.cases["encode"] as! [[String: Any]] {
            let name = entry["name"] as! String, text = entry["text"] as! String, chain = steps(entry["chain"])
            XCTAssertEqual(FilterShare.encode(name: name, chain), text)
            let back = try FilterShare.decode(text)
            XCTAssertEqual(back.name, name); XCTAssertEqual(back.chain, chain)
        }
        for entry in Self.cases["invalidShare"] as! [[String: String]] {
            XCTAssertThrowsError(try FilterShare.decode(entry["text"]!), entry["text"]!) {
                XCTAssertEqual(($0 as? ThemeShare.Problem)?.key, entry["error"], entry["text"]!)
            }
        }
    }

    // MARK: dsctl

    func testDsctlDoesEveryStep() throws {
        let lab = CLILab()
        let list = lab.dsctl("filter")
        XCTAssertEqual(list.code, "OK", list.text)
        for id in FilterCatalog.ids { XCTAssertTrue(list.text.contains(id), list.text) }

        XCTAssertEqual(lab.dsctl("filter add real").code, "OK")
        let add = lab.dsctl("filter add comic ink=2 levels=4")
        XCTAssertEqual(add.code, "OK", add.text)
        XCTAssertTrue(add.text.contains("→"), add.text)
        XCTAssertEqual(lab.current.filter.current, [FilterStep(id: "real"), FilterStep(id: "comic", params: ["ink": 2, "levels": 4])])
        XCTAssertEqual(lab.dsctl("filter add hologram").code, "NO_FILTER")
        XCTAssertEqual(lab.dsctl("filter add comic ink=9").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("filter add comic size=2").code, "BAD_FIELD")

        XCTAssertEqual(lab.dsctl("filter set 2 dots 0.2").code, "OK")
        XCTAssertEqual(lab.dsctl("filter set real light 1").code, "OK", "a step by its filter too")
        XCTAssertEqual(lab.current.filter.current[0].params["light"], 1)
        XCTAssertEqual(lab.current.filter.current[1].params["dots"], 0.2)
        XCTAssertEqual(lab.dsctl("filter set 5 light 1").code, "NO_STEP")

        let save = lab.dsctl("filter save night-comic --name 夜里的漫画")
        XCTAssertEqual(save.code, "OK", save.text)
        XCTAssertEqual(lab.current.filter.mine["night-comic"]?.chain, lab.current.filter.current)
        XCTAssertEqual(lab.dsctl("filter save night-comic").code, "EXISTS")
        XCTAssertEqual(lab.dsctl("filter save Night").code, "BAD_NAME")

        XCTAssertEqual(lab.dsctl("filter remove 1").code, "OK")
        XCTAssertEqual(lab.current.filter.current.map(\.id), ["comic"])
        XCTAssertEqual(lab.dsctl("filter clear").code, "OK")
        XCTAssertEqual(lab.current.filter.current, [])

        XCTAssertEqual(lab.dsctl("filter use 夜里的漫画").code, "OK", "found by its name too")
        XCTAssertEqual(lab.current.filter.current.map(\.id), ["real", "comic"])

        let export = lab.dsctl("filter export night-comic")
        XCTAssertTrue(export.lines[0].hasPrefix("dsfilter:1/real:light=1+comic:"), export.text)
        let imported = lab.dsctl("filter import copy --file -", lines: export.lines)
        XCTAssertEqual(imported.code, "OK", imported.text)
        XCTAssertEqual(lab.current.filter.mine["copy"], lab.current.filter.mine["night-comic"])
        XCTAssertEqual(lab.dsctl("filter import other dsfilter:1/lowpoly/x").code, "BAD_TEXT")

        XCTAssertEqual(lab.dsctl("filter drop copy").code, "OK")
        XCTAssertNil(lab.current.filter.mine["copy"])
        XCTAssertEqual(lab.dsctl("filter drop copy").code, "NO_CHAIN")

        for _ in 0..<(FilterCatalog.chainMax - lab.current.filter.current.count) { XCTAssertEqual(lab.dsctl("filter add ascii").code, "OK") }
        XCTAssertEqual(lab.dsctl("filter add ascii").code, "FULL")
    }
}
