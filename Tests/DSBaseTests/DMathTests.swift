import DSBase
import Foundation
import XCTest

/// DMath (XP-103): how close each function is to the true value, the special cases, and — the reason it exists — that
/// every system gives the same bits.
final class DMathTests: XCTestCase {
    private typealias One = (Double) -> Double
    private typealias Two = (Double, Double) -> Double
    private static let one: [String: One] = [
        "exp": { DMath.exp($0) }, "log": { DMath.log($0) }, "log10": { DMath.log10($0) }, "sin": { DMath.sin($0) }, "cos": { DMath.cos($0) },
        "tan": { DMath.tan($0) }, "atan": { DMath.atan($0) }, "tanh": { DMath.tanh($0) }, "cbrt": { DMath.cbrt($0) },
    ]
    private static let two: [String: Two] = [
        "atan2": { DMath.atan2($0, $1) }, "pow": { DMath.pow($0, $1) }, "powwide": { DMath.pow($0, $1) }, "hypot": { DMath.hypot($0, $1) },
    ]
    /// The math library of the system the test runs on: only to count how often it agrees, never to judge by.
    private static let systemOne: [String: One] = [
        "exp": { Foundation.exp($0) }, "log": { Foundation.log($0) }, "log10": { Foundation.log10($0) }, "sin": { Foundation.sin($0) },
        "cos": { Foundation.cos($0) }, "tan": { Foundation.tan($0) }, "atan": { Foundation.atan($0) }, "tanh": { Foundation.tanh($0) },
        "cbrt": { Foundation.cbrt($0) },
    ]
    private static let systemTwo: [String: Two] = [
        "atan2": { Foundation.atan2($0, $1) }, "pow": { Foundation.pow($0, $1) }, "powwide": { Foundation.pow($0, $1) },
        "hypot": { Foundation.hypot($0, $1) },
    ]

    /// The farthest a result may be from the correctly rounded one, in units in the last place. What was measured
    /// over 20,000 inputs a function, with nothing to spare: a change that makes one
    /// worse shows here.
    private static let allowed: [String: UInt64] = [
        "exp": 1, "log": 1, "log10": 1, "sin": 1, "cos": 1, "tan": 1, "atan": 1, "atan2": 1, "tanh": 1, "pow": 1, "powwide": 1, "cbrt": 1, "hypot": 1,
    ]

    private static func distance(_ a: Double, _ b: Double) -> UInt64 {
        guard a.isFinite, b.isFinite, a.sign == b.sign else { return a == b ? 0 : .max }
        return a.bitPattern > b.bitPattern ? a.bitPattern - b.bitPattern : b.bitPattern - a.bitPattern
    }

    /// Each row of the table: a function, its input, and the true result rounded to the nearest Double, worked out
    /// at 80 digits by a separate implementation. `DSBASE_MATH_REFERENCE` names a larger table to measure against.
    func testCloseToTheTrueValues() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/math-reference.txt")
        let file = ProcessInfo.processInfo.environment["DSBASE_MATH_REFERENCE"].map { URL(fileURLWithPath: $0) } ?? fixture
        let text = try String(contentsOf: file, encoding: .utf8)
        var worst: [String: (UInt64, String)] = [:], count: [String: Int] = [:], exact: [String: Int] = [:]
        var systemSame: [String: Int] = [:], systemExact: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")
            let name = String(words[0])
            let numbers = try words.dropFirst().map { try XCTUnwrap(UInt64($0, radix: 16)) }.map { Double(bitPattern: $0) }
            let result: Double, system: Double
            if let function = Self.one[name], numbers.count == 2 { result = function(numbers[0]); system = Self.systemOne[name]!(numbers[0]) }
            else if let function = Self.two[name], numbers.count == 3 { result = function(numbers[0], numbers[1]); system = Self.systemTwo[name]!(numbers[0], numbers[1]) }
            else { XCTFail("unreadable row: \(line)"); continue }
            if system.bitPattern == result.bitPattern { systemSame[name, default: 0] += 1 }
            if system.bitPattern == numbers.last!.bitPattern { systemExact[name, default: 0] += 1 }
            let off = Self.distance(result, numbers.last!)
            count[name, default: 0] += 1
            if off == 0 { exact[name, default: 0] += 1 }
            if off > worst[name]?.0 ?? 0 { worst[name] = (off, "\(line) gives \(String(result.bitPattern, radix: 16))") }
        }
        XCTAssertEqual(Set(count.keys), Set(Self.allowed.keys), "the table has rows for every function")
        for name in count.keys.sorted() {
            let most = worst[name]?.0 ?? 0
            print("DMATH \(name): \(count[name]!) rows, \(exact[name] ?? 0) exactly rounded, farthest \(most) ulp; this system's own library: \(systemExact[name] ?? 0) exactly rounded, \(systemSame[name] ?? 0) the same bits as DMath")
            XCTAssertLessThanOrEqual(most, Self.allowed[name] ?? 0, "\(name): \(worst[name]?.1 ?? "")")
        }
    }

    func testSpecialValues() {
        func same(_ a: Double, _ b: Double, _ what: String, line: UInt = #line) {
            XCTAssertTrue(a.bitPattern == b.bitPattern || (a.isNaN && b.isNaN), "\(what): \(a) is not \(b)", line: line)
        }
        let inf = Double.infinity, nan = Double.nan
        same(DMath.exp(0), 1, "exp 0"); same(DMath.exp(-0.0), 1, "exp -0"); same(DMath.exp(inf), inf, "exp inf"); same(DMath.exp(-inf), 0, "exp -inf")
        same(DMath.exp(nan), nan, "exp nan"); same(DMath.exp(710), inf, "exp 710"); same(DMath.exp(-746), 0, "exp -746"); same(DMath.exp(1e300), inf, "exp big")
        same(DMath.exp(1), 0x1.5bf0a8b145769p+1, "e"); same(DMath.exp(-745), 5e-324, "the smallest result")
        same(DMath.exp(709.782712893384), 0x1.fffffffffff2ap+1023, "the largest result but for a hair")
        same(DMath.log(1), 0, "log 1"); same(DMath.log(0), -inf, "log 0"); same(DMath.log(-0.0), -inf, "log -0"); same(DMath.log(-1), nan, "log -1")
        same(DMath.log(inf), inf, "log inf"); same(DMath.log(nan), nan, "log nan"); same(DMath.log(5e-324), -0x1.74385446d71c3p+9, "log of the smallest")
        same(DMath.log(2), 0x1.62e42fefa39efp-1, "ln 2"); same(DMath.log(.greatestFiniteMagnitude), 0x1.62e42fefa39efp+9, "log of the largest")
        for n in 0...22 { same(DMath.log10(Double("1e\(n)")!), Double(n), "log10 of 10^\(n)") }
        same(DMath.log10(0), -inf, "log10 0"); same(DMath.log10(-1), nan, "log10 -1"); same(DMath.log10(inf), inf, "log10 inf")
        same(DMath.log10(0.001), -3, "log10 0.001"); same(DMath.log10(2), 0x1.34413509f79ffp-2, "log10 2")

        same(DMath.sin(0), 0, "sin 0"); same(DMath.sin(-0.0), -0.0, "sin -0"); same(DMath.cos(0), 1, "cos 0"); same(DMath.tan(-0.0), -0.0, "tan -0")
        same(DMath.sin(inf), nan, "sin inf"); same(DMath.cos(-inf), nan, "cos -inf"); same(DMath.tan(nan), nan, "tan nan")
        same(DMath.sin(1e-10), 1e-10, "sin of something tiny"); same(DMath.cos(1e-10), 1, "cos of something tiny")
        same(DMath.sin(DMath.pi), 0x1.1a62633145c07p-53, "sin of the Double nearest π is what π lacks"); same(DMath.cos(DMath.pi), -1, "cos π")
        same(DMath.sin(DMath.pi / 2), 1, "sin π/2"); same(DMath.cos(DMath.pi / 2), 0x1.1a62633145c07p-54, "cos π/2"); same(DMath.pi, Double.pi, "π")
        same(DMath.atan(0), 0, "atan 0"); same(DMath.atan(-0.0), -0.0, "atan -0"); same(DMath.atan(inf), DMath.pi / 2, "atan inf")
        same(DMath.atan(-inf), -DMath.pi / 2, "atan -inf"); same(DMath.atan(1), DMath.pi / 4, "atan 1"); same(DMath.atan(nan), nan, "atan nan")
        same(DMath.tanh(0), 0, "tanh 0"); same(DMath.tanh(-0.0), -0.0, "tanh -0"); same(DMath.tanh(inf), 1, "tanh inf"); same(DMath.tanh(-inf), -1, "tanh -inf")
        same(DMath.tanh(40), 1, "tanh 40"); same(DMath.tanh(nan), nan, "tanh nan"); same(DMath.tanh(1e-30), 1e-30, "tanh tiny")

        let pi = DMath.pi
        let quadrants: [(Double, Double, Double)] = [
            (0, 1, 0), (-0.0, 1, -0.0), (0, -1, pi), (-0.0, -1, -pi), (0, 0, 0), (-0.0, 0, -0.0), (0, -0.0, pi), (-0.0, -0.0, -pi),
            (1, 0, pi / 2), (-1, 0, -pi / 2), (1, -0.0, pi / 2), (1, 1, pi / 4), (1, -1, 3 * pi / 4), (-1, -1, -3 * pi / 4), (-1, 1, -pi / 4),
            (inf, inf, pi / 4), (inf, -inf, 3 * pi / 4), (-inf, inf, -pi / 4), (-inf, -inf, -3 * pi / 4), (1, inf, 0), (-1, inf, -0.0), (1, -inf, pi),
            (-1, -inf, -pi), (inf, 1, pi / 2), (-inf, -1, -pi / 2), (nan, 1, nan), (1, nan, nan), (1e-320, 1e300, 0), (1e-320, -1e300, pi), (1e300, 1e-320, pi / 2),
        ]
        for (y, x, angle) in quadrants { same(DMath.atan2(y, x), angle, "atan2(\(y), \(x))") }

        same(DMath.cbrt(0), 0, "cbrt 0"); same(DMath.cbrt(-0.0), -0.0, "cbrt -0"); same(DMath.cbrt(inf), inf, "cbrt inf"); same(DMath.cbrt(-inf), -inf, "cbrt -inf")
        for n in 1...200 { same(DMath.cbrt(Double(n * n * n)), Double(n), "cbrt of \(n) cubed"); same(DMath.cbrt(-Double(n * n * n)), -Double(n), "cbrt of -\(n) cubed") }
        same(DMath.cbrt(1e-300), 0x1.bff2ee48e053p-333, "cbrt of something small"); same(DMath.cbrt(5e-324), 0x1p-358, "cbrt of the smallest")
        same(DMath.hypot(3, 4), 5, "3 4 5"); same(DMath.hypot(-5, 12), 13, "5 12 13"); same(DMath.hypot(0, 0), 0, "hypot 0 0"); same(DMath.hypot(inf, nan), inf, "hypot inf nan")
        same(DMath.hypot(nan, 1), nan, "hypot nan"); same(DMath.hypot(0x3p1000, 0x4p1000), 0x5p1000, "no overflow on the way"); same(DMath.hypot(0x3p-1000, 0x4p-1000), 0x5p-1000, "no underflow on the way")
        same(DMath.hypot(0, -7), 7, "hypot 0 -7")
    }

    func testPowers() {
        func same(_ a: Double, _ b: Double, _ what: String, line: UInt = #line) {
            XCTAssertTrue(a.bitPattern == b.bitPattern || (a.isNaN && b.isNaN), "\(what): \(a) is not \(b)", line: line)
        }
        let inf = Double.infinity, nan = Double.nan
        // IEEE 754 / C Annex F, case by case.
        let cases: [(Double, Double, Double)] = [
            (nan, 0, 1), (5, 0, 1), (0, 0, 1), (inf, -0.0, 1), (1, nan, 1), (1, inf, 1), (1, -inf, 1), (nan, 2, nan), (2, nan, nan),
            (-1, inf, 1), (-1, -inf, 1), (0.5, inf, 0), (0.5, -inf, inf), (-0.5, inf, 0), (2, inf, inf), (2, -inf, 0), (-2, -inf, 0), (-2, inf, inf),
            (0, -1, inf), (-0.0, -1, -inf), (0, -3, inf), (-0.0, -3, -inf), (0, -2, inf), (-0.0, -2, inf), (0, -0.5, inf), (-0.0, -0.5, inf),
            (0, 3, 0), (-0.0, 3, -0.0), (0, 2, 0), (-0.0, 2, 0), (0, 0.5, 0), (-0.0, 0.5, 0),
            (-inf, -3, -0.0), (-inf, -2, 0), (-inf, -0.5, 0), (-inf, 3, -inf), (-inf, 2, inf), (-inf, 0.5, inf), (inf, -1, 0), (inf, 0.1, inf),
            (-8, 1.0 / 3, nan), (-2, 0.5, nan), (-2, 3, -8), (-2, 2, 4), (-2, -1, -0.5), (-2, -2, 0.25), (-1, 1e300, 1), (-1, 9007199254740991, -1), (-1, 9007199254740992, 1),
            (2, 10, 1024), (2, -10, 0x1p-10), (2, 1023, 0x1p1023), (2, 1024, inf), (2, -1074, 5e-324), (2, -1075, 0), (2, 0.5, 2.0.squareRoot()),
            (10, 3, 1000), (10, -3, 0.001), (10, 22, 1e22), (10, -22, 1e-22), (3, 4, 81), (1.5, 2, 2.25), (7, 1, 7), (0.1, 2, 0.1 * 0.1), (4, 0.5, 2),
            (5, -1, 0.2), (9, 0.5, 3), (1e200, 2, inf), (1e-200, 2, 0), (1e200, -2, 0), (1e-200, -2, inf), (0.5, 2000, 0), (0.5, -2000, inf),
            (1.0000000000000002, 1e20, inf), (0.9999999999999999, 1e20, 0), (2, 1e300, inf), (2, -1e300, 0),
        ]
        for (x, y, expected) in cases { same(DMath.pow(x, y), expected, "pow(\(x), \(y))") }
        // Whole powers that a Double holds are exact: ten to the n is how a number is rounded to n decimals.
        for n in 0...22 { same(DMath.pow(10, Double(n)), Double("1e\(n)")!, "10^\(n)") }
        for n in -22...(-1) { same(DMath.pow(10, Double(n)), Double("1e\(n)")!, "10^\(n)") }
        for n in -1074...1023 { same(DMath.pow(2, Double(n)), Double(sign: .plus, exponent: n, significand: 1), "2^\(n)") }
        for base in 2...12 { var product = 1.0; for n in 1...12 { product *= Double(base); same(DMath.pow(Double(base), Double(n)), product, "\(base)^\(n)") } }
        // A whole power of a fraction that is not exact still comes out rounded once: the nearest Double.
        same(DMath.pow(0.1, 3), 0.0010000000000000002, "the Double 0.1, cubed"); same(DMath.pow(1.1, 10), 0x1.4bffc0c03023ep+1, "1.1^10")
    }

    func testOddAndEven() {
        var state: UInt64 = 42
        func next() -> Double {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9; z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return Double((z ^ (z >> 31)) >> 11) * 0x1p-53
        }
        for _ in 0..<2000 {
            let x = (next() - 0.5) * 200, y = (next() - 0.5) * 200
            XCTAssertEqual(DMath.sin(-x), -DMath.sin(x)); XCTAssertEqual(DMath.cos(-x), DMath.cos(x)); XCTAssertEqual(DMath.tan(-x), -DMath.tan(x))
            XCTAssertEqual(DMath.atan(-x), -DMath.atan(x)); XCTAssertEqual(DMath.tanh(-x), -DMath.tanh(x)); XCTAssertEqual(DMath.cbrt(-x), -DMath.cbrt(x))
            XCTAssertEqual(DMath.atan2(-y, x), -DMath.atan2(y, x)); XCTAssertEqual(DMath.hypot(x, y), DMath.hypot(-y, x))
            XCTAssertEqual(DMath.pow(abs(x), 2), x * x); XCTAssertEqual(DMath.pow(abs(x), 1), abs(x)); XCTAssertEqual(DMath.pow(abs(x), 0.5), abs(x).squareRoot())
            let s = DMath.sin(x), c = DMath.cos(x)
            XCTAssertEqual(s * s + c * c, 1, accuracy: 4e-16)
        }
    }

    func testSinglePrecision() {
        XCTAssertEqual(DMath.sin(Float(0.5)), Float(DMath.sin(0.5))); XCTAssertEqual(DMath.cos(Float(0.5)), Float(DMath.cos(0.5)))
        XCTAssertEqual(DMath.exp(Float(1)), 2.7182817); XCTAssertEqual(DMath.log(Float(10)), 2.3025851); XCTAssertEqual(DMath.log10(Float(1000)), 3)
        XCTAssertEqual(DMath.pow(Float(2), Float(0.5)), Float(2).squareRoot()); XCTAssertEqual(DMath.pow(Float(10), Float(2)), 100)
        XCTAssertEqual(DMath.tan(Float(0.25)), Float(DMath.tan(0.25))); XCTAssertEqual(DMath.atan(Float(1)), 0x1.921fb6p-1)
        XCTAssertEqual(DMath.atan2(Float(1), Float(-1)), Float(0x1.2d97c7f3321d2p+1)); XCTAssertEqual(DMath.tanh(Float(0.5)), Float(DMath.tanh(0.5)))
        XCTAssertEqual(DMath.cbrt(Float(27)), 3); XCTAssertEqual(DMath.hypot(Float(3), Float(4)), 5)
    }

    /// Not a check of speed, a record of it, beside the system's own library: a synthesiser calls these for every sample.
    func testSpeedIsRecorded() {
        let inputs = (0..<200_000).map { Double($0) * 0.001 + 0.1 }
        func time(_ name: String, _ function: (Double) -> Double) {
            let started = Date()
            var sum = 0.0
            for x in inputs { sum += function(x) }
            let each = Date().timeIntervalSince(started) / Double(inputs.count) * 1e9
            print("DMATH-SPEED \(name): \(Int(each.rounded())) ns a call")
            XCTAssertFalse(sum.isNaN)
        }
        time("DMath.sin") { DMath.sin($0) }; time("system sin") { Foundation.sin($0) }
        time("DMath.exp") { DMath.exp($0 * 0.01) }; time("system exp") { Foundation.exp($0 * 0.01) }
        time("DMath.log") { DMath.log($0) }; time("system log") { Foundation.log($0) }
        time("DMath.pow") { DMath.pow($0, 2.2) }; time("system pow") { Foundation.pow($0, 2.2) }
        time("DMath.atan2") { DMath.atan2($0, 3) }; time("system atan2") { Foundation.atan2($0, 3) }
        time("DMath.tanh") { DMath.tanh($0 * 0.01) }; time("system tanh") { Foundation.tanh($0 * 0.01) }
    }

    // MARK: The same bits on every system

    /// 20,000 inputs a function from a fixed generator, and the SHA-256 of all the results' bits. The hashes were
    /// recorded on Windows on x86-64; a system or a processor that rounds any one result another way fails here.
    func testTheSameBitsOnEverySystem() {
        let recorded: [String: String] = [
            "exp": "492f2100374a844cf1ef59e8a2ca63b1a005e8cb61a30408480ee8b338eb3602",
            "log": "e2b942b2e5c541439e7a83f2f57532941fe060795924895b52c80dfb25907053",
            "log10": "da5a087e4733f9a1716fcf763d3f60dbd1dcc00cca8d2465421fdb1d82cd65c5",
            "sin": "d155fce66ecb5c163cf8ff924251c4f92f673070c82d4f247a4c05f07bae5415",
            "cos": "d937299e87df3db24fd17cbf2b5da08d3e1e46ce37427537fbcdc9a2237abe84",
            "tan": "2aea4c295fce368f4f39da57da501206966429ab18d13c0cd8ff004ca43d40fe",
            "atan": "382f6015f6aa4502ec68ca4f315dc4f96cf6e048923796d9b8ad7f34369b6dde",
            "atan2": "137bd696c2afc40762b54667736e606be63e5f11792294f33333c73c3d087c57",
            "tanh": "2682ab4042388822f697acca9bf9fe98be9cbc6a5aa2931077d4d7b482e0c89d",
            "pow": "ae19b97cf433afe9e1aac38ea7ed916599dd45a3e7c9a08592e2d4c88f20d9f5",
            "cbrt": "c90724269fd508eef70e5071ab9fd203f2020dee05eb296a2486258d8bfe0307",
            "hypot": "424dc2334099a8c186da495dec2e3de5e162cbea4be3f9ec91263bb2f902ecf7",
            "sin, single": "3aaba60fb4c299635572ae433c564f48314a2278a2398ebbc68d84ad8d40f320",
        ]
        var state: UInt64 = 0x44534d617468
        func word() -> UInt64 {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9; z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return z ^ (z >> 31)
        }
        func unit() -> Double { Double(word() >> 11) * 0x1p-53 }
        /// A magnitude anywhere from 2^low to 2^high, either sign.
        func wide(_ low: Int, _ high: Int) -> Double {
            let exponent = low + Int(word() % UInt64(high - low))
            return Double(sign: word() & 1 == 0 ? .plus : .minus, exponent: exponent, significand: 1 + unit())
        }
        func angle() -> Double {
            switch word() % 4 {
            case 0: return (unit() - 0.5) * 8
            case 1: return (unit() - 0.5) * 2000
            case 2: return wide(-30, 28)
            default: return Double(word() % 1_000_000) * 0x1.921fb54442d18p+0
            }
        }
        let sweeps: [(String, () -> Double)] = [
            ("exp", { DMath.exp(word() % 2 == 0 ? (unit() - 0.5) * 1480 : (unit() - 0.5) * 4) }),
            ("log", { DMath.log(abs(word() % 2 == 0 ? wide(-1022, 1023) : 0.6 + unit())) }),
            ("log10", { DMath.log10(abs(word() % 2 == 0 ? wide(-1022, 1023) : 0.6 + unit())) }),
            ("sin", { DMath.sin(angle()) }), ("cos", { DMath.cos(angle()) }), ("tan", { DMath.tan(angle()) }),
            ("atan", { DMath.atan(word() % 2 == 0 ? wide(-40, 40) : (unit() - 0.5) * 4) }),
            ("atan2", { DMath.atan2(wide(-20, 20), wide(-20, 20)) }),
            ("tanh", { DMath.tanh(word() % 2 == 0 ? (unit() - 0.5) * 44 : (unit() - 0.5) * 1.5) }),
            ("pow", { DMath.pow(abs(wide(-10, 10)), word() % 4 == 0 ? Double(Int(word() % 41) - 20) : (unit() - 0.5) * 40) }),
            ("cbrt", { DMath.cbrt(wide(-1022, 1023)) }),
            ("hypot", { DMath.hypot(wide(-600, 600), wide(-600, 600)) }),
            ("sin, single", { Double(DMath.sin(Float(angle()))) }),
        ]
        for (name, function) in sweeps {
            var hasher = SHA256()
            for _ in 0..<20_000 {
                let bits = function().bitPattern
                hasher.update((0..<8).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) })
            }
            let hash = SHA256.hexadecimal(hasher.finalize())
            print("DMATH-BITS \"\(name)\": \"\(hash)\",")
            XCTAssertEqual(hash, recorded[name], "\(name): not the bits recorded")
        }
    }
}
