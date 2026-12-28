import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// CFG-SETUP: the whole Setup and one app's Profile as packages with their assets; strict, atomic import with a backup.
final class SetupPackageTests: XCTestCase {
    private var home: URL!, other: URL!, out: URL!
    private var savedAssets: Assets!

    override func setUpWithError() throws {
        savedAssets = Assets.shared
        home = try ConfigFixture.directory(); other = try ConfigFixture.directory(); out = try ConfigFixture.directory()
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
        let files = ConfigFixture.files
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

    // MARK: Export

    func testWholeSetupExportCarriesExactlyTheUsedAssetsAndNoLocalData() throws {
        let configuration = try makeHome()
        let folder = out.appendingPathComponent("mine.dscsetup")
        try importer(home, State(configuration)).export(app: nil, name: "mine", to: folder)
        let files = try tree(folder)
        XCTAssertEqual(Set(files.keys), ["manifest.json", "config.json", "assets/voice/water.wav"], "the unused asset, local.json and workshop/ stay home")
        XCTAssertEqual(files["assets/voice/water.wav"], try Data(contentsOf: home.appendingPathComponent("assets/voice/water.wav")))
        let text = String(decoding: files["config.json"]!, as: UTF8.self)
        for secret in ["trash", "editedAt", "triggerCalibration", "other-mac.local", "handoff", "passphrase", "memo"] {
            XCTAssertFalse(text.contains(secret), "\(secret) must not be exported")
        }
        let manifest = try SetupPackage.Manifest(files["manifest.json"]!)
        XCTAssertEqual(manifest.kind, .setup)
        XCTAssertEqual(manifest.files["config.json"]?.sha256, SetupPackage.sha256(files["config.json"]!))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path + ".partial"))
    }

    func testSetupRoundTripsByteForByteThroughZipToAnotherMac() throws {
        let configuration = try makeHome()
        let zip = out.appendingPathComponent("mine.dscsetup.zip")
        try importer(home, State(configuration)).exportZip(app: nil, name: "mine", to: zip)
        // The other Mac: its own Local data and a different Setup.
        try voice(other, "theirs.wav")
        let local = Data(#"{"schemaVersion":1,"handoff":{"host":"b.local"}}"#.utf8)
        try local.write(to: other.appendingPathComponent("local.json"))
        let state = State(try validated(#"{"schemaVersion":1,"parameters":{"cursorSpeed":1800},"editedAt":{"base.circle":5}}"#, root: other))
        try write(state.configuration, to: other)
        let localBefore = try Data(contentsOf: other.appendingPathComponent("local.json"))
        XCTAssertTrue(String(decoding: localBefore, as: UTF8.self).contains("b.local"))
        let subject = importer(other, state)
        let plan = try subject.open(zip)
        XCTAssertEqual(plan.preview["assets"] as? Int, 1)
        XCTAssertTrue((plan.preview["blocks"] as! [String]).contains("parameters"))
        XCTAssertEqual((plan.preview["apps"] as! [String: [String]])["added"], ["com.example.game", "com.example.other"])
        XCTAssertNotNil(try commit(subject, plan.token).get())
        // Same Setup, same bytes; this Mac's Local stays.
        XCTAssertEqual(SetupPackage.shareable(state.configuration) as NSDictionary, SetupPackage.shareable(configuration) as NSDictionary)
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent("assets/voice/water.wav")),
                       try Data(contentsOf: home.appendingPathComponent("assets/voice/water.wav")))
        XCTAssertEqual(state.configuration.editedAt, ["base.circle": 5])
        XCTAssertTrue(state.configuration.trash.isEmpty)
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent("local.json")), localBefore, "local.json untouched")
        // Export again on the other Mac: the config file is byte-identical.
        let again = out.appendingPathComponent("again.dscsetup")
        try subject.export(app: nil, name: "again", to: again)
        let first = out.appendingPathComponent("first.dscsetup")
        try importer(home, State(configuration)).export(app: nil, name: "first", to: first)
        XCTAssertEqual(try Data(contentsOf: again.appendingPathComponent("config.json")), try Data(contentsOf: first.appendingPathComponent("config.json")))
        XCTAssertEqual(try Data(contentsOf: again.appendingPathComponent("assets/voice/water.wav")), try Data(contentsOf: first.appendingPathComponent("assets/voice/water.wav")))
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: other.appendingPathComponent(".setup-staging").path)) ?? []
        XCTAssertTrue(staged.isEmpty, "staging is cleaned")
    }

    func testProfileExportCarriesOnlyItsMacrosEffectsAndAssets() throws {
        let configuration = try makeHome()
        let folder = out.appendingPathComponent("game.dscsetup")
        try importer(home, State(configuration)).export(app: "com.example.game", name: "Game", to: folder)
        let fragment = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("profile.json"))) as! [String: Any]
        XCTAssertEqual(Set((fragment["apps"] as! [String: Any]).keys), ["com.example.game"])
        XCTAssertEqual(Set((fragment["macros"] as! [String: Any]).keys), ["user:hello"], "user:spare belongs to another app")
        let effects = fragment["triggerEffects"] as! [String: Any]
        XCTAssertEqual(Set((effects["library"] as! [String: Any]).keys), ["soft-stop"])
        let haptics = fragment["haptics"] as! [String: Any]
        XCTAssertEqual(Set((haptics["appBindings"] as! [String: Any]).keys), ["com.example.game"], "its feels go with it")
        XCTAssertEqual(Set((haptics["cues"] as! [String: Any]).keys), ["thump"], "and the cues they name")
        XCTAssertEqual(Set((haptics["materials"] as! [String: Any]).keys), ["oak"], "and the materials those name")
        XCTAssertNil(fragment["reminders"]); XCTAssertNil(fragment["parameters"]); XCTAssertNil(fragment["trash"])
        XCTAssertEqual(Set(try SetupPackage.scan(folder).keys), ["manifest.json", "profile.json"])
        XCTAssertThrowsError(try importer(home, State(configuration)).export(app: "com.example.none", name: "x", to: out.appendingPathComponent("none")))
    }

    // MARK: Import a Profile

    func testProfileImportRenamesClashesAndReusesSameContent() throws {
        let configuration = try makeHome()
        let folder = out.appendingPathComponent("game.dscsetup")
        try importer(home, State(configuration)).export(app: "com.example.game", name: "Game", to: folder)
        // The other Mac already has a different user:hello and a different soft-stop, and an identical spare-wall.
        let state = State(try validated(#"""
        {"schemaVersion":1,"macros":{"user:hello":{"steps":[{"text":"other"}]}},
         "haptics":{"materials":{"oak":{"freq":300,"freqEnd":200,"decay":0.02,"noise":0.1,"duration":0.08}}},
         "triggerEffects":{"library":{"soft-stop":{"trigger":"L2","effect":{"type":"feedback","position":1,"strength":1}}}}}
        """#, root: other))
        try write(state.configuration, to: other)
        let subject = importer(other, state)
        let plan = try subject.open(folder)
        let renamed = (plan.preview["renamed"] as! [[String: String]]).map { "\($0["from"]!)→\($0["to"]!)" }
        XCTAssertEqual(Set(renamed), ["user:hello→user:hello-2", "soft-stop→soft-stop-2", "oak→oak-2"])
        XCTAssertEqual(plan.preview["replacesProfile"] as? Bool, false)
        _ = try commit(subject, plan.token).get()
        let result = state.configuration
        XCTAssertEqual(result.apps["com.example.game"]?.base["cross"]?.rawValue, "user:hello-2")
        XCTAssertEqual(result.triggerEffects.apps["com.example.game"]?.r2, "soft-stop-2")
        XCTAssertEqual(result.haptics.appBindings["com.example.game"]?["base.cross"]?.cue, "thump")
        XCTAssertTrue(SetupPackage.strings(in: SetupPackage.shareable(result)["haptics"] as Any).contains("oak-2"), "the cue names its own oak")
        XCTAssertEqual(result.triggerEffects.library["soft-stop"]?.trigger, "L2", "the existing effect is untouched")
        XCTAssertNotNil(result.sequences["user:hello"]); XCTAssertNotNil(result.sequences["user:hello-2"])
        // Importing the same Profile again reuses what is now there (no new names).
        let again = try subject.open(folder)
        XCTAssertEqual((again.preview["renamed"] as! [[String: String]]).count, 3, "user:hello, soft-stop and oak still differ from the package's")
        XCTAssertEqual(again.preview["replacesProfile"] as? Bool, true)
        _ = try commit(subject, again.token).get()
        XCTAssertNil(state.configuration.sequences["user:hello-3"], "the copy already there is reused")
        XCTAssertNil(state.configuration.triggerEffects.library["soft-stop-3"])
    }

    func testProfileAssetClashGetsANewPath() throws {
        // A Profile whose app entry names an asset: a hand-made package (no shipped per-app block holds assets yet).
        try voice(home, "a.wav")
        let pkg = out.appendingPathComponent("p.dscsetup")
        try FileManager.default.createDirectory(at: pkg.appendingPathComponent("assets/voice"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: home.appendingPathComponent("assets/voice/a.wav"), to: pkg.appendingPathComponent("assets/voice/a.wav"))
        let fragment = #"{"schemaVersion":1,"apps":{"com.example.x":{"base":{"cross":"copy"}}},"reminders":{"apps":{"com.example.x":"assets/voice/a.wav"}}}"#
        try Data(fragment.utf8).write(to: pkg.appendingPathComponent("profile.json"))
        try SetupPackage.json(["dsControlPackage": 1, "kind": "profile", "name": "x", "app": "com.example.x", "files": [:]]).write(to: pkg.appendingPathComponent("manifest.json"))
        try repack(pkg)
        // reminders has no per-app table, so the strict check rejects the fragment, and nothing is left behind.
        let state = State(.builtIn), subject = importer(other, state)
        XCTAssertThrowsError(try subject.open(pkg)) { XCTAssertTrue("\($0)".contains(L10n.t("app.setupPackage.config.error", ["error": ""])), "\($0)") }
        XCTAssertNil(subject.pending)
        // The merge itself: a different file at the same path gets a new path and the Profile follows; the same bytes are reused.
        try voice(home, "same.wav")
        let same = try Data(contentsOf: home.appendingPathComponent("assets/voice/same.wav"))
        var merge = ProfileMerge(into: ["schemaVersion": 1], root: home, app: "com.example.x")
        merge.packageData = { $0 == "assets/voice/same.wav" ? same : Data("different".utf8) }
        let merged = try merge.apply(["schemaVersion": 1, "apps": ["com.example.x": ["base": ["cross": "copy"]]],
                                      "wheelish": ["apps": ["com.example.x": ["a": "assets/voice/a.wav", "b": "assets/voice/same.wav"]]]],
                                     assets: ["assets/voice/a.wav", "assets/voice/same.wav"])
        XCTAssertEqual(merge.assetNames, ["assets/voice/a.wav": "assets/voice/a-2.wav", "assets/voice/same.wav": "assets/voice/same.wav"])
        XCTAssertEqual(((merged["wheelish"] as! [String: Any])["apps"] as! [String: [String: String]])["com.example.x"],
                       ["a": "assets/voice/a-2.wav", "b": "assets/voice/same.wav"])
        XCTAssertEqual(merge.reused, ["assets/voice/same.wav"])
        XCTAssertEqual(ProfileMerge.numbered("assets/voice/a.wav", 2), "assets/voice/a-2.wav")
        XCTAssertEqual(ProfileMerge.suffixed(String(repeating: "x", count: 40), 2, limit: 40).count, 40)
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

    func testBadAssetIsRejectedWhole() throws {
        let (folder, _) = try exportedSetup()
        try Data("not audio".utf8).write(to: folder.appendingPathComponent("assets/voice/water.wav"))
        try repack(folder)
        try assertRejected(folder, L10n.t("app.setupPackage.config.error", ["error": ""]))
    }
    func testOversizeAssetIsRejectedWhole() throws {
        let (folder, _) = try exportedSetup()
        try voice(folder, "water.wav", seconds: 20.5)   // over the 20-second voice limit
        try repack(folder)
        try assertRejected(folder, L10n.t("app.setupPackage.config.error", ["error": ""]))
    }
    func testTamperedOrExtraFilesAreRejected() throws {
        let (folder, _) = try exportedSetup()
        try Data("x".utf8).write(to: folder.appendingPathComponent("assets/voice/water.wav"))
        try assertRejected(folder, L10n.t("app.setupPackage.mismatch.error", ["path": "assets/voice/water.wav"]))
        try voice(folder, "water.wav"); try repack(folder)
        try voice(folder, "extra.wav")
        try assertRejected(folder, L10n.t("app.setupPackage.unlisted.error", ["path": "assets/voice/extra.wav"]))
        try repack(folder)
        try assertRejected(folder, L10n.t("app.setupImport.assetExtra.error", ["path": "assets/voice/extra.wav"]))
    }
    func testLocalDataInAPackageIsRejected() throws {
        let (folder, _) = try exportedSetup()
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("config.json"))) as! [String: Any]
        object["editedAt"] = ["base.cross": 1]
        try SetupPackage.json(object).write(to: folder.appendingPathComponent("config.json"))
        try repack(folder)
        try assertRejected(folder, "本机数据")
    }
    func testZipWithDotDotOrLinkIsRejectedBeforeUnpacking() throws {
        func entry(_ name: String, mode: Int) -> Data {
            var d = Data()
            func u16(_ v: Int) { d.append(UInt8(v & 0xff)); d.append(UInt8(v >> 8 & 0xff)) }
            func u32(_ v: Int) { u16(v & 0xffff); u16(v >> 16 & 0xffff) }
            let name = Data(name.utf8)
            u32(0x0201_4b50); u16(3 << 8 | 20); u16(20); u16(0); u16(0); u16(0); u16(0); u32(0); u32(0); u32(0)
            u16(name.count); u16(0); u16(0); u16(0); u16(0); u32(mode << 16); u32(0); d.append(name)
            return d
        }
        func zip(_ entries: [Data]) -> Data {
            var d = Data(), directory = Data(); entries.forEach { directory.append($0) }
            d.append(directory)
            func u16(_ v: Int) { d.append(UInt8(v & 0xff)); d.append(UInt8(v >> 8 & 0xff)) }
            func u32(_ v: Int) { u16(v & 0xffff); u16(v >> 16 & 0xffff) }
            u32(0x0605_4b50); u16(0); u16(0); u16(entries.count); u16(entries.count); u32(directory.count); u32(0); u16(0)
            return d
        }
        XCTAssertNoThrow(try SetupPackage.checkZip(zip([entry("assets/voice/a.wav", mode: 0o100644)])))
        for (name, mode, why) in [("../evil", 0o100644, "不允许"), ("/etc/x", 0o100644, "不允许"), ("assets/a\\b", 0o100644, "不允许"),
                                  ("assets/voice/l.wav", 0o120777, "符号链接")] {
            XCTAssertThrowsError(try SetupPackage.checkZip(zip([entry(name, mode: mode)])), name) { XCTAssertTrue("\($0)".contains(why), "\($0)") }
            let file = out.appendingPathComponent("bad-\(UUID().uuidString).zip")
            try zip([entry(name, mode: mode)]).write(to: file)
            try assertRejected(file, why)
        }
        XCTAssertThrowsError(try SetupPackage.checkZip(Data("not a zip at all, just text....".utf8)))
    }

    // MARK: Atomic commit, backups, restore

    func testFailedWriteLeavesNoHalfSetupAndDropsItsBackup() throws {
        let (folder, _) = try exportedSetup()
        try voice(other, "theirs.wav")
        let state = State(try validated(#"{"schemaVersion":1,"parameters":{"cursorSpeed":1800}}"#, root: other))
        try write(state.configuration, to: other)
        let before = try tree(other), configuration = state.configuration
        let subject = importer(other, state)
        let plan = try subject.open(folder)
        state.fail = true
        XCTAssertThrowsError(try commit(subject, plan.token).get())
        XCTAssertEqual(state.configuration, configuration)
        let after = try tree(other).filter { !$0.key.hasPrefix(".setup-staging/") && !$0.key.hasPrefix("setup-backups/") }
        XCTAssertEqual(after, before, "assets swapped back, config untouched")
        XCTAssertTrue(subject.backups().isEmpty, "the backup of a failed import is dropped")
        XCTAssertThrowsError(try commit(subject, plan.token).get(), "a plan is used once")
    }

    func testBackupRestoresThePreviousSetupInOneStep() throws {
        let (folder, _) = try exportedSetup()
        try voice(other, "theirs.wav")
        let state = State(try validated(#"{"schemaVersion":1,"parameters":{"cursorSpeed":1800},"reminders":{"items":[{"id":"t","name":"t","rule":{"every":30},"voice":"assets/voice/theirs.wav"}]}}"#, root: other))
        try write(state.configuration, to: other)
        let original = state.configuration, originalAssets = try tree(other.appendingPathComponent("assets"))
        let subject = importer(other, state)
        _ = try commit(subject, try subject.open(folder).token).get()
        XCTAssertNotEqual(state.configuration, original)
        let backups = subject.backups()
        XCTAssertEqual(backups.count, 1)
        let restore = try subject.openBackup(backups[0]["id"] as! String)
        XCTAssertEqual(restore.preview["kind"] as? String, "backup")
        _ = try commit(subject, restore.token).get()
        XCTAssertEqual(state.configuration, original)
        XCTAssertEqual(try tree(other.appendingPathComponent("assets")), originalAssets, "the assets folder is back exactly")
        XCTAssertEqual(subject.backups().count, 2, "restoring backs up too, so it can be undone")
        XCTAssertThrowsError(try subject.openBackup("../x"))
    }

    func testOnlyTheNewestFiveBackupsAreKept() throws {
        let state = State(.builtIn), subject = importer(home, state)
        var tick = 0.0
        subject.clock = { tick += 1; return Date(timeIntervalSince1970: 1_800_000_000 + tick) }
        for _ in 0..<7 { try subject.makeBackup() }
        let ids = subject.backups().map { $0["id"] as! String }
        XCTAssertEqual(ids.count, SetupPackage.keptBackups)
        XCTAssertEqual(ids, ids.sorted(by: >), "newest first")
    }

    func testStoreReplaceWritesAndPublishes() throws {
        let path = home.appendingPathComponent("config.json")
        try Data(#"{"schemaVersion":1}"#.utf8).write(to: path)
        let files = ConfigFixture.files
        let store = ConfigurationStore(current: .builtIn, path: path.path, source: "file", files: files)
        let rig = ConnectionRig(configuration: store.current); defer { rig.close() }
        Desk.control.coordinator.useConfiguration { store.current }; rig.connect()
        let candidate = ConfigFixture.value(#""parameters":{"cursorSpeed":3100}"#)
        let done = expectation(description: "replaced")
        var result: Result<Configuration, Error>!
        store.replace(candidate, expectedRevision: store.revision, runtime: rig.runtime) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(try result.get(), candidate)
        XCTAssertEqual(store.current, candidate)
        XCTAssertEqual(try Configuration.validated(Data(contentsOf: path)), candidate)
    }

    func testCuesAreRegistered() {
        for cue in SetupCue.allCases {
            XCTAssertNotNil(Names.table.events[cue.event], cue.event)
            XCTAssertFalse(cue.render(strength: 1).L.isEmpty, cue.event)
        }
        XCTAssertTrue(Names.table.duplicates.isEmpty)
    }
}
