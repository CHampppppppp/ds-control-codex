import DSProtocol
import DSRuntime
import Foundation
import XCTest

/// KBD-GLIDE: what a finger on the touchpad moves the floating keyboard's focus by. Runs on every system.
final class PadKeyboardGlideTests: XCTestCase {
    /// KBD-GLIDE: slides `points` (each a report 10 ms after the last) and adds up what comes out, in keys.
    private func glide(_ g: inout PadKeyboardGlide, _ points: [(Int, Int)], id: Int = 1, from: Double = 0, every: Double = 0.01) -> (x: Double, y: Double, fresh: Int) {
        var sum = (x: 0.0, y: 0.0, fresh: 0)
        for (i, p) in points.enumerated() {
            if let s = g.receive([.init(id: id, x: p.0, y: p.1)], at: from + Double(i) * every) { sum.x += s.x; sum.y += s.y; sum.fresh += s.fresh ? 1 : 0 }
        }
        return sum
    }

    func testTheGlideCountsHowFarNotWhere() {
        var sums: [Double] = []
        for start in [100, 900] {
            var g = PadKeyboardGlide()
            let s = glide(&g, (0...60).map { (start + $0 * 6, 500) })   // 600 units a second
            sums.append(s.x); XCTAssertEqual(s.y, 0); XCTAssertEqual(s.fresh, 1)
        }
        XCTAssertEqual(sums[0], sums[1], accuracy: 0.0001, "the same slide wherever it starts")
        XCTAssertEqual(sums[0], 3.3, accuracy: 0.3, "360 units, less the start")
        var g = PadKeyboardGlide()
        _ = glide(&g, [(100, 500), (300, 500)])
        XCTAssertNil(g.receive([], at: 0.1)); XCTAssertNil(g.receive([.init(id: 2, x: 1800, y: 900)], at: 0.2), "lifted and landed elsewhere: no jump")
        XCTAssertNil(g.receive([.init(id: 3, x: 50, y: 50), .init(id: 2, x: 1800, y: 900)], at: 0.21), "a second finger changes nothing")
    }

    /// What decides is the finger's speed: the same way slid slowly is nothing, at an ordinary speed a few keys, quickly more.
    func testTheGlideGoesBySpeed() {
        func slid(_ perReport: Int) -> Double { var g = PadKeyboardGlide(); return glide(&g, (0...(360 / perReport)).map { (300 + $0 * perReport, 500) }).x }
        XCTAssertEqual(slid(1), 0, "a thumb that drifts (3 mm a second), however far")
        XCTAssertGreaterThan(slid(6), 3); XCTAssertGreaterThan(slid(30), slid(6) * 1.4)
        var g = PadKeyboardGlide(), at = 0.0, most = 0.0
        // A thumb wavering a millimetre either way, five times a second, for ten seconds: never as far as the next cap.
        for i in 0...2500 {
            if let s = g.receive([.init(id: 1, x: 900 + Int(33 * sin(Double(i) * 0.004 * 2 * .pi * 5)), y: 500)], at: Double(i) * 0.004) { at = (s.fresh ? 0 : at) + s.x }
            most = max(most, abs(at))
        }
        XCTAssertLessThan(most, 0.8)
        // Bluetooth reports arriving in clumps: about as far as evenly spaced ones.
        var even = PadKeyboardGlide(), clumped = PadKeyboardGlide(), a = 0.0, b = 0.0
        for i in 0...150 {
            let p = [TouchpadInput.Contact(id: 1, x: 300 + i * 4, y: 500)]
            a += even.receive(p, at: Double(i) * 0.004)?.x ?? 0; b += clumped.receive(p, at: Double(i / 4 * 4) * 0.004 + Double(i % 4) * 0.0002)?.x ?? 0
        }
        XCTAssertEqual(a, b, accuracy: a * 0.15)
    }

    func testTheGlideKeepsToARowAndStartsAnewAfterARest() {
        var g = PadKeyboardGlide()
        var s = glide(&g, (0...30).map { (300 + $0 * 30, 500 + $0 * 9) })
        XCTAssertGreaterThan(s.x, 5); XCTAssertEqual(s.y, 0, "a slide along a row that leans a little stays in it")
        g = .init()
        s = glide(&g, (0...30).map { (300 + $0 * 20, 200 + $0 * 25) })
        XCTAssertGreaterThan(s.x, 3); XCTAssertGreaterThan(s.y, 3, "a real diagonal goes both ways")
        g = .init()
        _ = glide(&g, (0...5).map { (300 + $0 * 30, 500) })
        s = glide(&g, Array(repeating: (450, 500), count: 30) + (1...6).map { (450 + $0 * 10, 500) }, from: 0.06)
        XCTAssertEqual(s.fresh, 1, "from the middle of the cap"); XCTAssertLessThan(s.x, 0.5)
    }
}
