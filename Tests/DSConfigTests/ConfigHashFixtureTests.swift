import DSBase
@testable import DSConfig
import Foundation
import XCTest

/// XP-103 (roadmap §7.2, gate.md's XP-003 section): the configuration version is the same bytes on every system.
///
/// `Fixtures/config-hashes/` holds a few configurations as files (`<name>.json`), the canonical form of each one's
/// `fileObject` (`<name>.canonical.json`, the bytes the version is taken of) and `expected.json` with each version and
/// byte count, and the hash of each one's whole object with every default filled in. Both systems run this and must
/// give those bytes exactly. To write them again after a change that is
/// meant to change them: `DSCONFIG_HASHES_RECORD=1 swift test --filter ConfigHashFixtureTests`, then look at the diff.
///
/// The files: `empty` (the shipped configuration), `example` (config/ds-pad.example.json), `apps` (the first case of
/// ui/src/preview/keyFacts.fixture.json: three apps' bindings), `numbers` (numbers spelled so that a reader that is a
/// bit off gives other bits, a theme of one's own with Chinese and an emoji in its name).
final class ConfigHashFixtureTests: XCTestCase {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/config-hashes")
    static var names: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasSuffix(".canonical.json") && $0 != "expected.json" }
            .map { String($0.dropLast(5)) }.sorted()
    }

    func testVersionsAreTheRecordedBytes() throws {
        let names = Self.names
        XCTAssertEqual(names, ["apps", "empty", "example", "numbers"])
        var found: [String: [String: Any]] = [:]
        for name in names {
            let data = try Data(contentsOf: Self.folder.appendingPathComponent(name + ".json"))
            let configuration = try Configuration.validated(data)
            let canonical = CanonicalJSON.encode(configuration.fileObject)
            XCTAssertEqual(configuration.version, SHA256.hex(canonical.utf8), name)
            // The whole object with every default filled in: the defaults and the object's making, on this system.
            let whole = CanonicalJSON.encode(configuration.object())
            found[name] = ["version": configuration.version, "bytes": canonical.utf8.count,
                           "whole": CanonicalJSON.sha256(whole), "wholeBytes": whole.utf8.count]
            print("CONFIG-HASH \(name) \(canonical.utf8.count) \(configuration.version) whole \(whole.utf8.count) \(CanonicalJSON.sha256(whole))")
            // A stored version read back (ConfigHistory.version, StrictRead) gives the same bytes again.
            let readBack = try XCTUnwrap(StrictRead.object(Data(canonical.utf8)), name)
            XCTAssertEqual(CanonicalJSON.encode(readBack), canonical, "\(name): read back and written again")
            // What this system's JSONSerialization makes of the same text, for the record (not asserted).
            if let foundation = try? JSONSerialization.jsonObject(with: Data(canonical.utf8)), CanonicalJSON.encode(foundation) != canonical {
                print("CONFIG-HASH \(name): JSONSerialization reads these bytes back as other bytes on this system")
            }
            if ProcessInfo.processInfo.environment["DSCONFIG_HASHES_RECORD"] == "1" {
                try Data(canonical.utf8).write(to: Self.folder.appendingPathComponent(name + ".canonical.json"))
                continue
            }
            let recorded = try String(contentsOf: Self.folder.appendingPathComponent(name + ".canonical.json"), encoding: .utf8)
            XCTAssertEqual(canonical, recorded, "\(name): the canonical bytes differ from the recorded ones")
        }
        let expectedURL = Self.folder.appendingPathComponent("expected.json")
        if ProcessInfo.processInfo.environment["DSCONFIG_HASHES_RECORD"] == "1" {
            let data = try JSONSerialization.data(withJSONObject: found, options: [.prettyPrinted, .sortedKeys])
            try (String(decoding: data, as: UTF8.self) + "\n").write(to: expectedURL, atomically: true, encoding: .utf8)
            return
        }
        let expected = try XCTUnwrap(StrictRead.object(Data(contentsOf: expectedURL)) as? [String: [String: Any]])
        XCTAssertEqual(Set(expected.keys), Set(names))
        for name in names {
            XCTAssertEqual(found[name]?["version"] as? String, expected[name]?["version"] as? String, "\(name): version")
            XCTAssertEqual(found[name]?["bytes"] as? Int, expected[name]?["bytes"] as? Int, "\(name): canonical bytes")
            XCTAssertEqual(found[name]?["whole"] as? String, expected[name]?["whole"] as? String, "\(name): the whole object's hash")
            XCTAssertEqual(found[name]?["wholeBytes"] as? Int, expected[name]?["wholeBytes"] as? Int, "\(name): the whole object's bytes")
        }
    }

    /// The numbers file is spelled so that the reader matters: what each spelling must become.
    func testTheTrickyNumbersAreReadToTheNearestDouble() throws {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("numbers.json"))
        let numbers = try Configuration.validated(data).parameters.numbers
        XCTAssertEqual(numbers["cursorDeadzone"], 0.1 + 0.2)
        XCTAssertEqual(numbers["slowReduction"], 0.47500000000000014)
        XCTAssertEqual(numbers["touchpadSensitivity"], 0.01)
        XCTAssertEqual(numbers["zoomInterval"], 0.2)
        XCTAssertEqual(numbers["scrollDeadzone"], 0.12)
        XCTAssertEqual(numbers["comboWindow"], 0.15000000000000002)
    }
}
