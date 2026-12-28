import Foundation
import XCTest
@testable import DSBase

/// The configuration's folder, on every system: the path-based one, and the one this system uses.
final class PrivateFolderTests: XCTestCase {
    private var root = ""
    override func setUpWithError() throws {
        // Beside the sources, not in the system's temporary folder: its parents on macOS include a link and open folders.
        root = Paths.standardized(Paths.currentFolder) + "/.build-private-folder-" + UUID().uuidString
        try Files.makePrivateFolder(root)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    private func each(_ body: (String, any PrivateFolder, String) throws -> Void) throws {
        let system = root + "/system 中文", path = root + "/path 中文"
        try body("PathFolder", PathFolder(path, create: true), path)
        try Files.makePrivateFolder(system)
        try body("this system's", Self.files().folder(system, create: true), system)
    }
    private static func files() -> ConfigurationFileSystem {
        var files = ConfigurationFileSystem()
        #if !os(Windows)
        files.directoryRoot = Paths.currentFolder
        #endif
        return files
    }

    func testAFileIsStagedPutInPlaceAndReadBack() throws {
        try each { which, folder, path in
            XCTAssertNil(try folder.stamp("config.json", most: 100), which)
            XCTAssertNil(try folder.read("config.json", most: 100), which)
            let first = try folder.stage(Data("one".utf8))
            XCTAssertTrue(Files.isPrivate(path + "/" + first), which)
            XCTAssertNil(try folder.stamp("config.json", most: 100), "\(which): staged is not in place")
            XCTAssertTrue(folder.rename(first, to: "config.json"), which)
            let (stamp, data) = try XCTUnwrap(folder.read("config.json", most: 100))
            XCTAssertEqual(data, Data("one".utf8), which)
            XCTAssertEqual(try folder.stamp("config.json", most: 100), stamp, "\(which): untouched")
            // The same length and the same name, yet another file.
            XCTAssertTrue(folder.rename(try folder.stage(Data("two".utf8)), to: "config.json"), which)
            XCTAssertNotEqual(try folder.stamp("config.json", most: 100), stamp, which)
            XCTAssertEqual(try folder.read("config.json", most: 100)?.1, Data("two".utf8), which)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: path), ["config.json"], "\(which): nothing left over")
            XCTAssertTrue(folder.remove("config.json"), which)
            XCTAssertFalse(folder.remove("config.json"), which)
            XCTAssertFalse(folder.rename("absent", to: "config.json"), which)
        }
    }
    func testWhatIsNotAnOrdinaryFileOfTheRightSizeIsRefused() throws {
        try each { which, folder, path in
            try Files.writePrivate(Data(repeating: 32, count: 11), to: path + "/big")
            XCTAssertThrowsError(try folder.stamp("big", most: 10), which)
            XCTAssertThrowsError(try folder.read("big", most: 10), which)
            XCTAssertEqual(try folder.read("big", most: 11)?.1.count, 11, which)
            try Files.makePrivateFolder(path + "/inside")
            XCTAssertThrowsError(try folder.stamp("inside", most: 10), which)
            #if !os(Windows)   // making a link needs a privilege there
            try FileManager.default.createSymbolicLink(atPath: path + "/link", withDestinationPath: path + "/big")
            XCTAssertThrowsError(try folder.stamp("link", most: 100), which)
            XCTAssertThrowsError(try folder.read("link", most: 100), which)
            #endif
        }
    }
    func testAFolderReplacedByAnotherHasAnotherIdentity() throws {
        let path = root + "/a", first = try PathFolder(path, create: true).identity
        XCTAssertEqual(try PathFolder(path, create: false).identity, first)
        try FileManager.default.moveItem(atPath: path, toPath: root + "/b")
        XCTAssertThrowsError(try PathFolder(path, create: false))
        XCTAssertNotEqual(try PathFolder(path, create: true).identity, first)
        XCTAssertThrowsError(try PathFolder("relative/folder", create: true))
    }
}
