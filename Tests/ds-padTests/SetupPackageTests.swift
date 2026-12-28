import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad

/// CFG-SETUP: the whole Setup and one app's Profile as packages with their assets; strict, atomic import with a backup.
final class SetupPackageTests: XCTestCase {
    private var home: URL!, other: URL!, out: URL!
    private var savedAssets: Assets!

    override func setUpWithError() throws {
        savedAssets = Assets.shared
        home = try ConfigFixture.directory(); other = try ConfigFixture.directory(); out = try ConfigFixture.directory()
        for url in [home!, other!, out!] { XCTAssertEqual(chmod(url.path, 0o700), 0) }
    }
    override func tearDownWithError() throws {
        Assets.shared = savedAssets
        for url in [home, other, out].compactMap({ $0 }) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Fixtures

    private func voice(_ root: URL, _ name: String, seconds: Double = 0.2) throws {
        let url = root.appendingPathComponent("assets/voice/\(name)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try WorkshopAudio.wav(WorkshopAudio.silence(seconds)).write(to: url)
    }
    private static let setupJSON = #"""
    {"schemaVersion":1,"parameters":{"cursorSpeed":2400},
     "macros":{"user:hello":{"steps":[{"text":"hello"}]},"user:spare":{"steps":[{"text":"spare"}]}},
     "apps":{"com.example.game":{"base":{"cross":"user:hello"}},"com.example.other":{"base":{"circle":"user:spare"}}},
     "triggerEffects":{"library":{"soft-stop":{"label":"软停","trigger":"R2","effect":{"type":"feedback","position":4,"strength":3}},
                                  "spare-wall":{"trigger":"both","effect":{"type":"feedback","position":2,"strength":5}}},
                       "apps":{"com.example.game":{"r2":"soft-stop"}}},
     "haptics":{"materials":{"oak":{"freq":900,"freqEnd":700,"decay":0.02,"noise":0.1,"duration":0.08}},
                "cues":{"thump":{"layers":[{"hits":[{"kind":"impact","material":"oak","amp":0.5,"pan":0}]}]}},"appBindings":{"com.example.game":{"base.cross":{"cue":"thump"}}}},
     "reminders":{"items":[{"id":"water","name":"喝水","rule":{"every":30},"voice":"assets/voice/water.wav"}]},
     "trash":{"macros.user:gone":{"macro":{"steps":[{"text":"x"}]}}},"editedAt":{"base.cross":1700000000}}
    """#
    /// `home` with a Setup on disk (config.json, local.json with Local data, assets incl. an unused one, workshop files).
    private func makeHome() throws -> Configuration {
        try voice(home, "water.wav"); try voice(home, "unused.wav", seconds: 0.3)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("workshop/projects"), withIntermediateDirectories: true)
        try Data("project".utf8).write(to: home.appendingPathComponent("workshop/projects/p.json"))
        let configuration = try validated(Self.setupJSON, root: home)
        try write(configuration, to: home)
        let local = #"{"schemaVersion":1,"triggerCalibration":{"l2":{"start":10,"end":200}},"handoff":{"host":"other-mac.local","edge":"left"}}"#
        try? Data(local.utf8).write(to: home.appendingPathComponent("local.json"))
        return configuration
    }
    private func validated(_ json: String, root: URL) throws -> Configuration {
        try SetupPackage.validating(root) { try Configuration.validated(Data(json.utf8)) }
    }
    private func write(_ configuration: Configuration, to root: URL) throws {
        var files = ConfigurationFileSystem(); files.directoryRoot = FileManager.default.currentDirectoryPath
        try SetupPackage.validating(root) {
            try ConfigurationStore.Prepared(path: root.appendingPathComponent("config.json").path, candidate: configuration, reset: false, files: files).commit()
        }
    }
    /// An importer on `root` whose configuration lives in `state` and is written to disk like the store does.
    private final class State { var configuration: Configuration; var fail = false; init(_ c: Configuration) { configuration = c } }
    private func importer(_ root: URL, _ state: State) -> SetupImporter {
        SetupImporter(root: { root }, current: { state.configuration }) { [self] candidate, done in
            if state.fail { done(.failure(ConfigurationStore.Failure.io)); return }
            do {
                try write(candidate, to: root)
                state.configuration = candidate
                done(.success(candidate))
            } catch { done(.failure(error)) }
        }
    }
    private func commit(_ subject: SetupImporter, _ token: String) -> Result<String, Error> {
        var result: Result<String, Error>!
        subject.commit(token) { result = $0 }
        return result
    }
    private func tree(_ root: URL) throws -> [String: Data] {
        try SetupPackage.scan(root).keys.reduce(into: [:]) { $0[$1] = try Data(contentsOf: root.appendingPathComponent($1)) }
    }
    private func repack(_ folder: URL, edit: (inout [String: Any]) -> Void = { _ in }) throws {
        // Rewrites the manifest after a test tampered with the files, so only the tampering itself is checked.
        var files: [String: Any] = [:]
        for (path, size) in try SetupPackage.scan(folder) where path != SetupPackage.manifestName {
            files[path] = ["bytes": size, "sha256": SetupPackage.sha256(try Data(contentsOf: folder.appendingPathComponent(path)))]
        }
        let url = folder.appendingPathComponent(SetupPackage.manifestName)
        var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        manifest["files"] = files
        edit(&manifest)
        try SetupPackage.json(manifest).write(to: url)
    }

    // MARK: Rejections

    private func exportedSetup() throws -> (URL, Configuration) {
        let configuration = try makeHome()
        let folder = out.appendingPathComponent("mine.dscsetup")
        try importer(home, State(configuration)).export(app: nil, name: "mine", to: folder)
        return (folder, configuration)
    }
    private func assertRejected(_ source: URL, _ text: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try voice(other, "theirs.wav")
        let before = try tree(other)
        let state = State(.builtIn), subject = importer(other, state)
        XCTAssertThrowsError(try subject.open(source), file: file, line: line) {
            XCTAssertTrue("\($0)".contains(text), "\($0)", file: file, line: line)
        }
        XCTAssertNil(subject.pending, file: file, line: line)
        XCTAssertEqual(state.configuration, .builtIn, file: file, line: line)
        var after = try tree(other)
        after = after.filter { !$0.key.hasPrefix(".setup-staging/") }
        XCTAssertEqual(after, before, "nothing changed on disk", file: file, line: line)
    }

    func testSymlinkIsRejected() throws {
        let (folder, _) = try exportedSetup()
        XCTAssertEqual(symlink("/etc/hosts", folder.appendingPathComponent("assets/voice/link.wav").path), 0)
        try assertRejected(folder, "符号链接")
    }
}
