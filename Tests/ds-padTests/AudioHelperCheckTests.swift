import XCTest
@testable import ds_pad

/// BT-REPAIR: the Bluetooth audio component's self-check. "Installed" used to pass with an old helper or no plug-in.
final class AudioHelperCheckTests: XCTestCase {
    private var root: URL!
    private var files: AudioHelper.Files!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("audio-helper-check-\(UUID().uuidString)")
        let app = root.appendingPathComponent("DS Control.app")
        files = AudioHelper.Files(daemonPlist: root.appendingPathComponent("daemon.plist").path,
                                  installedHelper: root.appendingPathComponent("audiod").path,
                                  installedPlugin: root.appendingPathComponent("HAL/DSControlAudio.driver").path, app: app.path)
        try helper(at: app.appendingPathComponent("Contents/MacOS/ds-control-audiod").path, "v2")
        try plugin(at: app.appendingPathComponent("Contents/Library/Audio/DSControlAudio.driver").path, "b2")
        try helper(at: files.installedHelper, "v2")
        try plugin(at: files.installedPlugin, "b2")
        try daemon(for: app.path)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func helper(at path: String, _ body: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(body.utf8), attributes: [.posixPermissions: 0o755])
    }
    private func plugin(at path: String, _ version: String) throws {
        let contents = path + "/Contents"
        try FileManager.default.createDirectory(atPath: contents, withIntermediateDirectories: true)
        XCTAssertTrue(NSDictionary(dictionary: ["CFBundleVersion": version]).write(toFile: contents + "/Info.plist", atomically: true))
    }
    private func daemon(for app: String) throws {
        XCTAssertTrue(NSDictionary(dictionary: ["ProgramArguments": [files.installedHelper, "--app", app]]).write(toFile: files.daemonPlist, atomically: true))
    }

    func testPassesOnlyWhenDaemonHelperAndPluginAreThisAppsOwn() throws {
        XCTAssertEqual(AudioHelper.check(files), .ok)
        try helper(at: files.installedHelper, "v1")
        XCTAssertEqual(AudioHelper.check(files), .helperDiffers, "the helper never took the App's update")
        try helper(at: files.installedHelper, "v2")
        try plugin(at: files.installedPlugin, "b1")
        XCTAssertEqual(AudioHelper.check(files), .pluginDiffers)
        try FileManager.default.removeItem(atPath: files.installedPlugin)
        XCTAssertEqual(AudioHelper.check(files), .pluginMissing)
        try daemon(for: "/Applications/Elsewhere.app")
        XCTAssertEqual(AudioHelper.check(files), .missing, "a daemon for another copy of the App is not this App's")
    }

    /// A failure counts only when found again (right after an App update the helper replaces itself and the plug-in);
    /// then the row says so, the cue plays once, and the password prompt comes once by itself.
    func testARepeatedFailureNeedsRepairAndCuesOnce() {
        let audio = AudioHelper()
        var found = AudioHelper.Check.helperDiffers, broken = 0
        audio.selfCheck = { found }
        audio.recheckDelay = 0.05
        audio.onBroken = { broken += 1 }
        audio.refreshService()
        wait { audio.permission == "needsRepair" || audio.permission == "denied" }
        // The prompt cannot be shown in tests (no bundled helper): the install guard leaves the state as it was.
        XCTAssertEqual(audio.permission, "needsRepair")
        XCTAssertEqual(audio.status["check"] as? String, "helperDiffers")
        XCTAssertEqual(audio.stateText, L10n.t("app.audioHelper.repair.status", ["reason": L10n.t("app.audioHelper.check.helperDiffers.status")]))
        XCTAssertEqual(broken, 1)
        audio.refreshService(); audio.refreshService()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(broken, 1, "still the same failure: no second cue")
        found = .missing
        audio.refreshService()
        wait { audio.permission == "notRequested" }
    }

    /// One sighting right after an update is not yet a failure: the row keeps its state while the check runs again,
    /// and a second check that passes clears it.
    func testASingleSightingWaitsForTheRecheck() {
        let audio = AudioHelper()
        var checks = 0, broken = 0
        audio.selfCheck = { checks += 1; return checks == 1 ? .pluginDiffers : .ok }
        audio.answering = { true }
        audio.recheckDelay = 0.05
        audio.onBroken = { broken += 1 }
        audio.refreshService()
        wait { audio.status["check"] as? String == "pluginDiffers" }
        XCTAssertEqual(audio.permission, "unknown", "installed, not connected: as before the check")
        wait { audio.status["check"] as? String == "ok" }
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(broken, 0)
    }

    /// Installed as it should be but the daemon never answers: that fails too.
    func testADaemonThatNeverAnswersNeedsRepair() {
        let audio = AudioHelper()
        audio.selfCheck = { .ok }
        audio.answering = { false }
        audio.recheckDelay = 0.05
        audio.refreshService()
        wait { audio.permission == "needsRepair" }
        XCTAssertEqual(audio.status["check"] as? String, "notAnswering")
    }

    private func wait(_ condition: () -> Bool) {
        let until = Date().addingTimeInterval(3)
        while !condition(), Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition())
    }
}
