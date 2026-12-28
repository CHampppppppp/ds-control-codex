import Foundation
import PAL
import PALTesting
import XCTest
@testable import PickCore

/// PICK-PAD 证据 2（不得违背第 7 条）: the Swift direction rules pass the shared case file the JS tests also read
/// (`browser-extension/tests/pick_direction_cases.test.js`), and a changed rule fails it.
final class PickRulesTests: XCTestCase {
    struct Case {
        let name: String, op: String
        let items: [(id: String, rect: PickRect)]
        let raw: [String: Any]
    }
    static let file: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pick-direction-cases.json")
        let data = try! Data(contentsOf: url)
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }()
    static func rect(_ value: Any?) -> PickRect {
        let n = (value as! [NSNumber]).map(\.doubleValue)
        return PickRect(left: n[0], top: n[1], width: n[2], height: n[3])
    }
    static var cases: [Case] {
        (file["cases"] as! [[String: Any]]).map { c in
            Case(name: c["name"] as! String, op: c["op"] as! String,
                 items: (c["items"] as! [[String: Any]]).map { ($0["id"] as! String, rect($0["rect"])) }, raw: c)
        }
    }

    /// The case's answer under `rules`, as JSON-comparable text.
    static func answer(_ c: Case, rules: PickRules.Constants = PickRules.standard) -> String {
        let rects = c.items.map(\.rect)
        func index(_ key: String) -> Int? { (c.raw[key] as? String).flatMap { id in c.items.firstIndex { $0.id == id } } }
        func id(_ i: Int?) -> String { i.map { "\"\(c.items[$0].id)\"" } ?? "null" }
        let viewport = c.raw["viewport"].map(rect)
        switch c.op {
        case "next":
            return id(PickRules.pickNext(rects, current: index("from")!, direction: .init(rawValue: c.raw["direction"] as! String)!, rules: rules))
        case "initial":
            return id(PickRules.pickInitial(rects, viewport: viewport!, focused: index("focused")))
        case "snap":
            let last = (c.raw["lastCenter"] as? [NSNumber]).map { CGPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) }
            let r = PickRules.snap(rects, current: index("current"), viewport: viewport!, lastCenter: last)
            return "{\"id\":\(id(r.index)),\"snapped\":\(r.snapped)}"
        default: XCTFail("unknown op \(c.op)"); return ""
        }
    }
    static func expected(_ c: Case) -> String {
        switch c.raw["expect"] {
        case let s as String: return "\"\(s)\""
        case let o as [String: Any]: return "{\"id\":\((o["id"] as? String).map { "\"\($0)\"" } ?? "null"),\"snapped\":\(o["snapped"] as! Bool)}"
        default: return "null"
        }
    }

    func testEverySharedCasePasses() {
        let cases = Self.cases
        XCTAssertGreaterThanOrEqual(cases.count, 25)
        XCTAssertEqual(Set(cases.map(\.op)), ["next", "initial", "snap"])
        for c in cases { XCTAssertEqual(Self.answer(c), Self.expected(c), c.name) }
    }

    func testTheAppKeepsTheSameNumbersAsTheFile() {
        let rules = Self.file["rules"] as! [String: NSNumber]
        let mine = PickRules.standard
        XCTAssertEqual(rules["coneDegrees"]?.doubleValue, mine.coneDegrees)
        XCTAssertEqual(rules["sideWeight"]?.doubleValue, mine.sideWeight)
        XCTAssertEqual(rules["bandBonus"]?.doubleValue, mine.bandBonus)
        XCTAssertEqual(rules["overlap"]?.doubleValue, mine.overlap)
        XCTAssertEqual(rules.count, 4)
    }

    /// Changing any of the four numbers on this side fails at least one shared case.
    func testAChangedRuleBreaksASharedCase() {
        var mutations: [(String, PickRules.Constants)] = []
        var r = PickRules.standard; r.coneDegrees = 45; mutations.append(("coneDegrees", r))
        r = PickRules.standard; r.sideWeight = 1; mutations.append(("sideWeight", r))
        r = PickRules.standard; r.bandBonus = 0; mutations.append(("bandBonus", r))
        r = PickRules.standard; r.overlap = 0; mutations.append(("overlap", r))
        for (name, rules) in mutations {
            let failing = Self.cases.filter { $0.op == "next" && Self.answer($0, rules: rules) != Self.expected($0) }
            XCTAssertFalse(failing.isEmpty, name)
        }
    }

    /// AX viewports are screens, which need not sit at 0, 0 (the web side's always do).
    func testAViewportAwayFromTheOriginWorks() {
        let screen = PickRect(left: -1440, top: 0, width: 1440, height: 900)
        let items = [PickRect(left: -1400, top: 50, width: 80, height: 20), PickRect(left: 100, top: 50, width: 80, height: 20)]
        XCTAssertEqual(PickRules.pickInitial(items, viewport: screen, focused: 1), 0, "the focused item is on another screen")
        XCTAssertEqual(PickRules.snap(items, current: 1, viewport: screen, lastCenter: CGPoint(x: 140, y: 60)).index, 0)
    }
}
