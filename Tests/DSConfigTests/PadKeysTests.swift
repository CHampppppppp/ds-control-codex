import Foundation
import XCTest
@testable import DSConfig

/// KEY-ICONS (maintainer 2026-12-07): one table of key roles, `ui/src/components/input-icons/keys.json`, read by the
/// page and (through the generated `PadKeys+Table.swift`) by the app; and no key character drawn on a screen.
final class PadKeysTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let regenerate = "the Swift copy of ui/src/components/input-icons/keys.json is stale: run `node scripts/gen-pad-keys.mjs`"

    func testTheSwiftTableIsTheJSON() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("ui/src/components/input-icons/keys.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let roles = try XCTUnwrap(json["roles"] as? [String: [String: [String]]])
        let keys = try XCTUnwrap(json["keys"] as? [String: [String: String]])
        XCTAssertEqual(Set(PadRole.allCases.map(\.rawValue)), Set(roles["pad"]?.keys ?? [:].keys), Self.regenerate)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: PadKeys.roles.map { ($0.key.rawValue, $0.value) }), roles["pad"], Self.regenerate)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: PadKeys.swapped.map { ($0.key.rawValue, $0.value) }), roles["swapped"], Self.regenerate)
        XCTAssertEqual(PadKeys.symbols, keys.compactMapValues { $0["symbol"] }, Self.regenerate)
        XCTAssertEqual(PadKeys.icons, keys.compactMapValues { $0["icon"] }, Self.regenerate)
        for (key, icon) in PadKeys.icons {
            let file = Self.root.appendingPathComponent("ui/public/input-icons/playstation/\(icon).svg")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "\(key): no icon file \(icon).svg")
        }
    }

    func testTheSwapMovesConfirmAndBackOnly() {
        XCTAssertEqual(PadKeys.keys(for: .confirm, swapConfirm: false), ["cross"])
        XCTAssertEqual(PadKeys.keys(for: .back, swapConfirm: false), ["circle"])
        XCTAssertEqual(PadKeys.keys(for: .confirm, swapConfirm: true), ["circle"])
        XCTAssertEqual(PadKeys.keys(for: .back, swapConfirm: true), ["cross"])
        XCTAssertEqual(PadKeys.keys(for: .menu, swapConfirm: true), ["square"])
        XCTAssertEqual(PadKeys.keys(for: .escape, swapConfirm: true), ["triangle"])
        XCTAssertEqual(PadKeys.symbol(for: .confirm, swapConfirm: true), PadKeys.symbols["circle"])
        XCTAssertEqual(PadKeys.symbol(for: .lr, swapConfirm: false), "← →")
    }

    /// The CLI's and the combo sentences' key names are the same table's.
    func testTextNamesComeFromTheTable() {
        for (key, symbol) in PadKeys.symbols {
            XCTAssertEqual(Bindings.labels[key], symbol, key)
            XCTAssertEqual(DescribeGesture.inputName(key), symbol, key)
        }
    }

    /// Files whose string literals may hold a key character, and why. Everything else that draws a hint names a role
    /// (`PickBar.Hint(role:)`, `PadKeys.keys(for:)`) and is drawn as the key's icon; text for the CLI and the Agent
    /// comes from `PadKeys.symbols` or the dictionary.
    static let allowed: [String: String] = [
        "Sources/DSConfig/PadKeys+Table.swift": "the table itself",
        "Sources/DSRuntime/AppLogEvent.swift": "matches a helper's log line, never shown",
        "Sources/ds-trigger-test/main.swift": "a terminal test tool",
    ]
    static let glyphs = CharacterSet(charactersIn: "✕○□△")

    func testNoKeyCharacterIsWrittenIntoAHint() throws {
        var found: [String] = []
        let folders = ["Sources", "browser-extension/content_scripts"]
        for folder in folders {
            let base = Self.root.appendingPathComponent(folder)
            let files = try XCTUnwrap(FileManager.default.enumerator(atPath: base.path)).compactMap { $0 as? String }
            for file in files where file.hasSuffix(".swift") || file.hasSuffix(".js") {
                let path = "\(folder)/\(file)".replacingOccurrences(of: "\\", with: "/")   // Windows lists with back slashes
                guard Self.allowed[path] == nil else { continue }
                let text = try String(contentsOf: base.appendingPathComponent(file), encoding: .utf8)
                for (number, line) in text.components(separatedBy: "\n").enumerated() where Self.literalHasGlyph(line) {
                    found.append("\(path):\(number + 1)")
                }
            }
        }
        XCTAssertEqual(found, [], "a key character in a string: name the role (PickBar.Hint(role:), PadKeys.keys(for:)) and draw its icon; CLI/Agent text takes PadKeys.symbols")
    }

    /// Whether a string literal on this line (comments left out) holds ✕ ○ □ △.
    static func literalHasGlyph(_ line: String) -> Bool {
        var inString: Character?, literal = "", previous: Character = " "
        for char in line {
            if let quote = inString {
                if char == quote && previous != "\\" {
                    if literal.unicodeScalars.contains(where: glyphs.contains) { return true }
                    inString = nil; literal = ""
                } else { literal.append(char) }
            } else if char == "/" && previous == "/" {
                return false
            } else if char == "\"" || char == "'" || char == "`" {
                inString = char
            }
            previous = char
        }
        return false
    }

    func testTheScannerSeesLiteralsNotComments() {
        XCTAssertTrue(Self.literalHasGlyph(#"let key = "✕""#))
        XCTAssertTrue(Self.literalHasGlyph(#"hints: [["△", "后退"]]"#))
        XCTAssertFalse(Self.literalHasGlyph("/// □: the element's context menu"))
        XCTAssertFalse(Self.literalHasGlyph(#"let a = "x" // ✕ confirms"#))
    }
}
