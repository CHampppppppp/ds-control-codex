import AppKit
import XCTest
@testable import DSTesting
@testable import ds_pad

/// S9 of the shape scan (design.md §3.17 「客场的壳」, SHAPE-10): what the App puts over other apps is rounded only from the
/// ladder (`AwayShape`, the page's `--round-*` with the same names and values), every floating window's outermost layer is a
/// rounded shell, and a slanted outline is only ever a page's.
final class AwayShapeTests: XCTestCase {
    private static let root = Repository.root
    private static func swiftFiles() throws -> [(path: String, text: String)] {
        let base = root.appendingPathComponent("Sources/ds-pad")
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil))
        return try walk.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map {
            (String($0.path.dropFirst(root.path.count + 1)), try String(contentsOf: $0, encoding: .utf8))
        }
    }
    /// Lines with `pattern`, outside `//` comments: file:line: text.
    private static func hits(_ pattern: String, in files: [(path: String, text: String)], where keep: (String) -> Bool = { _ in true }) throws -> [String] {
        let regex = try NSRegularExpression(pattern: pattern)
        return files.flatMap { file in
            file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, raw -> String? in
                let line = String(raw.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                let range = NSRange(line.startIndex..., in: line)
                return regex.matches(in: line, range: range).contains { keep((line as NSString).substring(with: $0.range)) }
                    ? "\(file.path):\(index + 1): \(raw.trimmingCharacters(in: .whitespaces))" : nil
            }
        }
    }

    func testTheLadderIsThePagesLadder() throws {
        let css = try String(contentsOf: Self.root.appendingPathComponent("ui/src/theme/lift.css"), encoding: .utf8)
        XCTAssertTrue(css.contains("--round-panel: \(Int(AwayShape.panel))px;"), "the same on the page")
    }

    /// A corner is a name from the ladder (or a capsule of a height), never a number written at the call.
    func testCornersComeOnlyFromTheLadder() throws {
        let files = try Self.swiftFiles().filter { !$0.path.hasSuffix("/AwayShape.swift") }
        let corners = try Self.hits(#"(?:cornerRadius\s*=|corner(?:Width|Height)\s*:|[xy]Radius\s*:)\s*[^,)\n]*"#, in: files) {
            !$0.contains("AwayShape.")
        }
        XCTAssertEqual(corners, [], "round with AwayShape.panel")
        let roundedSystem = try Self.hits(#"\bRoundedRectangle\b|\.clipShape\(|\bcornerCurve\b"#, in: files)
        XCTAssertEqual(roundedSystem, [], "no other way to round")
    }

    /// Native code draws no outline by hand: a slant is a page's, from its cut variables.
    func testNothingIsDrawnByHand() throws {
        XCTAssertEqual(try Self.hits(#"\baddLine\(|\bNSBezierPath\b|\bskew|\baddCurve\("#, in: try Self.swiftFiles()), [])
    }

    /// Every shell over another app is rounded from the ladder: the marks and the Agent's strip, the floating
    /// keyboard (their pages). The memo panel's shell: MemoPanelLayoutTests.
    func testEveryShellIsRounded() throws {
        let marks = try String(contentsOf: Self.root.appendingPathComponent("ui/src/pick/pick.css"), encoding: .utf8)
        for (rule, corner) in [(".pick-ring, .pick-candidate", "var(--round-hud)"), (".pick-island", "var(--round-hud)"), (".pick-bar", "999px"), (".pick-strip", "var(--round-hud)")] {
            let start = try XCTUnwrap(marks.range(of: "\n\(rule) {"), rule)
            XCTAssertTrue(marks[start.upperBound...].prefix { $0 != "}" }.contains("border-radius: \(corner)"), rule)
        }
        XCTAssertEqual(marks.components(separatedBy: "clip-path: polygon(").count - 1, 1, "the marks have exactly one slanted piece, the bubble's")
        XCTAssertNotNil(marks.range(of: #"clip-path: polygon\(calc\(var\(--h\) \* var\(--cut-tl"#, options: .regularExpression))
        let keyboard = try String(contentsOf: Self.root.appendingPathComponent("ui/src/keyboard/keyboard.css"), encoding: .utf8)
        XCTAssertNotNil(keyboard.range(of: #"\.floating-keyboard \{[^}]*border-radius: var\(--round-panel\)"#, options: .regularExpression), "the keyboard's plate")
        XCTAssertNotNil(keyboard.range(of: #"\.floating-keyboard \.mac-keycap \{[^}]*border-radius: var\(--round-token\)"#, options: .regularExpression), "its caps")
        // Its one slant: the page's cut variables, as every slant on the page.
        XCTAssertEqual(keyboard.components(separatedBy: "clip-path: polygon(").count - 1, 1, "the keyboard has exactly one slanted piece")
        XCTAssertNotNil(keyboard.range(of: #"clip-path: polygon\(calc\(var\(--h\) \* var\(--cut-tl"#, options: .regularExpression))
    }
}
