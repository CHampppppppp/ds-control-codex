import XCTest
@testable import DSConfig

/// TASTE-605: the light bar follows the theme (`light.followTheme`). With it off, everything reads, writes and shows as
/// before. PF-02: a Profile no longer puts on a theme of its own; an older file that has one reads and drops it.
final class ThemeFollowTests: XCTestCase {
    static let chrome = "com.google.Chrome"
    func config(_ json: String) throws -> Configuration { try Configuration.validated(Data(json.utf8)) }

    // MARK: Off = unchanged

    func testOffChangesNothing() throws {
        let plain = try config(#"{"schemaVersion":1,"apps":{"com.google.Chrome":{"base":{"circle":"copy"}}}}"#)
        XCTAssertFalse(plain.light.followTheme)
        XCTAssertNil(plain.themeLight(), "the switch off: the light bar has no theme colour")
        // The file is written exactly as before: no `followTheme`, no `theme` in a Profile.
        let before = ##"{"schemaVersion":1,"apps":{"com.google.Chrome":{"base":{"circle":"copy"}}},"light":{"apps":{"com.google.Chrome":{"normal":"#ff0000"}}}}"##
        let c = try config(before)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: c.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertNil((written["light"] as? [String: Any])?["followTheme"])
        XCTAssertNil(((written["apps"] as? [String: Any])?[Self.chrome] as? [String: Any])?["theme"])
        XCTAssertEqual(try Configuration.validated(c.encoded(differencesOnly: true)), c)
        // The light's looks are the same with or without a theme colour handed in, while the switch is off.
        for name in ConfigNames.shipped.lightPriority {
            XCTAssertEqual(c.light.look(name, app: Self.chrome, theme: LightRGB(1, 0, 1)), c.light.look(name, app: Self.chrome), name)
        }
    }

    // MARK: The light bar follows the theme

    func testTheLightBarTakesTheWornThemesAcid() throws {
        let c = try config(##"{"schemaVersion":1,"light":{"followTheme":true,"apps":{"com.google.Chrome":{"normal":"#ff0000"}}},"theme":{"current":"grid"}}"##)
        let acid = LightNames.rgb(try XCTUnwrap(ThemePresets.look("grid")?.colors["acid"]))
        XCTAssertEqual(c.themeLight(), acid)
        XCTAssertEqual(c.light.look("normal", app: Self.chrome, theme: acid).color, acid, "the theme wins over the app's own colour")
        XCTAssertEqual(c.light.look("off", theme: acid), Configuration.Light().look("off"), "other states keep their colours")
        // Every theme change shows: another chosen theme, another 光.
        var next = c; next.theme.current = "acidRain"
        XCTAssertEqual(next.themeLight(), LightNames.rgb(ThemePresets.look("acidRain")!.colors["acid"]!))
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: c.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertEqual((written["light"] as? [String: Any])?["followTheme"] as? Bool, true)
        XCTAssertEqual(try Configuration.validated(c.encoded(differencesOnly: true)).light.followTheme, true)
    }

    // MARK: PF-02: no Profile theme any more

    /// An older file whose Profiles wore a theme of their own (TASTE-605, `apps.<id>.theme`) still reads, without an
    /// error: the entry is dropped, the chosen theme is the one worn, and the next write leaves it out.
    func testAnOldProfileThemeIsReadDroppedAndNotWrittenBack() throws {
        let mine = ThemeConfigTests.mine
        let old = ##"{"schemaVersion":1,"theme":{"current":"nightFlight","mine":{"night-desk":\##(mine)}},"light":{"followTheme":true},"apps":{"com.google.Chrome":{"theme":"grid","base":{"circle":"copy"}},"com.apple.Safari":{"theme":"night-desk"},"com.apple.Notes":{"theme":null},"com.apple.Mail":{"theme":"nope"}}}"##
        let c = try config(old)
        XCTAssertEqual(c.theme.current, "nightFlight")
        XCTAssertEqual(c.themeLight(), LightNames.rgb(ThemePresets.look("nightFlight")!.colors["acid"]!), "the light bar takes the chosen theme in every app")
        XCTAssertNotEqual(c.apps[Self.chrome]?.base, c.base, "the rest of the Profile still reads")
        for differencesOnly in [true, false] {
            let written = try XCTUnwrap(JSONSerialization.jsonObject(with: c.encoded(differencesOnly: differencesOnly)) as? [String: Any])
            for (id, fields) in (written["apps"] as? [String: [String: Any]]) ?? [:] {
                XCTAssertNil(fields["theme"], "\(id): gone after the write")
            }
            XCTAssertEqual(try Configuration.validated(c.encoded(differencesOnly: differencesOnly)), c)
        }
        XCTAssertThrowsError(try config(#"{"schemaVersion":1,"theme":"grid"}"#), "Global's `theme` is still the block")
        XCTAssertThrowsError(try config(#"{"schemaVersion":1,"light":{"followTheme":"yes"}}"#))
    }

    // MARK: dsctl

    func testDsctlFollowsAndHasNoAppTheme() throws {
        let lab = CLILab(try config(#"{"schemaVersion":1,"apps":{"com.google.Chrome":{"base":{"circle":"copy"}}}}"#))
        // The light bar.
        XCTAssertTrue(lab.dsctl("settings light").text.contains("light-follows-theme"))
        let on = lab.dsctl("set light-follows-theme on")
        XCTAssertEqual(on.code, "OK", on.text)
        XCTAssertTrue(lab.current.light.followTheme)
        let overview = lab.dsctl("light")
        XCTAssertEqual(overview.data["followTheme"] as? Bool, true)
        let normal = (overview.data["states"] as? [[String: Any]])?.first { $0["name"] as? String == "normal" }
        XCTAssertEqual((normal?["look"] as? [String: Any])?["color"] as? String, ThemePresets.look("clearSky")?.colors["acid"], "「正常」 shows the theme's 光")
        XCTAssertTrue(lab.dsctl("light normal").text.contains("light-follows-theme off"))
        XCTAssertEqual(lab.dsctl("set light-follows-theme off").code, "OK")
        XCTAssertFalse(lab.current.light.followTheme)

        // PF-02: no Profile theme: `--app` is an option `theme use` does not know, and the list has no Profiles.
        let app = lab.dsctl("theme use grid --app com.google.Chrome")
        XCTAssertNotEqual(app.code, "OK", app.text)
        XCTAssertEqual(lab.current.theme.current, "clearSky", "nothing changed")
        XCTAssertNil(lab.dsctl("theme").data["profiles"])
        XCTAssertEqual(lab.dsctl("theme use none").code, "NO_THEME", "no 「不换」: the choice is the theme")
        XCTAssertEqual(lab.dsctl("theme use grid").code, "OK")
        XCTAssertEqual(lab.current.theme.current, "grid")
    }
}
