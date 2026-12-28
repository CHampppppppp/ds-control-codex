import XCTest
@testable import DSConfig

/// AC-COVER B7: `dsctl wheels`, `dsctl wheel …`: the droplets (Global's and an app's own), folders, the places a wheel
/// has, its settings, adding and removing wheels, and a picture brought in through the App.
final class CLIWheelsTests: XCTestCase {
    static let chrome = "com.google.Chrome"
    var saved: Assets!
    override func setUp() { saved = Assets.shared }
    override func tearDown() { Assets.shared = saved }

    /// The App's side of `wheel icon`: what it was handed, and the pictures it brought in and took away again.
    final class Host: CLIHost, CLIWheelImages {
        let lab: CLILab
        var failure: Error?
        var imported: [(inbox: String, stem: String)] = []
        var removed: [String] = []
        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { lab.canWrite }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }
        func importWheelImage(_ inbox: String, stem: String) throws -> String {
            if let failure { throw failure }
            imported.append((inbox, stem))
            let path = "assets/wheel/" + stem + ".png", url = Assets.shared.root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: CLIWheelsTests.png)!.write(to: url)
            return path
        }
        func removeWheelImage(_ path: String) { removed.append(path) }

        @discardableResult
        func dsctl(_ line: String, inbox: String? = nil) -> CLIReply {
            var request = CLIRequest(words: try! CLIWords.split(line))
            request.inbox = inbox
            var reply: CLIReply?
            CLIEngine(host: self).run(request) { reply = $0 }
            lab.clock += 2
            return reply!
        }
    }

    /// The shipped configuration (no droplets on the main wheel) and Chrome with a Profile of its own.
    func lab() throws -> CLILab {
        CLILab(try Configuration.validated(Data(#"{"schemaVersion":1,"apps":{"com.google.Chrome":{"base":{"circle":"copy"}}}}"#.utf8)))
    }
    func stored(_ lab: CLILab, _ path: [String]) -> Any? { ConfigDocument(lab.current).value(at: path) }
    func cell(_ lab: CLILab, _ path: [String]) -> [String: Any]? { stored(lab, path) as? [String: Any] }
    /// A 1×1 PNG.
    static let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    /// What DS Control's window calls a built-in action, the name a droplet gets when none is given.
    func label(_ raw: String) -> String { L10n.using(L10n.appLanguage) { L10n.of("app.config.catalog", raw + ".name", fallback: raw) } }

    // MARK: Reads

    func testTheWheelsAndOneWheelShowEveryPlaceAndSetting() throws {
        let lab = try lab()
        let list = lab.dsctl("wheels")
        XCTAssertEqual(list.code, "OK", list.text)
        XCTAssertTrue(list.lines[0].hasPrefix("1 loadout (at most 8)"), list.text)
        XCTAssertTrue(list.text.contains("opens with l2-full+r2-full") && list.text.contains("places 6 · levels 2 · droplets 0"), list.text)

        let main = lab.dsctl("wheel")
        XCTAssertEqual(main.code, "OK", main.text)
        XCTAssertTrue(main.lines[0].hasPrefix("Loadout main ("), main.text)
        for place in ["up", "up-right", "down-right", "down", "down-left", "up-left"] {
            XCTAssertTrue(main.lines.contains { $0.hasPrefix("  " + place + " ") && $0.hasSuffix("(empty)") }, "\(place)\n\(main.text)")
        }
        XCTAssertFalse(main.lines.contains { $0.hasPrefix("  right ") }, "a 6-place wheel has no right")
        XCTAssertTrue(main.lines.contains("Use: open triggers · confirm release · confirm-key cross · sticks both · places 6 · levels 2"), main.text)
        XCTAssertTrue(main.lines.contains("Timing: pick-at 50% · rest-under 30% · folder-after 0.3s · back-after 0.2s"), "click-timeout only with click\n\(main.text)")
        XCTAssertTrue(main.lines.contains("Look: colour default · opacity 100% · size 100% · border 1 · labels selected · position cursor"), main.text)
        XCTAssertEqual(main.data["places"] as? [String], ["up", "up-right", "down-right", "down", "down-left", "up-left"])
        XCTAssertEqual((main.data["settings"] as? [String: String])?["pick-at"], "50%")

        XCTAssertEqual(lab.dsctl("wheel tool").code, "NO_WHEEL")
        XCTAssertEqual(lab.writes, 0)
    }

    // MARK: Symbols (TB-04)

    func testSymbolsListsByGroupAndFindsByWord() throws {
        let lab = try lab()
        let all = lab.dsctl("wheel symbols")
        XCTAssertEqual(all.code, "OK", all.text)
        XCTAssertTrue(all.text.contains("clipboard-paste") && all.text.contains("gamepad-2"), all.text)
        let some = lab.dsctl("wheel symbols clip")
        XCTAssertTrue(some.text.contains("clipboard") && !some.text.contains("gamepad-2"), some.text)
        XCTAssertEqual(lab.dsctl("wheel symbols zzzz").code, "OK")
        let wrong = lab.dsctl("wheel put main next action copy --symbol clipbord")
        XCTAssertEqual(wrong.code, "BAD_VALUE", wrong.text)
        XCTAssertTrue(wrong.text.contains("dsctl wheel symbols <word>"), wrong.text)
        XCTAssertEqual(WheelSymbols.near("clip"), ["clipboard", "clipboard-paste", "clipboard-list"])
    }

    func testAnOldEmojiIsReadAsASymbolAndWrittenBackAsOne() throws {
        XCTAssertEqual(WheelSymbols.symbol(forEmoji: "📋"), "clipboard")
        XCTAssertEqual(WheelSymbols.symbol(forEmoji: "✂"), "scissors", "with or without the presentation selector")
        XCTAssertEqual(WheelSymbols.symbol(forEmoji: "🦄"), "star")
        for name in WheelSymbols.fromEmoji.values { XCTAssertTrue(WheelSymbols.names.contains(name), name) }
        let c = try Configuration.validated(Data(#"{"schemaVersion":1,"wheel":{"up":{"emoji":"📋","name":"复制","action":"copy"}}}"#.utf8))
        XCTAssertEqual(c.wheel[.up]?.symbol, "clipboard")
        let written = String(decoding: try c.encoded(differencesOnly: true), as: UTF8.self)
        XCTAssertTrue(written.contains(#""symbol""#) && !written.contains("emoji"), written)
    }

    // MARK: Droplets

    func testPutNamesAndIconsADropletAndPutsItInTheFirstEmptyPlace() throws {
        let lab = try lab()
        let copy = lab.dsctl("wheel put main next action copy")
        XCTAssertEqual(copy.code, "OK", copy.text)
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["action"] as? String, "copy")
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["name"] as? String, label("copy"))
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["symbol"] as? String, "star")
        XCTAssertNil(cell(lab, ["wheel", "up"])?["emoji"], "TB-04: no emoji is written")
        XCTAssertTrue(copy.lines.contains("  Global  loadout main up: (empty) → ‹star› " + label("copy") + " · copy (cmd+c)"), copy.text)
        XCTAssertTrue(copy.text.contains("dsctl wheel put main up --replace --symbol <name>"), copy.text)

        let link = lab.dsctl("wheel put main next open https://example.com --name PR --symbol Link")
        XCTAssertEqual(link.code, "OK", link.text)
        XCTAssertEqual(cell(lab, ["wheel", "upRight"])?["name"] as? String, "PR")
        XCTAssertEqual(cell(lab, ["wheel", "upRight"])?["symbol"] as? String, "link")
        XCTAssertFalse(link.text.contains("Its icon is"), link.text)

        // Keys are saved as a macro of the droplet's name.
        XCTAssertEqual(lab.dsctl("wheel put main next keys cmd+shift+t").code, "USAGE")
        let keys = lab.dsctl("wheel put main next keys cmd+shift+t --name reopen")
        XCTAssertEqual(keys.code, "OK", keys.text)
        XCTAssertEqual(cell(lab, ["wheel", "downRight"])?["action"] as? String, "user:reopen")
        XCTAssertNotNil(lab.current.macros["user:reopen"])

        for (line, code) in [("wheel put main next action off", "BAD_VALUE"), ("wheel put main next action dictation-hold", "BAD_VALUE"),
                             ("wheel put main next wheel tools", "BAD_VALUE"), ("wheel put main next action copy --symbol no-such", "BAD_VALUE"),
                             ("wheel put main next action copy --emoji 📋", "USAGE"),
                             ("wheel put main right action copy", "NO_PLACE"), ("wheel put main sideways action copy", "NO_PLACE")] {
            XCTAssertEqual(lab.dsctl(line).code, code, line)
        }
        let right = lab.dsctl("wheel put main right action copy")
        XCTAssertTrue(right.text.contains("A 6-place loadout has no right") && right.text.contains("dsctl wheel set main places 8"), right.text)
        // The page's own name for a place, and its file spelling.
        XCTAssertEqual(lab.dsctl("wheel put main downLeft action paste").code, "OK")
        XCTAssertEqual(cell(lab, ["wheel", "downLeft"])?["action"] as? String, "paste")
    }

    func testATakenPlaceNeedsReplaceAndReplaceKeepsWhatIsNotGiven() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up action copy --symbol clipboard").code, "OK")
        let taken = lab.dsctl("wheel put main up action paste")
        XCTAssertEqual(taken.code, "TAKEN", taken.text)
        XCTAssertTrue(taken.text.contains("--replace") && taken.text.contains("dsctl wheel put main next"), taken.text)
        let renamed = lab.dsctl("wheel put main up --replace --name 拷贝")
        XCTAssertEqual(renamed.code, "OK", renamed.text)
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["action"] as? String, "copy")
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["symbol"] as? String, "clipboard")
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["name"] as? String, "拷贝")
        XCTAssertEqual(lab.dsctl("wheel put main up action paste --replace").code, "OK")
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["action"] as? String, "paste")
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["symbol"] as? String, "clipboard", "a new action keeps the icon")
        XCTAssertEqual(lab.dsctl("wheel put main up action paste --replace").code, "UNCHANGED")
    }

    func testAFolderTakesTheDropletThereInAndNextGoesInsideIt() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up-right action copy").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main up-right folder").code, "USAGE", "a new folder needs a name")
        let folder = lab.dsctl("wheel put main up-right folder --name 工具")
        XCTAssertEqual(folder.code, "OK", folder.text)
        XCTAssertTrue(folder.text.contains(label("copy") + " moved into the new folder, at up-right/up"), folder.text)
        let inner = try XCTUnwrap(cell(lab, ["wheel", "upRight"])?["folder"] as? [String: Any])
        XCTAssertEqual((inner["up"] as? [String: Any])?["action"] as? String, "copy")
        XCTAssertEqual(cell(lab, ["wheel", "upRight"])?["symbol"] as? String, "folder")

        let next = lab.dsctl("wheel put main up-right/next action paste")
        XCTAssertEqual(next.code, "OK", next.text)
        XCTAssertTrue(next.text.contains("loadout main up-right/up-right: (empty) →"), next.text)
        XCTAssertEqual(lab.dsctl("wheel put main up-right/up/down action copy").code, "NOT_FOLDER")
        // Two levels: no folder inside a folder.
        let deep = lab.dsctl("wheel put main up-right/down folder --name 更多")
        XCTAssertEqual(deep.code, "NO_FOLDER", deep.text)
        XCTAssertTrue(deep.text.contains("dsctl wheel set main levels 3"), deep.text)

        let shown = lab.dsctl("wheel main")
        XCTAssertTrue(shown.lines.contains { $0.hasPrefix("  up-right ") && $0.contains("工具 · folder of 2") }, shown.text)
        XCTAssertTrue(shown.lines.contains { $0.hasPrefix("    up-right/up ") }, "a folder's droplets are indented\n\(shown.text)")
    }

    func testAFullWheelGivesTheTwoWaysOn() throws {
        let lab = try lab()
        for _ in 0..<6 { XCTAssertEqual(lab.dsctl("wheel put main next action copy").code, "OK") }
        let full = lab.dsctl("wheel put main next action paste")
        XCTAssertEqual(full.code, "FULL", full.text)
        XCTAssertTrue(full.text.contains("2 more places: dsctl wheel set main places 8"), full.text)
        XCTAssertTrue(full.text.contains("dsctl wheel put main up folder --name <name>"), full.text)
        XCTAssertEqual(lab.dsctl("wheel put main up folder --name 工具").code, "OK")
        let room = lab.dsctl("wheel put main next action paste")
        XCTAssertEqual(room.code, "FULL")
        XCTAssertTrue(room.text.contains("Into the folder 工具: dsctl wheel put main up/next …"), room.text)
        XCTAssertEqual(lab.dsctl("wheel put main up/next action paste").code, "OK")
        // A folder's level full with levels 2: more levels.
        for _ in 0..<4 { XCTAssertEqual(lab.dsctl("wheel put main up/next action paste").code, "OK") }
        let inner = lab.dsctl("wheel put main up/next action paste")
        XCTAssertEqual(inner.code, "FULL")
        XCTAssertTrue(inner.text.contains("dsctl wheel set main levels 3"), inner.text)
    }

    func testMoveSwapsATakenPlaceAndKeepsAFolderOutOfItself() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up action copy").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main down action paste").code, "OK")
        let swap = lab.dsctl("wheel move main up down")
        XCTAssertEqual(swap.code, "OK", swap.text)
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["action"] as? String, "paste")
        XCTAssertEqual(cell(lab, ["wheel", "down"])?["action"] as? String, "copy")
        XCTAssertTrue(swap.text.contains(label("paste") + " was there, so it moved to up"), swap.text)

        XCTAssertEqual(lab.dsctl("wheel put main up-left folder --name 工具").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel move main up-left up-left/up").code, "BAD_PLACE")
        XCTAssertEqual(lab.dsctl("wheel move main down up-left/next").code, "OK")
        XCTAssertNil(cell(lab, ["wheel", "down"]))
        XCTAssertEqual(((cell(lab, ["wheel", "upLeft"])?["folder"] as? [String: Any])?["up"] as? [String: Any])?["action"] as? String, "copy")
        XCTAssertEqual(lab.dsctl("wheel move main up up").code, "UNCHANGED")
        XCTAssertEqual(lab.dsctl("wheel move main left up").code, "NO_PLACE")
        XCTAssertEqual(lab.dsctl("wheel move main down up").code, "NO_DROPLET")
    }

    func testClearOnePlaceOrAll() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up action copy").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main down action paste").code, "OK")
        let one = lab.dsctl("wheel clear main up")
        XCTAssertEqual(one.code, "OK", one.text)
        XCTAssertTrue(one.text.contains("loadout main up: ‹star› " + label("copy") + " · copy (cmd+c) → (empty)"), one.text)
        XCTAssertEqual(lab.dsctl("wheel clear main up").code, "NO_DROPLET")
        XCTAssertEqual(lab.dsctl("wheel clear main all").code, "OK")
        XCTAssertNil(stored(lab, ["wheel"]))
        XCTAssertEqual(lab.dsctl("wheel clear main all").code, "UNCHANGED")
    }

    // MARK: An app's own

    func testAnAppsDropletReplacesGlobalsInThatPlaceOnly() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up action copy").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main down action paste").code, "OK")
        let own = lab.dsctl("wheel put main up open https://github.com --name PR --replace --app com.google.Chrome")
        XCTAssertEqual(own.code, "OK", own.text)
        XCTAssertEqual(cell(lab, ["apps", Self.chrome, "wheels", "main", "cells", "up"])?["name"] as? String, "PR")
        XCTAssertNil(cell(lab, ["apps", Self.chrome, "wheels", "main", "cells", "down"]), "Global's places are not copied")
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["action"] as? String, "copy", "Global's stays")
        XCTAssertTrue(own.text.contains("loadout main up: ‹star› " + label("copy") + " · copy (cmd+c) (from Global) → ‹star› PR · open https://github.com"), own.text)

        let shown = lab.dsctl("wheel main --app com.google.Chrome")
        XCTAssertTrue(shown.lines.contains { $0.hasPrefix("  up ") && $0.contains("PR") && !$0.contains("(from Global)") }, shown.text)
        XCTAssertTrue(shown.lines.contains { $0.hasPrefix("  down ") && $0.contains("(from Global)") }, shown.text)
        XCTAssertTrue(lab.dsctl("wheel main").text.contains("Apps with their own droplets here:"), "Global's view names the apps")

        // A place Global fills can't be emptied for one app; the app's own goes back to Global's.
        let global = lab.dsctl("wheel clear main down --app com.google.Chrome")
        XCTAssertEqual(global.code, "UNCHANGED", global.text)
        XCTAssertTrue(global.text.contains("dsctl wheel clear main down"), global.text)
        XCTAssertEqual(lab.dsctl("wheel clear main up --app com.google.Chrome").code, "OK")
        XCTAssertNil(stored(lab, ["apps", Self.chrome, "wheels"]), "nothing of the app's own is left")
        XCTAssertEqual(lab.dsctl("wheel clear main all --app com.google.Chrome").code, "UNCHANGED")
    }

    func testChangingInsideGlobalsFolderGivesTheAppItsOwnCopy() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up folder --name 工具").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main up/next action copy").code, "OK")
        let copy = lab.dsctl("wheel put main up/next action paste --app com.google.Chrome")
        XCTAssertEqual(copy.code, "OK", copy.text)
        XCTAssertTrue(copy.text.contains("now has its own copy of the folder 工具"), copy.text)
        let folder = try XCTUnwrap(cell(lab, ["apps", Self.chrome, "wheels", "main", "cells", "up"])?["folder"] as? [String: Any])
        XCTAssertEqual(Set(folder.keys), ["up", "upRight"])
        XCTAssertEqual((cell(lab, ["wheel", "up"])?["folder"] as? [String: Any])?.count, 1, "Global's folder stays as it was")
        XCTAssertEqual(lab.dsctl("wheel clear main all --app com.google.Chrome").code, "OK")
        XCTAssertNil(stored(lab, ["apps", Self.chrome, "wheels"]))
    }

    func testRemovingAMacroTakesItsDropletsInEveryApp() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up keys cmd+shift+t --name reopen").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main down macro reopen --name 再开 --app com.google.Chrome").code, "OK")
        XCTAssertNotNil(cell(lab, ["apps", Self.chrome, "wheels", "main", "cells", "down"]))
        let removed = lab.dsctl("macro remove reopen")
        XCTAssertEqual(removed.code, "OK", removed.text)
        XCTAssertNil(cell(lab, ["wheel", "up"]))
        XCTAssertNil(cell(lab, ["apps", Self.chrome, "wheels", "main", "cells", "down"]), "the app's droplet went too")
    }

    // MARK: Settings

    func testSetChangesPartsInTheirOwnSpellingAndDefaultGivesThemBack() throws {
        let lab = try lab()
        let set = lab.dsctl("wheel set main places 8 pick-at 40% colour red folder-after 1s labels always position centre")
        XCTAssertEqual(set.code, "OK", set.text)
        for line in ["  loadout main places: 6 → 8", "  loadout main pick-at: 50% → 40%", "  loadout main colour: default → red",
                     "  loadout main folder-after: 0.3s → 1s", "  loadout main labels: selected → always", "  loadout main position: cursor → center"] {
            XCTAssertTrue(set.lines.contains(line), "\(line)\n\(set.text)")
        }
        XCTAssertEqual(stored(lab, ["wheels", "main", "slots"]) as? Int, 8)
        XCTAssertEqual(stored(lab, ["wheels", "main", "timing", "pickAt"]) as? Double, 0.4)
        XCTAssertEqual(stored(lab, ["wheels", "main", "look", "color"]) as? String, LightNames.hex(try XCTUnwrap(CLILight.colour("red", inherit: false))).lowercased())
        XCTAssertEqual(lab.dsctl("wheel put main right action copy").code, "OK", "8 places have right")

        let back = lab.dsctl("wheel set main colour default pick-at default")
        XCTAssertEqual(back.code, "OK", back.text)
        XCTAssertNil(lab.current.wheels.specs["main"]?.look.color)
        XCTAssertEqual(lab.current.wheels.specs["main"]?.timing.pickAt, 0.5)

        for (line, code) in [("wheel set main places 5", "BAD_VALUE"), ("wheel set main sizes 5", "NO_PART"), ("wheel set main opacity 10%", "BAD_VALUE"),
                             ("wheel set main rest-under 60%", "BAD_VALUE"), ("wheel set main places", "USAGE"), ("wheel set main size 100% size 120%", "USAGE")] {
            XCTAssertEqual(lab.dsctl(line).code, code, line)
        }
        let click = lab.dsctl("wheel set main click-timeout 5s")
        XCTAssertTrue(click.text.contains("It counts only with confirm click: dsctl wheel set main confirm click"), click.text)
        XCTAssertTrue(lab.dsctl("wheel set main confirm-key circle").text.contains("cross cancels"))
    }

    func testFewerPlacesOrLevelsWaitUntilNoDropletWouldBeLost() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel put main up-right action copy").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel put main down-left action paste --app com.google.Chrome").code, "OK")
        let four = lab.dsctl("wheel set main places 4")
        XCTAssertEqual(four.code, "NO_ROOM", four.text)
        XCTAssertTrue(four.text.contains("A 4-place loadout has no up-right, down-right, down-left, up-left"), four.text)
        XCTAssertTrue(four.lines.contains { $0.hasPrefix("  Global  up-right") }, four.text)
        XCTAssertTrue(four.lines.contains { $0.contains("down-left") && !$0.contains("Global") && $0.hasPrefix("  ") }, "the app's droplet is listed\n\(four.text)")
        XCTAssertTrue(four.text.contains("dsctl wheel move main up-right up"), four.text)
        XCTAssertEqual(lab.dsctl("wheel move main up-right up").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel clear main down-left --app com.google.Chrome").code, "OK")
        XCTAssertEqual(lab.dsctl("wheel set main places 4").code, "OK")

        XCTAssertEqual(lab.dsctl("wheel put main down folder --name 工具").code, "OK")
        let flat = lab.dsctl("wheel set main levels 1")
        XCTAssertEqual(flat.code, "NO_ROOM", flat.text)
        XCTAssertTrue(flat.text.contains("With levels 1 there are no folders") && flat.text.contains("dsctl wheel clear main down"), flat.text)
    }

    // MARK: Wheels

    func testAWheelIsAddedOpenedByAButtonAndRemovedOnceNothingOpensIt() throws {
        let lab = try lab()
        let add = lab.dsctl("wheel add tools --title 工具")
        XCTAssertEqual(add.code, "OK", add.text)
        XCTAssertTrue(add.lines.contains("  loadout tools (工具) added"), add.text)
        XCTAssertTrue(add.text.contains("dsctl bind hold <input> wheel tools"), add.text)
        XCTAssertEqual(lab.current.wheels.specs["tools"]?.title, "工具")
        for (line, code) in [("wheel add tools", "TAKEN"), ("wheel add Tools", "BAD_NAME"), ("wheel add put", "BAD_NAME")] {
            XCTAssertEqual(lab.dsctl(line).code, code, line)
        }
        XCTAssertEqual(lab.dsctl("wheel put 工具 next action copy").code, "OK", "a wheel by its title")
        XCTAssertEqual(cell(lab, ["wheels", "tools", "cells", "up"])?["action"] as? String, "copy")

        let bound = lab.dsctl("bind hold triangle wheel tools")
        XCTAssertEqual(bound.code, "OK", bound.text)
        XCTAssertEqual(bound.lines.filter { $0.hasPrefix("  Global  ") }, ["  Global  hold triangle: (free) → loadout tools"], "the gestures written as they were say nothing")
        XCTAssertTrue(lab.dsctl("wheels").text.contains("opens with hold triangle"))
        let inUse = lab.dsctl("wheel remove tools")
        XCTAssertEqual(inUse.code, "IN_USE", inUse.text)
        XCTAssertTrue(inUse.text.contains("dsctl unbind hold triangle"), inUse.text)
        XCTAssertEqual(lab.dsctl("unbind hold triangle").code, "OK")
        let removed = lab.dsctl("wheel remove tools")
        XCTAssertEqual(removed.code, "OK", removed.text)
        XCTAssertTrue(removed.lines.contains("  loadout tools (工具) removed, with its 1 droplet"), removed.text)
        XCTAssertNil(lab.current.wheels.specs["tools"])
        XCTAssertEqual(lab.dsctl("wheel remove main").code, "MAIN")

        for n in 1...7 { XCTAssertEqual(lab.dsctl("wheel add w\(n)").code, "OK") }
        XCTAssertEqual(lab.dsctl("wheel add w8").code, "FULL")
    }

    func testOneWheelOpensWithTheTriggersAndTakingItOverHandsTheOtherBack() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("wheel add tools").code, "OK")
        let take = lab.dsctl("wheel set tools open triggers")
        XCTAssertEqual(take.code, "OK", take.text)
        XCTAssertEqual(stored(lab, ["wheels", "main", "open"]) as? String, "gesture")
        XCTAssertEqual(lab.current.wheelOpening, "tools")
        XCTAssertTrue(take.text.contains("main now opens by a button only"), take.text)
        XCTAssertTrue(lab.dsctl("wheel main").text.contains("nothing opens it"))

        let removed = lab.dsctl("wheel remove tools")
        XCTAssertEqual(removed.code, "OK", removed.text)
        XCTAssertTrue(removed.text.contains("dsctl wheel set main open triggers"), removed.text)
        XCTAssertNil(lab.current.wheelOpening)
        XCTAssertEqual(lab.dsctl("wheel set main open triggers").code, "OK")
        XCTAssertEqual(lab.current.wheelOpening, "main")
    }

    // MARK: A picture

    func testAPictureComesInThroughTheApp() throws {
        let lab = try lab(), host = Host(lab)
        Assets.shared = Assets(root: lab.folder)
        XCTAssertEqual(host.dsctl("wheel put main up action copy").code, "OK")
        XCTAssertEqual(host.dsctl("wheel icon main up copy.gif", inbox: "x").code, "BAD_FILE")
        XCTAssertEqual(host.dsctl("wheel icon main up copy.png").code, "NO_FILE", "dsctl did not hand it over")
        XCTAssertEqual(lab.dsctl("wheel icon main up copy.png").code, "NEEDS_APP", "offline there is no App to bring it in")

        let reply = host.dsctl("wheel icon main up ~/Pictures/copy.png", inbox: "0123.png")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.imported.map(\.stem), ["copy"])
        XCTAssertEqual(cell(lab, ["wheel", "up"])?["image"] as? String, "assets/wheel/copy.png")
        XCTAssertNil(cell(lab, ["wheel", "up"])?["symbol"])
        XCTAssertTrue(reply.text.contains("→ [copy.png] " + label("copy")), reply.text)
        XCTAssertTrue(host.removed.isEmpty)

        host.failure = Assets.Failure.tooLarge
        XCTAssertEqual(host.dsctl("wheel icon main up big.png", inbox: "0124.png").code, "BAD_FILE")
        host.failure = nil
        // Not written: the picture goes again.
        lab.canWrite = false
        XCTAssertNotEqual(host.dsctl("wheel icon main up paste.png", inbox: "0125.png").code, "OK")
        XCTAssertEqual(host.removed, ["assets/wheel/paste.png"], "only the picture this call brought in")
    }
}
