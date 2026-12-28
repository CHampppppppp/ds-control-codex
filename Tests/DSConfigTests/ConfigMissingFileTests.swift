import XCTest
@testable import DSConfig
import Foundation

/// XP-103 step f: a home folder with no configuration in it (not even `~/.config`) is a new install, which starts from
/// the shipped configuration with nothing to report. The read walks up from the missing file to the first folder that
/// is there; a folder that is missing on the way is not an error. The Mac's ds-padTests found this when the walk
/// mistook "not there" for "could not look"; these run on every system.
final class ConfigMissingFileTests: XCTestCase {
    private func freshFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("config-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testAnEmptyHomeIsANewInstall() throws {
        let home = try freshFolder().path
        let resolved = Configuration.resolve(arguments: [], home: home, cwd: home)
        XCTAssertEqual(resolved.diagnostics, [])
        XCTAssertEqual(resolved.configuration, .shipped)
    }

    func testAHomeThatIsNotThereYetIsANewInstall() throws {
        let home = try freshFolder().appendingPathComponent("not-made-yet").path
        let resolved = Configuration.resolve(arguments: [], home: home, cwd: try freshFolder().path)
        XCTAssertEqual(resolved.diagnostics, [])
        XCTAssertEqual(resolved.configuration, .shipped)
    }

    func testAMissingFileNamedOnTheCommandLineIsReported() throws {
        let folder = try freshFolder()
        let resolved = Configuration.resolve(arguments: ["--config", folder.appendingPathComponent("nope.json").path], home: folder.path, cwd: folder.path)
        XCTAssertFalse(resolved.diagnostics.isEmpty)
    }
}
