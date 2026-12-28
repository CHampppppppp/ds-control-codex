import XCTest
@testable import DSConfig
import DSBase
import Foundation

/// XP-105 (roadmap §7.2, design.md §4.3, §5): apps as `AppRef` and typed `open` targets in schema 2. The acceptance:
/// every app entry of a schema-1 configuration reads the same on macOS after the move to schema 2, and an entry for
/// the other system is kept without an error. These run on every system; the Mac reading is asked for explicitly.
final class AppRefTests: XCTestCase {
    override func tearDown() { AppRef.readingSystem = .current }

    private func read(_ json: String, on system: KeyCatalog.System = .mac) throws -> Configuration {
        AppRef.readingSystem = system
        defer { AppRef.readingSystem = .current }
        return try Configuration.candidate(Data(json.utf8), cli: .init())
    }
    private func read(_ data: Data, on system: KeyCatalog.System = .mac) throws -> Configuration {
        try read(String(decoding: data, as: UTF8.self), on: system)
    }
    private func object(_ data: Data) -> [String: Any] { StrictRead.object(data) ?? [:] }

    /// An app in each place the configuration keys by app, one with an alias (Chrome) and one without (Safari),
    /// and `open` as a step and as an action, to an app, a file, an address and a bare name.
    static let v1 = """
    {"schemaVersion": 1,
     "base": {"square": "open:L0FwcGxpY2F0aW9ucw", "triangle": "open:Y29tLmFwcGxlLlNhZmFyaQ"},
     "apps": {"com.google.Chrome": {"base": {"circle": "copy"}}, "com.apple.Safari": {"base": {"circle": "paste"}}},
     "handBack": {"com.google.Chrome": true, "com.apple.Safari": false},
     "light": {"apps": {"com.google.Chrome": {"normal": "#ff0000"}, "com.apple.Safari": {"normal": "#00ff00"}}},
     "haptics": {"appBindings": {"com.google.Chrome": {"base.circle": {"cue": "tick"}}}},
     "triggerEffects": {"apps": {"com.apple.Safari": {"l2": "off"}}},
     "agent": {"apps": {"com.google.Chrome": "direct", "com.apple.Safari": "guide"}},
     "macros": {"user:go": {"steps": [{"open": "com.google.Chrome"}, {"open": "~/Desktop"}, {"open": "https://example.com"}, {"open": "github.com"}]}}}
    """

    func testSchema1AppsReadTheSameOnTheMacAfterSchema2() throws {
        let before = try read(Self.v1)
        AppRef.readingSystem = .mac
        let written = try before.encoded(differencesOnly: true, schema: 2)
        let text = String(decoding: written, as: UTF8.self).replacingOccurrences(of: #"\/"#, with: "/")
        // No bare bundle ID is left: Chrome is the alias, Safari has the prefix.
        for expected in [#""app:chrome""#, #""mac:com.apple.Safari""#, #""app":"app:chrome""#, #""file":"~/Desktop""#,
                         #""url":"https://example.com""#, #""app":"mac:github.com""#] {
            XCTAssertTrue(text.replacingOccurrences(of: " ", with: "").contains(expected), "\(expected) in \(text)")
        }
        XCTAssertFalse(text.contains(#""com.google.Chrome""#), text)
        let after = try read(written)
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.handBack, ["com.google.Chrome": true, "com.apple.Safari": false])
        XCTAssertEqual(Set(after.apps.keys), Set(before.apps.keys))
        XCTAssertTrue(Set(after.apps.keys).isSuperset(of: ["com.google.Chrome", "com.apple.Safari"]))
    }

    func testTheOpenActionsTargetIsTypedToo() throws {
        let c = try read(#"{"schemaVersion":1,"base":{"triangle":"open:Y29tLmdvb2dsZS5DaHJvbWU"}}"#)   // com.google.Chrome
        XCTAssertEqual(c.base["triangle"], .open("com.google.Chrome"))
        AppRef.readingSystem = .mac
        let written = try c.encoded(differencesOnly: true, schema: 2)
        let action = (object(written)["base"] as? [String: Any])?["triangle"] as? String
        XCTAssertEqual(action, Configuration.Action.open("app:chrome").rawValue)
        XCTAssertEqual(try read(written), c)
    }

    /// What only the other system opens is said to be there, not just "cannot open".
    func testTheOtherSystemsTargetsAreKnownAsElsewhere() {
        XCTAssertTrue(OpenTarget.elsewhere(#"C:\Windows"#, on: .mac))
        XCTAssertTrue(OpenTarget.elsewhere("win:exe:notepad.exe", on: .mac))
        XCTAssertFalse(OpenTarget.elsewhere("/Applications", on: .mac))
        XCTAssertTrue(OpenTarget.elsewhere("/Applications", on: .win))
        XCTAssertFalse(OpenTarget.elsewhere(#"\\server\share"#, on: .win))
        XCTAssertFalse(OpenTarget.elsewhere("win:exe:notepad.exe", on: .win))
        XCTAssertFalse(OpenTarget.elsewhere("https://example.com", on: .win))
        XCTAssertTrue(OpenTarget.elsewhere("com.apple.finder", on: .win)); XCTAssertFalse(OpenTarget.elsewhere("chrome.exe", on: .win))
    }

    /// 0.6.2 on Windows took every name without a prefix for a Mac's app and opened none of them (an Agent writes `chrome.exe`).
    func testANameWithoutAPrefixOnWindows() {
        for (name, opened) in ["chrome.exe": "exe:chrome.exe", "Explorer.EXE": "exe:Explorer.EXE", "notepad": "exe:notepad.exe", "services.msc": "services.msc",
                               "github.com": "https://github.com", "www.example.com": "https://www.example.com", "app.slack.com": "https://app.slack.com",
                               "linear.app": "https://linear.app", "example.xyz": "https://example.xyz"] { XCTAssertEqual(OpenTarget.onWindows(name), opened, name) }
        for name in ["com.apple.finder", "com.google.Chrome", "org.mozilla.firefox", "com.linear.app", "dev.zed.Zed", "us.zoom.xos"] { XCTAssertNil(OpenTarget.onWindows(name), name) }
    }

    /// Windows entries are kept on the Mac, match nothing there, and are written back as they were.
    func testTheOtherSystemsEntriesAreKeptWithoutAnError() throws {
        let json = """
        {"schemaVersion": 2,
         "apps": {"win:aumid:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App": {"base": {"circle": "copy"}}, "mac:com.apple.Safari": {"base": {"circle": "undo"}}},
         "handBack": {"win:path:c:\\\\program files\\\\game\\\\game.exe": true},
         "light": {"apps": {"win:exe:notepad.exe": {"normal": "#0000ff"}}},
         "agent": {"apps": {"app:nosuchalias": "guide"}},
         "macros": {"user:w": {"steps": [{"open": {"app": "win:exe:notepad.exe"}}]}}}
        """
        let mac = try read(json, on: .mac)
        XCTAssertNotNil(mac.apps["win:aumid:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"])
        XCTAssertNotNil(mac.apps["com.apple.Safari"])
        XCTAssertEqual(mac.handBack[#"win:path:c:\program files\game\game.exe"#], true)
        XCTAssertTrue(AppRef.isElsewhere("win:exe:notepad.exe", on: .mac))
        XCTAssertTrue(AppRef.isElsewhere("app:nosuchalias", on: .mac))
        XCTAssertFalse(AppRef.isElsewhere("com.apple.Safari", on: .mac))
        AppRef.readingSystem = .mac
        let written = try mac.encoded(differencesOnly: true, schema: 2)
        let root = object(written)
        XCTAssertNotNil((root["apps"] as? [String: Any])?["win:aumid:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"])
        XCTAssertNotNil((root["apps"] as? [String: Any])?["mac:com.apple.Safari"])
        XCTAssertEqual(((root["agent"] as? [String: Any])?["apps"] as? [String: Any])?["app:nosuchalias"] as? String, "guide")
        XCTAssertEqual(try read(written, on: .mac), mac)
        // Schema 1 keeps them as well.
        XCTAssertEqual(try read(try mac.encoded(differencesOnly: true, schema: 1), on: .mac), mac)
    }

    /// An alias means this system's app: Chrome's settings are Chrome's on both systems.
    func testAnAliasReadsAsThisSystemsApp() throws {
        let json = #"{"schemaVersion":2,"apps":{"app:chrome":{"base":{"circle":"copy"}}},"handBack":{"app:terminal":true}}"#
        XCTAssertNotNil(try read(json, on: .mac).apps["com.google.Chrome"])
        XCTAssertEqual(try read(json, on: .mac).handBack["com.apple.Terminal"], true)
        let win = try read(json, on: .win)
        XCTAssertNotNil(win.apps["win:exe:chrome.exe"])
        XCTAssertEqual(win.handBack["win:aumid:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"], true)
        // Written back from either system as the alias.
        for (system, c) in [(KeyCatalog.System.mac, try read(json, on: .mac)), (.win, win)] {
            AppRef.readingSystem = system
            let apps = object(try c.encoded(differencesOnly: true, schema: 2))["apps"] as? [String: Any]
            XCTAssertEqual(apps.map { Array($0.keys) }, ["app:chrome"], "\(system)")
        }
    }

    /// The reverse: a Mac entry read on Windows is written back as it was, not as the alias.
    func testAMacEntryReadOnWindowsIsWrittenBackAsItWas() throws {
        let win = try read(#"{"schemaVersion":2,"handBack":{"mac:com.google.Chrome":true}}"#, on: .win)
        XCTAssertEqual(win.handBack, ["com.google.Chrome": true])
        XCTAssertTrue(AppRef.isElsewhere("com.google.Chrome", on: .win))
        AppRef.readingSystem = .win
        let handBack = object(try win.encoded(differencesOnly: true, schema: 2))["handBack"] as? [String: Any]
        XCTAssertEqual(handBack.map { Array($0.keys) }, ["mac:com.google.Chrome"])
    }

    /// An entry written for this system wins over an alias for the same app, whatever the order in the file.
    func testAnExplicitEntryWinsOverItsAlias() throws {
        let c = try read(#"{"schemaVersion":2,"handBack":{"app:chrome":false,"mac:com.google.Chrome":true}}"#)
        XCTAssertEqual(c.handBack, ["com.google.Chrome": true])
    }

    func testMalformedAppsAreRefusedAtTheirPlace() {
        for (json, field) in [(#"{"schemaVersion":2,"handBack":{"win:nokind:x":true}}"#, "handBack.win:nokind:x"),
                              (#"{"schemaVersion":2,"apps":{"mac:bad/bundle":{}}}"#, "apps.mac:bad/bundle"),
                              (#"{"schemaVersion":2,"agent":{"apps":{"app:Bad Alias":"guide"}}}"#, "agent.apps.app:Bad Alias"),
                              (#"{"schemaVersion":2,"macros":{"user:x":{"steps":[{"open":{"app":"win:"}}]}}}"#, "macros.user:x.steps[0].open"),
                              (#"{"schemaVersion":2,"macros":{"user:x":{"steps":[{"open":{"url":"/not/an/address"}}]}}}"#, "macros.user:x.steps[0].open")] {
            XCTAssertThrowsError(try read(json), json) { error in
                XCTAssertEqual((error as? Configuration.Invalid)?.field, field, json)
            }
        }
    }

    func testTheAliasTableIsOneToOne() {
        XCTAssertEqual(Set(AppRef.aliases.map(\.name)).count, AppRef.aliases.count)
        XCTAssertEqual(AppRef.aliasByMac.count, AppRef.aliases.compactMap(\.mac).count)
        XCTAssertEqual(AppRef.aliasByWin.count, AppRef.aliases.compactMap(\.win).count)
        for alias in AppRef.aliases {
            XCTAssertTrue(AppRef.isValidPrefixed("app:" + alias.name), alias.name)
            alias.mac.map { XCTAssertTrue(AppRef.isBundleID($0), $0) }
            alias.win.map { XCTAssertTrue(AppRef.isValidPrefixed("win:" + $0), $0) }
        }
    }

    /// The shipped and built-in configurations and the schema-1 fixtures read the same after schema 2, on the Mac.
    func testFixturesKeepTheirAppsOnTheMac() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("Tests/DSConfigTests/Fixtures/config-hashes")
        for name in ["empty", "example", "apps", "numbers"] {
            let data = try Data(contentsOf: folder.appendingPathComponent(name + ".json"))
            let before = try read(data)
            AppRef.readingSystem = .mac
            XCTAssertEqual(try read(try SchemaV2.migrate(data)), before, name)
        }
        for c in [Configuration.shipped, Configuration.builtIn] {
            AppRef.readingSystem = .mac
            XCTAssertEqual(try read(try c.encoded(differencesOnly: false, schema: 2)), c)
        }
    }
}
