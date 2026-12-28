import XCTest
@testable import DSTesting
@testable import ds_pad

final class AppInstallationTests: XCTestCase {
    /// An App dragged out of a downloaded DMG is quarantined; what it copies out of itself must not be, and one that macOS
    /// runs from a translocated temporary copy would install the audio helper for a path that disappears.
    func testTheDownloadsFlagIsClearedFromTheWholeApp() throws {
        let root = try ConfigFixture.directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Installed.app"), file = app.appendingPathComponent("Contents/version")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: file)
        let flag = Array("0083;00000000;Test;".utf8)
        for path in [app.path, file.path] { XCTAssertEqual(setxattr(path, AppInstallation.quarantine, flag, flag.count, 0, 0), 0) }
        AppInstallation.clearQuarantine(app)
        for path in [app.path, file.path] { XCTAssertEqual(getxattr(path, AppInstallation.quarantine, nil, 0, 0, 0), -1, path) }
        XCTAssertNil(AppInstallation.translocatedOriginal(app))
    }

    func testPermissionsAreResetOnlyWhenTheSignerChanges() throws {
        // Suites named by a path are kept there: one in ~/Library/Preferences leaves its file behind even when removed.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-control-signer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.appendingPathComponent("signer").path))
        var resets = 0
        let saved = AppInstallation.resetPermissions
        AppInstallation.resetPermissions = { resets += 1; return true }
        defer { AppInstallation.resetPermissions = saved }
        let apple = Data([1]), selfSigned = Data([2])
        // First launch with this logic and a working Accessibility grant: only remembered.
        XCTAssertFalse(AppInstallation.forgetPermissionsOfAnotherSigner(current: selfSigned, defaults: defaults) { true })
        XCTAssertFalse(AppInstallation.forgetPermissionsOfAnotherSigner(current: selfSigned, defaults: defaults) { false })
        XCTAssertEqual(resets, 0)
        // Another signer: reset once, not on the next launch.
        XCTAssertTrue(AppInstallation.forgetPermissionsOfAnotherSigner(current: apple, defaults: defaults) { true })
        XCTAssertFalse(AppInstallation.forgetPermissionsOfAnotherSigner(current: apple, defaults: defaults) { false })
        XCTAssertEqual(resets, 1)
        // Never recorded and no grant: the old signer's entry is what is listed; reset.
        let fresh = try XCTUnwrap(UserDefaults(suiteName: folder.appendingPathComponent("fresh").path))
        XCTAssertTrue(AppInstallation.forgetPermissionsOfAnotherSigner(current: selfSigned, defaults: fresh) { false })
        XCTAssertEqual(resets, 2)
    }
}
