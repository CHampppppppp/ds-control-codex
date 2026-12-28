import DSBase
import Foundation
import PlatformWindows
import XCTest

/// XP-202: secrets, and one instance for one user.
final class WindowsServicesTests: XCTestCase {
    private func folder(_ body: (String) throws -> Void) rethrows {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("机密 \(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try body(folder)
    }

    func testASecretComesBackAndIsNotInTheFile() throws {
        try folder { folder in
            let store = WindowsSecretStore(folder: folder), secret = Data("一句口令 pass phrase".utf8)
            XCTAssertNil(store.read("handoffPassphrase"))
            XCTAssertTrue(store.write("handoffPassphrase", secret))
            XCTAssertEqual(WindowsSecretStore(folder: folder).read("handoffPassphrase"), secret)
            let file = folder + "/handoffPassphrase.secret"
            XCTAssertNil(try Data(contentsOf: URL(fileURLWithPath: file)).range(of: secret))
            XCTAssertTrue(Files.isPrivate(file))
            XCTAssertTrue(store.write("handoffPassphrase", Data("another".utf8)))
            XCTAssertEqual(store.read("handoffPassphrase"), Data("another".utf8))
            XCTAssertTrue(store.write("handoffPassphrase", nil))
            XCTAssertNil(store.read("handoffPassphrase"))
            XCTAssertTrue(store.write("handoffPassphrase", nil), "removing what is not there")
            XCTAssertTrue(store.write("empty", Data()))
            XCTAssertEqual(store.read("empty"), Data())
        }
    }

    func testADamagedSecretIsNoSecret() throws {
        try folder { folder in
            let store = WindowsSecretStore(folder: folder)
            XCTAssertTrue(store.write("a", Data([1, 2, 3])))
            let file = URL(fileURLWithPath: folder + "/a.secret")
            var sealed = try Data(contentsOf: file)
            sealed[sealed.count - 1] ^= 0xFF
            try sealed.write(to: file)
            XCTAssertNil(store.read("a"))
        }
    }

    func testANameCannotLeaveTheFolder() {
        folder { folder in
            let store = WindowsSecretStore(folder: folder)
            for name in ["", "..", "../a", "a/b", "a\\b", "a:b", "a.b"] {
                XCTAssertFalse(store.write(name, Data([1])), name)
                XCTAssertNil(store.read(name), name)
            }
        }
    }

    func testTheSecondInstanceIsRefusedUntilTheFirstIsGone() {
        let name = "DSControl.Test." + UUID().uuidString
        var first = WindowsSingleInstance(name: name)
        XCTAssertNotNil(first)
        XCTAssertNil(WindowsSingleInstance(name: name))
        XCTAssertNotNil(WindowsSingleInstance(name: name + ".other"))
        first = nil
        XCTAssertNotNil(WindowsSingleInstance(name: name))
    }
}
