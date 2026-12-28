import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// TASTE-103: the page's theme reaches every native window, and Swift gets no new font sizes or colours of its own.
final class ThemeHubTests: XCTestCase {
    static let root = Repository.root

    private func presets() throws -> [String: DerivedTheme] {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Tests/Fixtures/theme-shown.json"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        var themes: [String: DerivedTheme] = [:]
        for entry in all { themes[entry["id"] as! String] = DerivedTheme(theme: entry["theme"], derived: entry["derived"]) }
        return themes
    }
    private func payload(_ id: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Tests/Fixtures/theme-shown.json"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let entry = try XCTUnwrap(all.first { $0["id"] as? String == id })
        return ["theme": entry["theme"]!, "derived": entry["derived"]!]
    }

    func testEveryFollowerHearsEachChangeOnce() throws {
        let themes = try presets(), hub = ThemeHub()
        var a: [DerivedTheme] = [], b: [DerivedTheme] = []
        let first = hub.follow { a.append($0) }
        XCTAssertTrue(hub.show(themes["clearSky"]!))
        let second = hub.follow { b.append($0) }
        XCTAssertEqual(b, [themes["clearSky"]!], "a new follower gets the current theme at once")
        XCTAssertFalse(hub.show(themes["clearSky"]!), "the same theme again is no change")
        XCTAssertTrue(hub.show(themes["grid"]!))
        XCTAssertEqual(a, [themes["clearSky"]!, themes["grid"]!])
        XCTAssertEqual(b, [themes["clearSky"]!, themes["grid"]!])
        first.cancel()
        hub.show(themes["nightFlight"]!)
        XCTAssertEqual(a.count, 2)
        XCTAssertEqual(b.last, themes["nightFlight"]!)
        XCTAssertEqual(hub.followerCount, 1)
        _ = second
    }

    func testReleasingTheTokenStopsFollowing() throws {
        let hub = ThemeHub(), theme = try XCTUnwrap(presets()["concrete"])
        var heard = 0
        do { let token = hub.follow { _ in heard += 1 }; XCTAssertEqual(hub.followerCount, 1); _ = token }
        XCTAssertEqual(hub.followerCount, 0)
        hub.show(theme)
        XCTAssertEqual(heard, 0)
    }

    func testBeforeThePageSendsAThemeTheDefaultPresetIsWorn() throws {
        XCTAssertEqual(DerivedTheme.fallback, try presets()["clearSky"])
    }


    // MARK: - No new literals (acceptance: Swift gains no font size or colour of its own)

    /// Font sizes and colours written into Swift before TASTE-103, per file.
    /// It only shrinks: the numbers here are lowered with every one that goes.
    static let fontBaseline: [String: Int] = [:]
    static let colourBaseline: [String: Int] = [:]
    static let fontLiteral = try! NSRegularExpression(pattern: #"\b(?:ofSize|size):\s*[0-9]"#)
    static let colourLiterals = [
        #"NSColor\(\s*(?:srgbRed|red|calibratedRed|deviceRed|displayP3Red|white|calibratedWhite|deviceWhite|hue)\s*:\s*[0-9]"#,
        #"CGColor\(\s*(?:red|srgbRed|gray)\s*:\s*[0-9]"#,
        #"\.(?:system(?:Red|Green|Blue|Orange|Yellow|Pink|Purple|Teal|Indigo|Brown|Gray|Mint|Cyan)|labelColor|secondaryLabelColor|tertiaryLabelColor|quaternaryLabelColor|controlAccentColor|windowBackgroundColor|controlBackgroundColor|textBackgroundColor|textColor|separatorColor|selectedContentBackgroundColor)\b(?!\s*[=(])"#,
        #"NSColor\.(?:white|black|red|green|blue|orange|yellow|gray|purple|brown|cyan|magenta)\b"#,
        #"\b(?:color|Color|textColor)\s*[:=]\s*\.(?:white|black|red|green|blue|orange|yellow|gray|purple)\b"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func count(_ patterns: [NSRegularExpression]) throws -> [String: Int] {
        var counts: [String: Int] = [:]
        for folder in ["Sources/ds-pad", "Sources/DSConfig"] {
            let base = root.appendingPathComponent(folder)
            let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8), range = NSRange(text.startIndex..., in: text)
                let n = patterns.reduce(0) { $0 + $1.numberOfMatches(in: text, range: range) }
                if n > 0 { counts[String(file.path.dropFirst(root.path.count + 1))] = n }
            }
        }
        return counts
    }

    func testNoNewFontSizesInSwift() throws {
        XCTAssertEqual(try Self.count([Self.fontLiteral]), Self.fontBaseline,
                       "A font size written into Swift: words are drawn by a page, on its scale. If one was removed, lower fontBaseline.")
    }

    func testNoNewColoursInSwift() throws {
        XCTAssertEqual(try Self.count(Self.colourLiterals), Self.colourBaseline,
                       "A colour written into Swift: read it from ThemeHub.shared.current (the page's theme). If one was removed, lower colourBaseline.")
    }
}
