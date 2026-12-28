import XCTest
@testable import DSConfig

/// TASTE-105: the theme in `config.json` — old files read as 晴空, what is stored reads back the same after a restart,
/// the reader refuses what the page could not wear, and `dsctl theme …` does every step the 主题 page does.
final class ThemeConfigTests: XCTestCase {
    static let mine = ##"{"name":"夜里的桌子","shape":"para","angle":-8,"tex":"glow","colors":{"paper":"#020509","ink":"#ddf7ff","slab":"#19e3ff","acid":"#19e3ff","alert":"#ff7a1a"}}"##

    func config(_ theme: String) throws -> Configuration {
        try Configuration.validated(Data(##"{"schemaVersion":1,"theme":\##(theme)}"##.utf8))
    }

    func testAFileWithoutAThemeWearsClearSkyAndStaysAsItWas() throws {
        let old = try Configuration.validated(Data(#"{"schemaVersion":1,"parameters":{"cursorSpeed":2100}}"#.utf8))
        XCTAssertEqual(old.theme.current, "clearSky")
        XCTAssertTrue(old.theme.mine.isEmpty)
        XCTAssertEqual(old.theme.currentLook, ThemePresets.look("clearSky"))
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: old.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertNil(written["theme"], "nothing chosen: the file gains no theme block")
        XCTAssertEqual(Configuration.shipped.theme, Configuration.Theme())
    }

    /// REFIT (2026-12-05): the trapezoids are gone. A file or a shared text that names one still reads, as a parallelogram.
    func testAThemeSavedWithATrapezoidReadsAsAParallelogram() throws {
        for past in ["trap", "inv"] {
            let old = Self.mine.replacingOccurrences(of: #""shape":"para""#, with: "\"shape\":\"\(past)\"")
            let c = try config(##"{"current":"night-desk","mine":{"night-desk":\##(old)}}"##)
            XCTAssertEqual(c.theme.mine["night-desk"]?.shape, "para", past)
            XCTAssertEqual(try ThemeShare.decode("dstheme:1/\(past)/6/holo/0a0f14-d5e6ee-6fd3f0-ffb23e-ff5a3c/雾岸").look.shape, "para", past)
        }
        XCTAssertEqual(ThemeLook.shapes, ["para"])
        XCTAssertTrue(ThemePresets.all.allSatisfy { $0.look.shape == "para" })
    }

    /// Acceptance: the theme is still there after a restart — what is written is what the next launch reads.
    func testTheThemeSurvivesARestart() throws {
        var c = Configuration.shipped
        c.theme.mine["night-desk"] = try ThemeLook.parse(object: try JSONSerialization.jsonObject(with: Data(Self.mine.utf8)), named: true)
        c.theme.current = "night-desk"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("theme-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        for differencesOnly in [true, false] {
            try c.encoded(differencesOnly: differencesOnly).write(to: file)
            let next = try Configuration.validated(Data(contentsOf: file))
            XCTAssertEqual(next.theme, c.theme)
            XCTAssertEqual(next.theme.currentLook.tex, "glow")
            XCTAssertEqual(next.theme.currentLook.angle, -8)
        }
        c.theme.current = "grid"
        try c.encoded(differencesOnly: true).write(to: file)
        XCTAssertEqual(try Configuration.validated(Data(contentsOf: file)).theme.current, "grid")
    }

    func testTheReaderRefusesWhatCannotBeWorn() throws {
        XCTAssertEqual(try config(#"{"current":"grid"}"#).theme.current, "grid")
        for bad in [
            #"{"current":"nope"}"#,                               // no such theme
            #"{"current":"Grid"}"#,                               // ids are exact
            ##"{"mine":{"grid":\##(Self.mine)}}"##,                  // a preset's id
            ##"{"mine":{"Night":\##(Self.mine)}}"##,                 // upper case
            #"{"mine":{"x":{"name":"x","shape":"para","angle":0,"tex":"flat"}}}"#,   // no colours
            ##"{"mine":{"x":{"name":"x","shape":"round","angle":0,"tex":"flat","colors":{"paper":"#ffffff","ink":"#000000","slab":"#0062f2","acid":"#d4ff2a","alert":"#ff4b26"}}}}"##,
            ##"{"mine":{"x":{"name":"x","shape":"para","angle":30,"tex":"flat","colors":{"paper":"#ffffff","ink":"#000000","slab":"#0062f2","acid":"#d4ff2a","alert":"#ff4b26"}}}}"##,
            ##"{"mine":{"x":{"name":"x","shape":"para","angle":0,"tex":"flat","colors":{"paper":"#FFFFFF","ink":"#000000","slab":"#0062f2","acid":"#d4ff2a","alert":"#ff4b26"}}}}"##,
            ##"{"mine":{"x":{"name":" x","shape":"para","angle":0,"tex":"flat","colors":{"paper":"#ffffff","ink":"#000000","slab":"#0062f2","acid":"#d4ff2a","alert":"#ff4b26"}}}}"##,
            ##"{"mine":{"x":{"name":"x","shape":"para","angle":0,"tex":"flat","extra":1,"colors":{"paper":"#ffffff","ink":"#000000","slab":"#0062f2","acid":"#d4ff2a","alert":"#ff4b26"}}}}"##,
            #"{"look":"grid"}"#,
        ] {
            XCTAssertThrowsError(try config(bad), bad)
        }
    }

    /// 警 is held the way `holdAlert` in `ui/src/theme/model.ts` holds it (values from the page's function).
    func testAlertIsHeldLikeThePageHoldsIt() {
        XCTAssertEqual(ThemeColor.holdAlert(paper: "#ffffff", alert: "#ffff00"), "#9a9a00")
        XCTAssertEqual(ThemeColor.holdAlert(paper: "#0b1026", alert: "#1a1a40"), "#5e5e79")
        XCTAssertEqual(ThemeColor.holdAlert(paper: "#f1efe4", alert: "#ffd0d0"), "#a08383")
        XCTAssertEqual(ThemeColor.holdAlert(paper: "#020509", alert: "#020509"), "#5a5b5e")
        XCTAssertEqual(ThemeColor.holdAlert(paper: "#ffffff", alert: "#ff4b26"), "#ff4b26", "already above the floor: unchanged")
        for preset in ThemePresets.all { XCTAssertGreaterThanOrEqual(ThemeColor.contrast(preset.look.held.colors["alert"]!, preset.look.colors["paper"]!), 3, preset.id) }
    }

    // MARK: Share text (TASTE-603)

    /// The same texts as `shared` and `bad` in `ui/src/theme/share.test.tsx`: the page and dsctl read each other's.
    func testShareTextIsThePages() throws {
        let fog = ThemeLook(name: "雾 / 夜", shape: "para", angle: -6.5, tex: "holo",
                            colors: ["paper": "#0a0f14", "ink": "#d5e6ee", "slab": "#6fd3f0", "acid": "#ffb23e", "alert": "#ff5a3c"])
        var sky = ThemePresets.default.look; sky.name = "晴空"
        for (text, look) in [("dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/晴空", sky), ("dstheme:1/para/-6.5/holo/0a0f14-d5e6ee-6fd3f0-ffb23e-ff5a3c/雾 / 夜", fog)] {
            XCTAssertEqual(ThemeShare.encode(name: look.name, look), text)
            let back = try ThemeShare.decode(text)
            XCTAssertEqual(back.name, look.name); XCTAssertEqual(back.look, look)
        }
        let bad: [(String, String)] = [
            (#"{"shape":"para"}"#, "theme.share.prefix.error"),
            ("dstheme:2/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x", "theme.share.version.error"),
            ("dstheme:1/para/12/flat", "theme.share.parts.error"),
            ("dstheme:1/round/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x", "theme.share.shape.error"),
            ("dstheme:1/para/25/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x", "theme.share.angle.error"),
            ("dstheme:1/para/abc/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x", "theme.share.angle.error"),
            ("dstheme:1/para/12/shiny/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x", "theme.share.tex.error"),
            ("dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a/x", "theme.share.colors.error"),
            ("dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b2g/x", "theme.share.colors.error"),
            ("dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/", "theme.share.name.error"),
            ("dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/" + String(repeating: "长", count: 25), "theme.share.name.error"),
        ]
        for (text, key) in bad {
            XCTAssertThrowsError(try ThemeShare.decode(text), text) { XCTAssertEqual(($0 as? ThemeShare.Problem)?.key, key, text) }
        }
    }

    func testDsctlExportThenImportKeepsAllEightValues() throws {
        let lab = CLILab()
        for preset in ThemePresets.all {
            let export = lab.dsctl("theme export \(preset.id)")
            XCTAssertEqual(export.lines.count, 1)
            XCTAssertTrue(export.lines[0].hasPrefix("dstheme:1/"), export.text)
            let id = "copy-" + preset.id.lowercased()
            let imported = lab.dsctl("theme import \(id) --file -", lines: export.lines)
            XCTAssertEqual(imported.code, "OK", imported.text)
            var back = try XCTUnwrap(lab.current.theme.mine[id]); back.name = ""
            XCTAssertEqual(back, preset.look.held, preset.id)
        }
        let inline = lab.dsctl("theme import pasted dstheme:1/inv/-3/glow/ffffff-0b1026-0062f2-d4ff2a-ffffff/白上白")
        XCTAssertEqual(inline.code, "OK", inline.text)
        XCTAssertEqual(lab.current.theme.mine["pasted"]?.name, "白上白")
        XCTAssertGreaterThanOrEqual(ThemeColor.contrast(lab.current.theme.mine["pasted"]!.colors["alert"]!, "#ffffff"), 3, "警 held, as the page holds it")
        let refused = lab.dsctl("theme import other dstheme:1/para/25/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x")
        XCTAssertEqual(refused.code, "BAD_TEXT")
        XCTAssertTrue(refused.text.contains("25"), refused.text)
    }

    // MARK: dsctl

    /// R3-10: wearing each preset and one of the player's own, every native place that names the theme (the config's
    /// `currentName`, `dsctl theme`'s 「正在用」 line and its data, `dsctl theme show`) says that theme's name.
    func testEveryPlaceNamesTheThemeBeingWorn() throws {
        let lab = CLILab()
        XCTAssertEqual(lab.dsctl("theme copy grid night-desk --name 夜里的桌子").code, "OK")
        for id in ThemePresets.ids + ["night-desk"] {
            XCTAssertTrue(["OK", "UNCHANGED"].contains(lab.dsctl("theme use \(id)").code), id)
            let name = id == "night-desk" ? "夜里的桌子" : ThemePresets.all.first { $0.id == id }!.name
            XCTAssertEqual(lab.current.theme.currentName, name, id)
            // dsctl answers in the request's language: its name for the theme is the one its own list gives that id.
            let list = lab.dsctl("theme")
            let listed = (list.data["presets"] as? [[String: String]] ?? []) + (list.data["mine"] as? [[String: String]] ?? [])
            let said = try XCTUnwrap(listed.first { $0["id"] == id }?["name"], id)
            if id == "night-desk" { XCTAssertEqual(said, "夜里的桌子") }
            XCTAssertEqual(list.data["currentName"] as? String, said, id)
            XCTAssertTrue(list.text.contains("\(said) (\(id))") || list.text.contains("\(said)（\(id)）"), list.text)
            XCTAssertEqual(lab.dsctl("theme show").data["name"] as? String, said, id)
        }
        XCTAssertEqual(Configuration.Theme().name("nobody"), "nobody", "an unknown id is shown as it is")
    }

    func testDsctlDoesEveryStepOfTheThemePage() throws {
        let lab = CLILab()
        let list = lab.dsctl("theme")
        XCTAssertEqual(list.code, "OK", list.text)
        XCTAssertTrue(list.text.contains("▶ clearSky"), list.text)
        XCTAssertTrue(list.text.contains("grid"), list.text)
        XCTAssertEqual(list.data["current"] as? String, "clearSky")

        let show = lab.dsctl("theme show grid")
        XCTAssertTrue(show.text.contains("#19e3ff") && show.text.contains("glow") && show.text.contains("16°"), show.text)
        XCTAssertTrue(show.text.contains("theme copy grid"), "a preset points to copy: \(show.text)")

        let use = lab.dsctl("theme use grid")
        XCTAssertEqual(use.code, "OK", use.text)
        XCTAssertTrue(use.text.contains("→"), use.text)
        XCTAssertEqual(lab.current.theme.current, "grid")

        XCTAssertEqual(lab.dsctl("theme set grid alert #ff0000").code, "READ_ONLY", "presets do not change")
        XCTAssertEqual(lab.dsctl("theme copy grid clearSky").code, "BAD_NAME")

        let copy = lab.dsctl("theme copy grid night-desk --name 夜里的桌子")
        XCTAssertEqual(copy.code, "OK", copy.text)
        XCTAssertEqual(lab.current.theme.mine["night-desk"]?.name, "夜里的桌子")
        XCTAssertEqual(lab.current.theme.mine["night-desk"]?.colors, ThemePresets.look("grid")?.colors)
        XCTAssertEqual(lab.dsctl("theme copy grid night-desk").code, "EXISTS")

        XCTAssertEqual(lab.dsctl("theme set night-desk angle -6").code, "OK")
        XCTAssertEqual(lab.dsctl("theme set 夜里的桌子 tex holo").code, "OK", "found by its name too")
        XCTAssertEqual(lab.dsctl("theme set night-desk shape para").code, "BAD_FIELD", "the shape is not a choice: always a parallelogram")
        XCTAssertEqual(lab.dsctl("theme set night-desk ink EEF2FF").code, "OK")
        XCTAssertEqual(lab.current.theme.mine["night-desk"]?.colors["ink"], "#eef2ff")
        XCTAssertEqual(lab.dsctl("theme set night-desk angle 40").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("theme set night-desk tex shiny").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("theme set night-desk glow on").code, "BAD_FIELD")

        // 警 too close to 底 is held at the floor, and the reply says so.
        let held = lab.dsctl("theme set night-desk alert #020509")
        XCTAssertEqual(held.code, "OK", held.text)
        XCTAssertTrue(held.text.contains("#5a5b5e"), held.text)
        XCTAssertEqual(lab.current.theme.mine["night-desk"]?.colors["alert"], "#5a5b5e")

        XCTAssertEqual(lab.dsctl("theme rename night-desk --name 桌面").code, "OK")
        XCTAssertEqual(lab.current.theme.mine["night-desk"]?.name, "桌面")

        let export = lab.dsctl("theme export night-desk")
        XCTAssertEqual(export.code, "OK", export.text)
        let imported = lab.dsctl("theme import desk-two --file -", lines: export.lines)
        XCTAssertEqual(imported.code, "OK", imported.text)
        XCTAssertEqual(lab.current.theme.mine["night-desk"]?.from, "grid", "a copy remembers where it came from (TASTE-602 恢复)")
        var two = try XCTUnwrap(lab.current.theme.mine["desk-two"]); two.name = "桌面"; two.from = "grid"
        XCTAssertEqual(two, lab.current.theme.mine["night-desk"])
        XCTAssertEqual(lab.dsctl("theme import desk-three --file -", lines: ["{\"shape\":\"para\"}"]).code, "BAD_TEXT")

        XCTAssertEqual(lab.dsctl("theme use night-desk").code, "OK")
        let removed = lab.dsctl("theme remove night-desk")
        XCTAssertEqual(removed.code, "OK", removed.text)
        XCTAssertNil(lab.current.theme.mine["night-desk"])
        XCTAssertEqual(lab.current.theme.current, "clearSky", "removing the worn theme puts 晴空 back on")
        XCTAssertEqual(lab.dsctl("theme remove grid").code, "READ_ONLY")
        XCTAssertEqual(lab.dsctl("theme use nothing").code, "NO_THEME")
    }
}
