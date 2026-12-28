import DSConfig
import XCTest
@testable import DSTesting
@testable import ds_pad

/// ST-05 (STAGE acceptance T4–T6), the native half: one theme written by the page's own commands (`saveTheme`, `useTheme`),
/// read by `dsctl`, by config.json after a restart and by the native windows' payload; a refused write or a broken file
/// changes nothing. The page's half is ui/src/theme/themeData.test.tsx.
final class ThemeRoundTripTests: XCTestCase {
    static let desk: [String: Any] = ["name": "桌面 / 夜", "shape": "trap", "angle": -6.5, "tex": "holo", "from": "fogCoast",
        "colors": ["paper": "#0a0f14", "ink": "#d5e6ee", "slab": "#6fd3f0", "acid": "#ffb23e", "alert": "#ff5a3c"]]

    private func bridge(_ rig: AppRig) -> PageBridge {
        PageHost.bridge(store: rig.store, runtime: rig.connection.runtime,
                  refresher: ConnectionRefresher(runtime: rig.connection.runtime, store: rig.store, scheduler: rig.connection.clock.scheduler),
                  logs: rig.dir)
    }
    /// The page's message, as the bridge hands it to the command table.
    private func send(_ bridge: PageBridge, _ rig: AppRig, _ type: String, _ payload: [String: Any]) throws -> (ok: Bool, result: [String: Any]) {
        // XP-207: the command table is DSRuntime's `PageBridge`; the page's message goes in as the page sends it.
        var answer: (Bool, [String: Any])?
        let message = try JSONSerialization.data(withJSONObject: ["version": 1, "id": "a", "type": type, "payload": payload])
        bridge.receive(message, mainFrame: true, origin: try XCTUnwrap(URL(string: "dscontrol://app"))) { data in
            let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            answer = (reply["ok"] as? Bool ?? false, (reply["result"] ?? reply["error"]) as? [String: Any] ?? [:])
        }
        rig.spin(until: { answer != nil })
        return try XCTUnwrap(answer)
    }

    func testOneThemeReadsTheSameFromThePageDsctlTheFileAndNativeWindows() throws {
        let rig = try AppRig(watch: false); defer { rig.close() }
        let bridge = bridge(rig)
        XCTAssertTrue(try send(bridge, rig, "saveTheme", ["id": "mine-1", "theme": Self.desk]).ok)
        XCTAssertEqual(rig.running.theme.current, "clearSky", "saving wears nothing")
        XCTAssertTrue(try send(bridge, rig, "useTheme", ["id": "mine-1"]).ok)
        let look = try XCTUnwrap(rig.running.theme.mine["mine-1"])
        XCTAssertEqual(look.shape, "para"); XCTAssertEqual(look.angle, -6.5); XCTAssertEqual(look.tex, "holo"); XCTAssertEqual(look.from, "fogCoast")

        // The next launch reads the file: the same theme, worn.
        let next = try Configuration.validated(Data(contentsOf: rig.config))
        XCTAssertEqual(next.theme, rig.running.theme)
        XCTAssertEqual(next.theme.currentLook, look)

        // dsctl says the same text the page shares, and its change is what the page's envelope then carries.
        let export = try rig.dsctl("theme", "export", "mine-1")
        XCTAssertTrue(describe(export).contains("0a0f14-d5e6ee-6fd3f0-ffb23e-ff5a3c"), describe(export))
        XCTAssertEqual(ThemeShare.encode(name: look.name, look), "dstheme:1/para/-6.5/holo/0a0f14-d5e6ee-6fd3f0-ffb23e-ff5a3c/桌面 / 夜")
        _ = try rig.dsctl("theme", "set", "mine-1", "angle", "9")
        XCTAssertEqual(rig.running.theme.mine["mine-1"]?.angle, 9)
        let config = try XCTUnwrap(bridge.configuration["config"] as? [String: Any])
        let mine = try XCTUnwrap((config["theme"] as? [String: Any])?["mine"] as? [String: [String: Any]])
        XCTAssertEqual(mine["mine-1"]?["angle"] as? Int, 9)
        XCTAssertEqual(mine["mine-1"]?["name"] as? String, "桌面 / 夜")
        XCTAssertEqual(mine["mine-1"]?["from"] as? String, "fogCoast")
    }

    func testARefusedWriteAndABrokenFileLeaveTheThemesAlone() throws {
        let rig = try AppRig(); defer { rig.close() }
        let bridge = bridge(rig)
        XCTAssertTrue(try send(bridge, rig, "saveTheme", ["id": "mine-1", "theme": Self.desk]).ok)
        XCTAssertTrue(try send(bridge, rig, "useTheme", ["id": "mine-1"]).ok)
        let kept = rig.running.theme
        func bad(_ change: (inout [String: Any]) -> Void) -> [String: Any] { var theme = Self.desk; change(&theme); return theme }
        for (id, theme) in [("mine-1", bad { $0["angle"] = 44 }), ("mine-1", bad { $0["tex"] = "shiny" }), ("mine-1", bad { $0["colors"] = nil }),
                            ("mine-1", bad { $0["name"] = " " }), ("grid", Self.desk), ("Mine", Self.desk)] {
            let answer = try send(bridge, rig, "saveTheme", ["id": id, "theme": theme])
            XCTAssertFalse(answer.ok, id)
            XCTAssertFalse((answer.result["message"] as? String ?? "").isEmpty, "said why")
        }
        XCTAssertFalse(try send(bridge, rig, "useTheme", ["id": "nope"]).ok)
        XCTAssertEqual(rig.running.theme, kept)

        // One wrong value in the file: never applied, the reason names the field, what was worn stays worn.
        let text = try XCTUnwrap(rig.fileText)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        var theme = try XCTUnwrap(root["theme"] as? [String: Any]), mine = try XCTUnwrap(theme["mine"] as? [String: Any]), look = try XCTUnwrap(mine["mine-1"] as? [String: Any])
        look["angle"] = 90; mine["mine-1"] = look; theme["mine"] = mine
        var broken = root; broken["theme"] = theme
        try rig.writeFile(String(decoding: JSONSerialization.data(withJSONObject: broken), as: UTF8.self))
        XCTAssertEqual(rig.running.theme, kept)
        let change = try XCTUnwrap(rig.store.status().lastExternalChange)
        XCTAssertFalse(change.accepted)
        XCTAssertEqual(change.problems.first?.path, "theme.mine.mine-1.angle")
    }

    func testTheThirtyThirdIsRefusedAndAnExistingOneStillSaves() throws {
        var start = Configuration.shipped
        let look = try ThemeLook.parse(object: Self.desk, named: true)
        for n in 1...Configuration.Theme.maxMine - 1 { start.theme.mine["mine-\(n)"] = look }
        let rig = try AppRig(start: start, watch: false); defer { rig.close() }
        let bridge = bridge(rig)
        XCTAssertTrue(try send(bridge, rig, "saveTheme", ["id": "mine-32", "theme": Self.desk]).ok, "the 32nd")
        let refused = try send(bridge, rig, "saveTheme", ["id": "mine-33", "theme": Self.desk])
        XCTAssertFalse(refused.ok); XCTAssertTrue((refused.result["message"] as? String ?? "").contains("32"))
        var renamed = Self.desk; renamed["name"] = "改过"
        XCTAssertTrue(try send(bridge, rig, "saveTheme", ["id": "mine-32", "theme": renamed]).ok)
        XCTAssertEqual(rig.running.theme.mine.count, 32); XCTAssertEqual(rig.running.theme.mine["mine-32"]?.name, "改过")
        // Removing the one worn puts 晴空 back on.
        XCTAssertTrue(try send(bridge, rig, "useTheme", ["id": "mine-5"]).ok)
        XCTAssertTrue(try send(bridge, rig, "saveTheme", ["id": "mine-5", "theme": NSNull()]).ok)
        XCTAssertEqual(rig.running.theme.current, "clearSky"); XCTAssertNil(rig.running.theme.mine["mine-5"])
    }
}
