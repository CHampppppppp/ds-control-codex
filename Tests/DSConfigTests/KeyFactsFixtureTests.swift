import XCTest
@testable import DSConfig

/// AC-COVER B2: the page's tests and its preview answer `describeKeys` with a stand-in (`ui/src/preview/keyFacts.ts`).
/// This writes what the real describer says for a few drafts, and the page's tests check the stand-in against it, so
/// the stand-in cannot drift from `KeyFacts`.
/// `DS_WRITE_KEY_FACTS=1 swift test --filter KeyFactsFixtureTests` and commit the file.
final class KeyFactsFixtureTests: XCTestCase {
    static let file = CLITests.root.appendingPathComponent("ui/src/preview/keyFacts.fixture.json")
    static let cases: [(name: String, json: String)] = [
        ("the maintainer's three apps", KeyFactsTests.maintainer),
        ("an app's none and a value equal to Global", #"{"schemaVersion":1,"base":{"cross":"mouse_left","circle":"escape"},"triggers":{"double:cross":"copy"},"#
            + #""apps":{"com.google.Chrome":{"base":{"cross":"mouse_left","circle":"none"},"triggers":{"double:cross":"none"}}}}"#),
        ("DS Control's own keys", #"{"schemaVersion":1,"apps":{"com.lunar13737.ds-control":{"base":{"circle":"pad_home","square":"copy"},"macro":{"cross":"paste"}}}}"#),
        ("combos as the draft spells them", #"{"schemaVersion":1,"apps":{"com.google.Chrome":{"macro":{"circle":"copy"},"#
            + #""triggers":{"hold:cross@1.0":"copy","chord:circle+r1":"paste","hold:rightStickDown+leftStickDown@1.0":"cut","seq:l1+l2>up,right":"undo","tap:touchpadQ2":"redo","double:touchpadQ1":"save","hold:options@1.5":"none"},"base":{"optionsHold":"copy"}}}}"#),
    ]

    /// What the page sends: the bindings of the configuration as the App reads it out (`getConfig`), with each app's
    /// combos spelled as the draft spells them.
    static func page(_ json: String) throws -> [String: Any] {
        let raw = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        let object = try Configuration.validated(Data(json.utf8)).object()
        var page: [String: Any] = ["schemaVersion": 1]
        for key in ["base", "macro", "triggers", "apps"] { page[key] = object[key] }
        var apps = page["apps"] as? [String: Any] ?? [:]
        for (id, value) in apps {
            guard var layer = value as? [String: Any], var triggers = layer["triggers"] as? [String: Any],
                  let spelled = ((raw["apps"] as? [String: Any])?[id] as? [String: Any])?["triggers"] as? [String: Any] else { continue }
            for key in spelled.keys {
                if let trigger = Bindings.Trigger(key), trigger.key != key, let action = triggers.removeValue(forKey: trigger.key) { triggers[key] = action }
            }
            layer["triggers"] = triggers; apps[id] = layer
        }
        if !apps.isEmpty { page["apps"] = apps }
        return page
    }

    static func rendered() throws -> Data {
        let cases: [[String: Any]] = try Self.cases.map { item in
            let page = try page(item.json)
            let c = try Configuration.validated(JSONSerialization.data(withJSONObject: page))
            return ["name": item.name, "config": page, "layers": KeyFacts.json(c, raw: page)]
        }
        // DS Control's shipped interface keys, as the page's catalog has them (`catalog.selfProfile.defaults`).
        let selfBase = (try JSONSerialization.jsonObject(with: Data(Configuration.selfDefaultsJSON.utf8)) as? [String: Any])?["base"] ?? [:]
        let object: [String: Any] = ["about": "Written by KeyFactsFixtureTests (DS_WRITE_KEY_FACTS=1 swift test --filter KeyFactsFixtureTests).",
                                     "baseSlots": KeyFacts.baseSlots(nil), "selfBaseSlots": KeyFacts.baseSlots(Configuration.selfApp),
                                     "selfBase": selfBase, "inputOrder": Bindings.ordering, "cases": cases]
        var data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }

    func testThePagesStandInHasTheDescribersAnswers() throws {
        let rendered = try Self.rendered()
        if ProcessInfo.processInfo.environment["DS_WRITE_KEY_FACTS"] == "1" { try rendered.write(to: Self.file) }
        let written = try Data(contentsOf: Self.file)
        XCTAssertEqual(String(decoding: written, as: UTF8.self), String(decoding: rendered, as: UTF8.self),
                       "ui/src/preview/keyFacts.fixture.json is out of date: DS_WRITE_KEY_FACTS=1 swift test --filter KeyFactsFixtureTests")
    }

    /// The draft the page sends reads back as the configuration it was made from.
    func testTheDraftIsTheConfiguration() throws {
        for item in Self.cases {
            let page = try Self.page(item.json)
            let c = try Configuration.validated(JSONSerialization.data(withJSONObject: page))
            let original = try Configuration.validated(Data(item.json.utf8))
            XCTAssertEqual(KeyFacts.all(c).mapValues { $0.entries.map(\.action) }, KeyFacts.all(original).mapValues { $0.entries.map(\.action) }, item.name)
        }
    }
}
