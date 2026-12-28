import XCTest
import PAL
import PALTesting

/// XP-116: the parts of the system services that are the same on every system (finding a command, which archive
/// entries are safe), and the fakes the runtime's tests run against.
final class ServicesTests: XCTestCase {
    func testACommandIsFoundInTheFirstFolderThatHasIt() {
        let there: Set<String> = ["/opt/tools/claude", "/usr/local/bin/claude", "/usr/local/bin/codex"]
        let folders = ["/home/me/bin", "/opt/tools", "/usr/local/bin"]
        XCTAssertEqual(CommandLookup.find("claude", in: folders, exists: there.contains), "/opt/tools/claude")
        XCTAssertEqual(CommandLookup.find("codex", in: folders, exists: there.contains), "/usr/local/bin/codex")
        XCTAssertNil(CommandLookup.find("gemini", in: folders, exists: there.contains))
        XCTAssertNil(CommandLookup.find("", in: folders, exists: { _ in true }))
        XCTAssertEqual(CommandLookup.find("codex", in: ["", "/usr/local/bin/"], exists: there.contains), "/usr/local/bin/codex",
                       "an empty entry is skipped; a folder may end in the separator")
    }

    func testAPathIsOnlyChecked() {
        let there: Set<String> = ["/opt/tools/claude"]
        XCTAssertEqual(CommandLookup.find("/opt/tools/claude", in: ["/usr/bin"], exists: there.contains), "/opt/tools/claude")
        XCTAssertNil(CommandLookup.find("/opt/tools/codex", in: ["/opt/tools"], exists: there.contains))
        XCTAssertNil(CommandLookup.find("./claude", in: ["/opt/tools"], exists: there.contains), "relative to here, not searched for")
    }

    func testWindowsTriesTheExtensionsInOrder() {
        let there: Set<String> = [#"C:\Tools\claude.cmd"#, #"C:\Tools\claude.exe"#, #"C:\Users\me\AppData\npm\codex.cmd"#]
        let folders = [#"C:\Windows"#, #"C:\Tools"#, #"C:\Users\me\AppData\npm"#]
        let extensions = [".COM", ".EXE", ".BAT", ".CMD"]
        let exists = { (path: String) in there.contains { $0.lowercased() == path.lowercased() } }   // the file system ignores case
        XCTAssertEqual(CommandLookup.find("claude", in: folders, extensions: extensions, separator: "\\", exists: exists), #"C:\Tools\claude.EXE"#)
        XCTAssertEqual(CommandLookup.find("codex", in: folders, extensions: extensions, separator: "\\", exists: exists), #"C:\Users\me\AppData\npm\codex.CMD"#)
        XCTAssertEqual(CommandLookup.find("claude.cmd", in: folders, extensions: extensions, separator: "\\", exists: exists), #"C:\Tools\claude.cmd"#,
                       "a name that has an extension already is taken as it is")
        XCTAssertEqual(CommandLookup.find(#"C:\Tools\claude"#, in: [], extensions: extensions, separator: "\\", exists: exists), #"C:\Tools\claude.EXE"#)
        XCTAssertNil(CommandLookup.find("claude", in: folders, separator: "\\", exists: exists), "no bare file of that name")
    }

    func testASearchPathSplitsIntoItsFolders() {
        XCTAssertEqual(CommandLookup.folders("/a:/b::/a:/c", separator: ":"), ["/a", "/b", "/c"])
        XCTAssertEqual(CommandLookup.folders(#"C:\Windows;C:\Tools;;C:\Windows"#, separator: ";"), [#"C:\Windows"#, #"C:\Tools"#])
        XCTAssertEqual(CommandLookup.folders("", separator: ":"), [])
    }

    func testArchiveEntriesMayNotLeaveTheFolder() {
        for good in ["a.json", "sounds/a.wav", "./a", "a/../b", "a/b/../../c", "名字/文件.txt"] {
            XCTAssertTrue(ArchivePaths.staysInside(good), good)
        }
        for bad in ["", "/etc/passwd", "../a", "a/../../b", #"..\a"#, #"a\..\..\b"#, #"C:\Windows\a"#, "C:a", "a/../../../b"] {
            XCTAssertFalse(ArchivePaths.staysInside(bad), bad)
        }
    }

    // MARK: the fakes

    func testFakeRunnerAnswersHoldsAndCancels() {
        let runner = FakeProcessRunner()
        runner.commands = ["claude": "/opt/tools/claude"]
        XCTAssertEqual(runner.locate("claude", searchFirst: [], asInTerminal: true), "/opt/tools/claude")
        XCTAssertNil(runner.locate("codex", searchFirst: [], asInTerminal: true))
        var results: [ProcessResult] = []
        _ = runner.run(ProcessRequest(command: "claude", arguments: ["-p", "hi"], asInTerminal: true)) { results.append($0) }
        _ = runner.run(ProcessRequest(command: "codex")) { results.append($0) }
        XCTAssertEqual(results.map(\.succeeded), [true, false])
        XCTAssertEqual(results[1].ending, .notStarted("not found: codex"))
        XCTAssertEqual(runner.requests.map(\.arguments), [["-p", "hi"], []])

        runner.answer = { ProcessResult(ending: .exited(3), output: Data($0.arguments.joined(separator: " ").utf8)) }
        runner.holds = true
        let first = runner.run(ProcessRequest(command: "claude", arguments: ["a"])) { results.append($0) }
        _ = runner.run(ProcessRequest(command: "claude", arguments: ["b"])) { results.append($0) }
        XCTAssertEqual(results.count, 2, "held")
        first.cancel(); first.cancel()
        XCTAssertEqual(runner.cancelled, 1)
        runner.finish()
        XCTAssertEqual(results.count, 2, "a cancelled run reports nothing")
        runner.finish(ProcessResult(ending: .timedOut))
        XCTAssertEqual(results.last?.ending, .timedOut)
        runner.finish()
        XCTAssertEqual(results.count, 3)
    }

    func testFakeShellArchiveAndSecrets() throws {
        let shell = FakeShell()
        XCTAssertTrue(shell.open(URL(string: "https://example.org/a")!))
        XCTAssertTrue(shell.reveal("/tmp/a.txt"))
        shell.missingPages = [.inputMonitoring]
        XCTAssertFalse(shell.openSettings(.inputMonitoring), "this system has no such page")
        XCTAssertTrue(shell.openSettings(.microphone))
        XCTAssertEqual(shell.asked, ["open https://example.org/a", "reveal /tmp/a.txt", "settings inputMonitoring", "settings microphone"])

        let archive = FakeArchive()
        archive.files["/work/setup"] = ["config.json": Data("{}".utf8), "sounds/a.wav": Data([1, 2, 3])]
        try archive.pack(folder: "/work/setup", into: "/out/setup.zip")
        try archive.unpack("/out/setup.zip", into: "/work/copy")
        XCTAssertEqual(archive.files["/work/copy"], archive.files["/work/setup"])
        XCTAssertThrowsError(try archive.pack(folder: "/work/none", into: "/out/x.zip"))
        archive.add(archive: "/in/evil.zip", ["ok.txt": Data(), "../../escape.txt": Data([9])])
        XCTAssertThrowsError(try archive.unpack("/in/evil.zip", into: "/work/victim")) {
            XCTAssertEqual($0 as? FakeArchive.Refused, FakeArchive.Refused(entry: "../../escape.txt"))
        }
        XCTAssertNil(archive.files["/work/victim"], "nothing of a refused archive is written")

        let secrets = FakeSecretStore()
        XCTAssertNil(secrets.read("handoff"))
        XCTAssertTrue(secrets.write("handoff", Data("pass".utf8)))
        XCTAssertEqual(secrets.read("handoff"), Data("pass".utf8))
        XCTAssertTrue(secrets.write("handoff", nil))
        XCTAssertNil(secrets.read("handoff"))
        secrets.refuses = true
        XCTAssertFalse(secrets.write("handoff", Data([1])))
    }

    func testFakeLoginItemRespectsTheUsersOwnSwitch() {
        let item = FakeLoginItem()
        XCTAssertEqual(item.set(true), .on)
        item.userSwitched(on: false)
        XCTAssertEqual(item.state, .offBySystem)
        XCTAssertEqual(item.set(true), .offBySystem, "the app does not turn it back on")
        XCTAssertEqual(item.set(false), .off)
        XCTAssertEqual(item.set(true), .on)
        XCTAssertEqual(FakeLoginItem(.unavailable).set(true), .unavailable)
    }

    func testFakeRequirementsSignalsRelaunchAndSpeech() {
        let needs = FakeRequirements([Requirement(id: "accessibility", state: .missing, settings: .accessibility),
                                      Requirement(id: "microphone", state: .notAsked, settings: .microphone)])
        var states: [Requirement.State] = []
        needs.request("microphone") { states.append($0) }
        needs.request("accessibility") { states.append($0) }
        needs.request("uiaccess") { states.append($0) }
        XCTAssertEqual(states, [.granted, .missing, .notNeeded], "asking only helps for what was not asked yet")
        XCTAssertEqual(needs.all().map(\.state), [.missing, .granted])

        let signals = FakeSystemSignals(SystemSettings(languages: ["zh-Hans-CN"]))
        var seen: [SystemSettings] = []
        let watching = signals.onChange { seen.append($0) }
        var changed = signals.current; changed.reduceMotion = true
        signals.set(changed); signals.set(changed)
        XCTAssertEqual(seen, [changed], "the same settings again are not a change")
        watching.cancel()
        changed.darkAppearance = true; signals.set(changed)
        XCTAssertEqual(seen.count, 1)

        let relaunch = FakeRelaunch()
        XCTAssertTrue(relaunch.relaunchAfterExit())
        relaunch.works = false
        XCTAssertFalse(relaunch.relaunchAfterExit())
        XCTAssertEqual(relaunch.arranged, 1)

        let listen = FakeSpeechToText()
        listen.transcripts = ["/memo/a.m4a": "明天九点开会"]
        var heard: [SpeechToTextResult] = []
        _ = listen.transcribe(file: "/memo/a.m4a", language: "zh-CN") { heard.append($0) }
        _ = listen.transcribe(file: "/memo/a.m4a", language: "ja-JP") { heard.append($0) }
        _ = listen.transcribe(file: "/memo/b.m4a", language: "en-US") { heard.append($0) }
        XCTAssertEqual(heard, [.text("明天九点开会"), .unavailable("ja-JP"), .failed("no such file: /memo/b.m4a")])

        let voice = FakeSpeechSynthesis()
        var ended: [String] = []
        voice.speak("one", language: nil) { ended.append("one") }
        XCTAssertTrue(voice.isSpeaking)
        voice.speak("two", language: "en-US") { ended.append("two") }
        XCTAssertEqual(ended, ["one"], "a new text replaces the one being read")
        voice.stop()
        XCTAssertEqual(ended, ["one", "two"])
        XCTAssertFalse(voice.isSpeaking)
        voice.stop()
        XCTAssertEqual(ended.count, 2)
        XCTAssertEqual(voice.spoken, ["one", "two"])
    }
}
