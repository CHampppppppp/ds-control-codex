import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-WHEEL: the `wheels` block and `apps.<id>.wheels` in `config.json`.
final class WheelConfigurationTests: XCTestCase {
    private let mainCells = #""wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}"#
    private func rejects(_ body: String, at path: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try Configuration.validated(Data(("{\"schemaVersion\":1," + body + "}").utf8)), body, file: file, line: line) { error in
            XCTAssertEqual(Configuration.fieldErrors(error).first?["path"], path, body, file: file, line: line)
        }
    }

    func testReadsWritesAndKeepsEverySetting() throws {
        let body = mainCells + ##","wheels":{"main":{"title":"常用 轮","confirm":"click","confirmKey":"square","sticks":"left","slots":6,"depth":3,"timing":{"pickAt":0.6,"clickTimeout":5},"look":{"color":"#ffcc00","opacity":0.8,"size":1.2,"border":2,"labels":"always","position":"center"}},"media":{"open":"gesture","slots":4,"cells":{"right":{"emoji":"⏭️","name":"下一首","action":"media_next"}}}}"##
        let config = ConfigFixture.value(body)
        let main = try XCTUnwrap(config.wheels.spec("main"))
        XCTAssertEqual(main.confirm, .click); XCTAssertEqual(main.confirmKey, .square); XCTAssertEqual(main.title, "常用 轮"); XCTAssertEqual(main.sticks, .left); XCTAssertEqual(main.depth, 3)
        XCTAssertEqual(main.timing.pickAt, 0.6); XCTAssertEqual(main.timing.noneUnder, 0.3); XCTAssertEqual(main.timing.clickTimeout, 5)
        XCTAssertEqual(main.look, .init(color: "#ffcc00", opacity: 0.8, size: 1.2, border: 2, labels: .always, position: .center))
        XCTAssertEqual(main.cells, config.wheel)                                                      // `wheel` is the main wheel's droplets
        XCTAssertEqual(config.wheels.cells("media")[.right]?.content, .action(.media_next))
        XCTAssertEqual(config.wheels.opener, "main")
        // Round trip, only differences written; the main droplets stay in `wheel`.
        let written = config.object(differencesOnly: true)
        let wheels = try XCTUnwrap(written["wheels"] as? [String: Any])
        XCTAssertNil((wheels["main"] as? [String: Any])?["cells"]); XCTAssertNotNil(written["wheel"])
        XCTAssertEqual((wheels["main"] as? [String: Any])?["timing"] as? [String: Double], ["pickAt": 0.6, "clickTimeout": 5])
        XCTAssertEqual(try Configuration.validated(config.encoded(differencesOnly: true)), config)
        XCTAssertEqual(try Configuration.validated(config.encoded()), config)
        XCTAssertEqual(try config.resettingGlobal().wheels, config.wheels)                            // 恢复默认 keeps the wheels
    }

    func testMainCellsMayAlsoBeWrittenUnderWheelsButNotTwice() {
        let config = ConfigFixture.value(#""wheels":{"main":{"cells":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}}}"#)
        XCTAssertEqual(config.wheel[.up]?.content, .action(.copy))
        rejects(mainCells + #","wheels":{"main":{"cells":{}}}"#, at: "$.wheels.main.cells")
    }

    func testAnAppReplacesDropletsAndKeepsTheRest() throws {
        let body = mainCells + #","apps":{"com.apple.Safari":{"wheels":{"main":{"cells":{"down":{"emoji":"🔖","name":"书签","action":"cmd_grave"}}}}}}"#
        let config = ConfigFixture.value(body)
        let safari = config.effective(for: "com.apple.Safari")
        XCTAssertEqual(safari.wheels.cells("main")[.up], config.wheel[.up])                             // Global's stays
        XCTAssertEqual(safari.wheels.cells("main")[.down]?.name, "书签")                                 // its own added
        XCTAssertNil(config.wheels.cells("main")[.down])                                                  // Global unchanged
        XCTAssertNil(config.effective(for: "com.apple.Finder").wheels.cells("main")[.down])
        // Written back as the thin diff only.
        let apps = try XCTUnwrap(config.object(differencesOnly: true)["apps"] as? [String: Any])
        let mine = try XCTUnwrap((apps["com.apple.Safari"] as? [String: Any])?["wheels"] as? [String: Any])
        XCTAssertEqual(Set(((mine["main"] as? [String: Any])?["cells"] as? [String: Any])?.keys ?? [:].keys), ["down"])
        XCTAssertEqual(try Configuration.validated(config.encoded(differencesOnly: true)), config)
    }

    func testAnAppMayOnlyChangeDropletsOfWheelsGlobalHas() {
        rejects(#""apps":{"com.apple.Safari":{"wheels":{"main":{"confirm":"click"}}}}"#, at: "$.apps.com.apple.Safari.wheels.main.confirm")
        rejects(#""apps":{"com.apple.Safari":{"wheels":{"nope":{"cells":{}}}}}"#, at: "$.apps.com.apple.Safari.wheels.nope")
        rejects(#""apps":{"com.apple.Safari":{"wheels":{"main":{"cells":{"left":{"emoji":"🚀","name":"x","action":"copy"}}}}}}"#,
                at: "$.apps.com.apple.Safari.wheels.main.cells.left")
    }

    func testOutOfRangeAndUnknownValuesRejectTheFile() {
        let cases: [(String, String)] = [
            (#""wheels":{"main":{"slots":5}}"#, "$.wheels.main.slots"),
            (#""wheels":{"main":{"depth":4}}"#, "$.wheels.main.depth"),
            (#""wheels":{"main":{"confirm":"tap"}}"#, "$.wheels.main.confirm"),
            (#""wheels":{"main":{"confirmKey":"options"}}"#, "$.wheels.main.confirmKey"),
            (#""wheels":{"main":{"title":""}}"#, "$.wheels.main.title"),
            (#""wheels":{"main":{"title":" 主轮"}}"#, "$.wheels.main.title"),
            (#""wheels":{"main":{"title":"一二三四五六七八九十一二三四五六七八九十一"}}"#, "$.wheels.main.title"),
            (#""wheels":{"main":{"sticks":"none"}}"#, "$.wheels.main.sticks"),
            (#""wheels":{"main":{"timing":{"pickAt":0.99}}}"#, "$.wheels.main.timing.pickAt"),
            (#""wheels":{"main":{"timing":{"pickAt":0.4,"noneUnder":0.45}}}"#, "$.wheels.main.timing.noneUnder"),
            (#""wheels":{"main":{"timing":{"clickTimeout":1}}}"#, "$.wheels.main.timing.clickTimeout"),
            (#""wheels":{"main":{"look":{"color":"red"}}}"#, "$.wheels.main.look.color"),
            (#""wheels":{"main":{"look":{"size":2}}}"#, "$.wheels.main.look.size"),
            (#""wheels":{"main":{"look":{"opacity":0.1}}}"#, "$.wheels.main.look.opacity"),
            (#""wheels":{"main":{"extra":1}}"#, "$.wheels.main.extra"),
            (#""wheels":{"Main":{}}"#, "$.wheels.Main"),
            (#""wheels":{"two":{"open":"triggers"}}"#, "$.wheels"),
            (#""wheels":{"one":{"cells":{"up":{"emoji":"🚀","name":"x","action":"user:没有"}}}}"#, "$.wheels.one.cells.up.action"),
            (#""wheels":{"one":{"depth":1,"cells":{"up":{"emoji":"📁","name":"x","folder":{}}}}}"#, "$.wheels.one.cells.up"),
            (#""wheels":{"one":{"cells":{"up":{"emoji":"🚀","image":"assets/wheel/a.png","name":"x","action":"copy"}}}}"#, "$.wheels.one.cells.up"),
            (#""wheels":{"one":{"cells":{"up":{"image":"../a.png","name":"x","action":"copy"}}}}"#, "$.wheels.one.cells.up.image"),
        ]
        for (body, path) in cases { rejects(body, at: path) }
        // Places a wheel does not have (its `slots` read first, wherever it is written).
        rejects(#""wheel":{"upRight":{"emoji":"🚀","name":"x","action":"copy"}},"wheels":{"main":{"slots":4}}"#, at: "$.wheel.upRight")
        rejects(#""wheels":{"one":{"cells":{"upRight":{"emoji":"🚀","name":"x","action":"copy"}},"slots":4}}"#, at: "$.wheels.one.cells.upRight")
        let nine = (0..<9).map { "\"w\($0)\":{}" }.joined(separator: ",")
        rejects("\"wheels\":{\(nine)}", at: "$.wheels")
        rejects(#""wheels":{"one":{"cells":{"up":{"emoji":"🚀","name":"x","action":"binding:1"}}}},"macros":{"binding:1":{"keyCodes":[56],"mode":"hold"}}"#,
                at: "$.wheels.one.cells.up.action")
    }

    func testFourAndEightPlacesTakeTheirOwnNames() {
        let config = ConfigFixture.value(#""wheel":{"right":{"emoji":"🚀","name":"右","action":"copy"},"left":{"emoji":"🚀","name":"左","action":"paste"}},"wheels":{"main":{"slots":4}}"#)
        XCTAssertEqual(Set(config.wheel.keys), [.right, .left])
        _ = ConfigFixture.value(#""wheels":{"main":{"slots":8},"grid":{"slots":8,"cells":{"upRight":{"emoji":"🚀","name":"x","action":"copy"},"right":{"emoji":"🚀","name":"y","action":"copy"}}}}"#)
    }

    func testAnImageIconIsAnAssetWithinItsLimits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wheel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = Assets.shared; Assets.shared = Assets(root: root); defer { Assets.shared = saved }
        let source = root.appendingPathComponent("My Icon!.svg")
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle r="4" cx="5" cy="5"/></svg>"#.utf8).write(to: source)
        let path = try WheelImages.importImage(source, into: Assets.shared)
        XCTAssertEqual(path, "assets/wheel/my-icon.svg")
        XCTAssertEqual(try WheelImages.importImage(source, into: Assets.shared), "assets/wheel/my-icon-1.svg")   // never overwrites
        let config = ConfigFixture.value(#""wheel":{"up":{"image":"assets/wheel/my-icon.svg","name":"图","action":"copy"}}"#)
        XCTAssertEqual(config.wheel[.up]?.image, path); XCTAssertNil(config.wheel[.up]?.symbol)
        XCTAssertEqual(try Configuration.validated(config.encoded(differencesOnly: true)), config)
        rejects(#""wheel":{"up":{"image":"assets/wheel/missing.png","name":"图","action":"copy"}}"#, at: "$.wheel.up.image")
        // A script in an SVG is refused on import.
        let bad = root.appendingPathComponent("bad.svg")
        try Data(#"<svg><script>x</script></svg>"#.utf8).write(to: bad)
        XCTAssertThrowsError(try WheelImages.importImage(bad, into: Assets.shared))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/wheel/bad.svg").path))
    }

}
