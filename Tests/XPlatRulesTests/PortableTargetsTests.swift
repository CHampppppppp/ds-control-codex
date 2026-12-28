import Foundation
import XCTest

/// The package on Windows is the targets of `Package.swift` outside its `#if os(macOS)` block (XP-102).
/// `scripts/xplat/portable-targets.json` names the same targets for the scripts and the CI; this keeps the two in step,
/// so a target cannot be made portable in one place and forgotten in the other.
final class PortableTargetsTests: XCTestCase {
    static let root = PlatformBoundaryTests.root

    /// The manifest cut at its system switch: before it, the macOS block, the block for every other system.
    static func manifest() throws -> (everywhere: String, macOnly: String, elsewhere: String) {
        let text = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        guard let open = lines.firstIndex(where: { $0.hasPrefix("#if os(macOS)") }),
              let middle = lines.firstIndex(where: { $0.hasPrefix("#else") }),
              let close = lines.firstIndex(where: { $0.hasPrefix("#endif") }), open < middle, middle < close else {
            throw NSError(domain: "PortableTargetsTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Package.swift has no `#if os(macOS)` … `#else` … `#endif` block"])
        }
        return (lines[..<open].joined(separator: "\n"), lines[(open + 1)..<middle].joined(separator: "\n"), lines[(middle + 1)..<close].joined(separator: "\n"))
    }
    static func names(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\.(?:target|executableTarget|testTarget)\(\s*name:\s*"([^"]+)""#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    func testTheListNamesExactlyTheTargetsBuiltOnEverySystem() throws {
        let parts = try Self.manifest()
        let inManifest = Set(Self.names(parts.everywhere) + Self.names(parts.elsewhere))
        let url = Self.root.appendingPathComponent("scripts/xplat/portable-targets.json")
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let listed = file["targets"] as! [String]
        XCTAssertEqual(listed, listed.sorted(), "scripts/xplat/portable-targets.json: keep the targets in order")
        XCTAssertEqual(Set(listed).count, listed.count, "scripts/xplat/portable-targets.json names a target twice")
        XCTAssertEqual(inManifest.subtracting(listed).sorted(), [], "built on every system by Package.swift, missing from scripts/xplat/portable-targets.json")
        XCTAssertEqual(Set(listed).subtracting(inManifest).sorted(), [], "in scripts/xplat/portable-targets.json, but Package.swift builds it on macOS only")
    }

    /// A target is in one place: either everywhere, or in the macOS block (a test target may also have a second form
    /// for the other systems, with the files that need the app left out).
    func testNoTargetIsDeclaredTwiceForOneSystem() throws {
        let parts = try Self.manifest()
        let onMac = Self.names(parts.everywhere) + Self.names(parts.macOnly)
        let elsewhere = Self.names(parts.everywhere) + Self.names(parts.elsewhere)
        XCTAssertEqual(Set(onMac).count, onMac.count, "declared twice on macOS: \(Dictionary(grouping: onMac, by: { $0 }).filter { $1.count > 1 }.keys.sorted())")
        XCTAssertEqual(Set(elsewhere).count, elsewhere.count, "declared twice outside macOS: \(Dictionary(grouping: elsewhere, by: { $0 }).filter { $1.count > 1 }.keys.sorted())")
        XCTAssertEqual(Set(Self.names(parts.elsewhere)).subtracting(Self.names(parts.macOnly)).sorted(), [], "a target for the other systems only belongs in the first list")
    }

    /// Shared code may import the shared modules (PlatformBoundaryTests.portableModules); a library that is built on
    /// every system is one of them.
    func testEveryPortableLibraryMayBeImportedBySharedCode() throws {
        let parts = try Self.manifest()
        let regex = try! NSRegularExpression(pattern: #"\.target\(\s*name:\s*"([^"]+)""#)
        let libraries = regex.matches(in: parts.everywhere, range: NSRange(parts.everywhere.startIndex..., in: parts.everywhere))
            .compactMap { Range($0.range(at: 1), in: parts.everywhere).map { String(parts.everywhere[$0]) } }
        XCTAssertEqual(libraries.filter { !PlatformBoundaryTests.portableModules.contains($0) }, [], "add to PlatformBoundaryTests.portableModules")
    }
}
