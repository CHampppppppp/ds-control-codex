import XCTest
@testable import DSConfig

/// AC-COVER B2: the one describer of an app's keys (`KeyFacts`): what `dsctl keys` counts and the page's Profile
/// manual lists.
final class KeyFactsTests: XCTestCase {
    static let chrome = "com.google.Chrome"
    /// The three app layers of the maintainer's configuration on 2026-11-28, over a small Global (the page's
    /// `profileEntries.test.ts` used the same).
    static let maintainer = #"""
    {"schemaVersion":1,
     "base":{"l2":"none","r2":"none","r3":"none","square":"mouse_right","triangle":"return","create":"screenshot_area","circle":"escape","cross":"mouse_left"},
     "macro":{"cross":"paste"},
     "triggers":{"chord:r1+circle":"zoomIn"},
     "apps":{
      "com.google.Chrome":{"base":{"l2":"undo","r2":"redo"},"triggers":{"double:circle":"copy","double:triangle":"cut","hold:triangle":"paste"}},
      "com.apple.Preview":{"base":{"create":"save","l2":"zoomOut","r2":"zoomIn","r3":"reset","square":"copy"},"triggers":{"double:square":"selectAll"}},
      "com.apple.finder":{"base":{"l2":"undo","r2":"selectAll","square":"copy","triangle":"paste"}}}}
    """#
    static func config(_ json: String) throws -> Configuration { try Configuration.validated(Data(json.utf8)) }
    private func lines(_ c: Configuration, _ app: String) -> [String] {
        KeyFacts.layer(c, app: app).entries.map { "\($0.path) \($0.key) \($0.pattern.rawValue) \($0.action)" + ($0.was.map { " (\($0))" } ?? "") }
    }

    func testAnAppsOwnKeysAreWhereItDiffersFromGlobal() throws {
        let c = try Self.config(Self.maintainer)
        XCTAssertEqual(lines(c, Self.chrome), [
            "base.l2 l2 press undo", "base.r2 r2 press redo",
            "triggers.double:circle circle double copy", "triggers.double:triangle triangle double cut", "triggers.hold:triangle triangle hold paste",
        ])
        XCTAssertEqual(lines(c, "com.apple.Preview"), [
            "base.create create press save (screenshot_area)", "base.l2 l2 press zoomOut", "base.r2 r2 press zoomIn", "base.r3 r3 press reset",
            "base.square square press copy (mouse_right)", "triggers.double:square square double selectAll",
        ])
        // Global's L2 is off: nothing was replaced there.
        XCTAssertEqual(lines(c, "com.apple.finder"), ["base.l2 l2 press undo", "base.r2 r2 press selectAll", "base.square square press copy (mouse_right)",
                                                     "base.triangle triangle press paste (return)"])
        XCTAssertEqual(KeyFacts.layer(c, app: "com.none").entries, [])
    }

    /// PF-01: Global's own keys are where it differs from Global as shipped; shipped Global has none.
    func testGlobalsOwnKeysAreWhereItDiffersFromShipped() throws {
        XCTAssertEqual(KeyFacts.global(.shippedGlobal).entries, [])
        var c = Configuration.shippedGlobal
        c.base["l2"] = .undo
        let facts = KeyFacts.global(c).entries
        XCTAssertEqual(facts.map { "\($0.path) \($0.key) \($0.pattern.rawValue) \($0.action)" }, ["base.l2 l2 press undo"])
        XCTAssertTrue(KeyFacts.global(c).inherited.isEmpty)
    }

    func testAValueEqualToGlobalIsNotTheAppsAndNoneTurnsGlobalOff() throws {
        let c = try Self.config(#"{"schemaVersion":1,"base":{"cross":"mouse_left","circle":"escape"},"triggers":{"double:cross":"copy"},"#
            + #""apps":{"com.google.Chrome":{"base":{"cross":"mouse_left","circle":"none"},"triggers":{"double:cross":"none"}}}}"#)
        XCTAssertEqual(lines(c, Self.chrome), ["base.circle circle press none (escape)", "triggers.double:cross cross double none (copy)"])
        let inherited = KeyFacts.layer(c, app: Self.chrome).inherited
        XCTAssertEqual(inherited.first { $0.path == "base.cross" }?.action, "mouse_left")
        XCTAssertEqual(inherited.first { $0.path == "base.cross" }?.source, .global)
        XCTAssertFalse(inherited.contains { $0.path == "base.circle" })
        XCTAssertTrue(inherited.allSatisfy(\.inherited))
    }

    func testEachPlaceHangsOnItsKey() {
        func shape(_ text: String) -> String {
            let trigger = Bindings.Trigger(String(text.dropFirst("triggers.".count)))!
            let s = KeyFacts.shape(.of(trigger), combo: text)
            return "\(s.key) \(s.pattern.rawValue)" + (s.combo.map { " " + $0 } ?? "")
        }
        XCTAssertEqual(shape("triggers.chord:r1+circle"), "circle chord chord:r1+circle")
        XCTAssertEqual(shape("triggers.seq:l1+l2>up,right"), "right seq seq:l1+l2>up,right")
        XCTAssertEqual(shape("triggers.tap:touchpadQ2"), "touchpad touch tap:touchpadQ2")
        XCTAssertEqual(shape("triggers.hold:lsDown+rsDown@1.0"), "rightStickDown hold hold:lsDown+rsDown@1.0")
        XCTAssertEqual(shape("triggers.seq:r3>r2Full"), "r2 seq seq:r3>r2Full")
        XCTAssertEqual(shape("triggers.double:touchpadQ1"), "touchpad double double:touchpadQ1")
        XCTAssertEqual(shape("triggers.double:triangle"), "triangle double")
        XCTAssertEqual(shape("triggers.hold:cross@1.0"), "cross hold hold:cross@1.0")
        XCTAssertEqual("\(KeyFacts.shape(.macro("cross"), combo: "macro.cross"))", "\((key: "cross", pattern: KeyFact.Pattern.l1, combo: String?.none))")
        XCTAssertEqual(KeyFacts.shape(.base("optionsHold"), combo: "base.optionsHold").key, "options")
        XCTAssertEqual(KeyFacts.shape(.base("optionsHold"), combo: "base.optionsHold").pattern, .hold)
    }

    /// A combo keeps the spelling the draft gives it: the page edits it by that path.
    func testACombosPathIsSpelledAsInTheDraft() throws {
        let json = #"{"schemaVersion":1,"apps":{"com.google.Chrome":{"triggers":{"hold:cross@1.0":"copy","chord:circle+r1":"paste"}}}}"#
        let c = try Self.config(json)
        let raw = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        let paths = (KeyFacts.all(c, raw: raw)[Self.chrome]?.entries.map(\.path) ?? []).sorted()
        XCTAssertEqual(paths, ["triggers.chord:circle+r1", "triggers.hold:cross@1.0"])
        // Without the draft, the canonical spelling.
        XCTAssertEqual(KeyFacts.layer(c, app: Self.chrome).entries.map(\.path).sorted(), ["triggers.chord:r1+circle", "triggers.hold:cross@1.0"])
    }

    func testDSControlCountsOnlyWhatDiffersFromItsShippedKeys() throws {
        let c = try Self.config(#"{"schemaVersion":1,"apps":{"com.lunar13737.ds-control":{"base":{"cross":"pad_confirm","circle":"pad_home"}}}}"#)
        let layer = KeyFacts.layer(c, app: Configuration.selfApp)
        XCTAssertEqual(lines(c, Configuration.selfApp), ["base.circle circle press pad_home (pad_back)"])
        XCTAssertEqual(layer.inherited.first { $0.path == "base.cross" }?.action, "pad_confirm")
        XCTAssertEqual(layer.inherited.first { $0.path == "base.leftStick" }?.action, "pad_move")
        XCTAssertTrue(layer.inherited.allSatisfy { $0.source == .selfDefault })
        XCTAssertEqual(KeyFacts.baseSlots(Configuration.selfApp), Configuration.baseSlotIDs + ["leftStick", "rightStick"])
    }

    /// The page's catalog lists the same base slots the facts walk.
    func testTheCatalogsBaseSlotsAreTheFacts() {
        let catalog = Configuration.catalog["baseSlots"] as? [[String: Any]] ?? []
        XCTAssertEqual(catalog.compactMap { $0["id"] as? String }, Configuration.baseSlotIDs)
    }

    func testTheJSONTheBridgeSends() throws {
        let c = try Self.config(Self.maintainer)
        let chrome = try XCTUnwrap(KeyFacts.json(c)[Self.chrome] as? [String: Any])
        let first = try XCTUnwrap((chrome["entries"] as? [[String: Any]])?.first)
        XCTAssertEqual(first as NSDictionary, ["path": "base.l2", "key": "l2", "pattern": "press", "action": "undo", "source": "own"])
        let cross = try XCTUnwrap((chrome["inherited"] as? [[String: Any]])?.first { $0["path"] as? String == "base.cross" })
        XCTAssertEqual(cross as NSDictionary, ["path": "base.cross", "key": "cross", "pattern": "press", "action": "mouse_left", "source": "global", "inherited": true])
    }

    /// `dsctl keys` says the same number the page's card shows.
    func testTheCLICountsTheFacts() throws {
        let c = try Self.config(Self.maintainer)
        for (id, count) in [(Self.chrome, 5), ("com.apple.Preview", 6), ("com.apple.finder", 4)] {
            XCTAssertEqual(KeyFacts.layer(c, app: id).entries.count, count, id)
            let app = CLISpell.App(id: id, name: id)
            XCTAssertEqual(CLIKeys.header(app, c), L10n.t("cli.keys.profile.status", ["app": id, "count": count]))
        }
    }
}
