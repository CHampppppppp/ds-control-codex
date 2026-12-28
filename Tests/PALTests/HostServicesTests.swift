import XCTest
import PAL
import PlatformHost

// XP-116: this system's own tool runner and archive, on Windows, where PlatformHost has them today. Only what is in
// every Windows is started (cmd.exe, ping to this machine, tar.exe), and files are written under the temporary folder.
#if os(Windows)
final class HostServicesTests: XCTestCase {
    /// Turns the main run loop (the stand-in engine) until `done` or the seconds are up.
    private func wait(_ seconds: Double = 30, until done: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < deadline { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
    }
    private func run(_ request: ProcessRequest) -> ProcessResult? {
        var result: ProcessResult?
        _ = PlatformHost.processRunner.run(request) { result = $0 }
        wait { result != nil }
        return result
    }

    func testLocateFindsWhatTheSearchPathHas() throws {
        let cmd = try XCTUnwrap(PlatformHost.processRunner.locate("cmd", searchFirst: [], asInTerminal: false))
        XCTAssertTrue(cmd.lowercased().hasSuffix(#"\cmd.exe"#), cmd)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cmd))
        XCTAssertNil(PlatformHost.processRunner.locate("ds-control-no-such-tool", searchFirst: [], asInTerminal: false))
        let folder = (cmd as NSString).deletingLastPathComponent
        XCTAssertEqual(PlatformHost.processRunner.locate("tar", searchFirst: [folder], asInTerminal: false)?.lowercased(),
                       (folder + #"\tar.exe"#).lowercased(), "the folders given first are searched first")
    }

    func testTheTerminalsSearchPathAddsWhatIsNewAtTheEnd() {
        let variable: (String) -> String? = { ["USERPROFILE": #"C:\Users\me"#, "ProgramFiles": #"C:\Program Files"#][$0] }
        func merged(_ own: String, _ stored: String...) -> String { TerminalPath.merged(own, stored: stored, variable: variable) }

        XCTAssertEqual(merged(#"C:\b;C:\a"#, #"C:\a;C:\new;C:\b"#, #"C:\mine"#), #"C:\b;C:\a;C:\new;C:\mine"#, "the order there was stays; the system's come before the user's")
        XCTAssertEqual(merged(#"C:\Tools\;C:\Git"#, #"c:\tools;C:\GIT\"#, #"C:\git"#), #"C:\Tools\;C:\Git"#, "case and a closing backslash make no other folder")
        XCTAssertEqual(merged(#"C:\a"#, #"C:\New\"#, #"c:\new;C:\new"#), #"C:\a;C:\New\"#, "a new folder is added once")
        XCTAssertEqual(merged(#"C:\Users\me\bin"#, #"%ProgramFiles%\GitHub CLI\;%USERPROFILE%\bin"#), #"C:\Users\me\bin;C:\Program Files\GitHub CLI\"#)
        XCTAssertEqual(merged(#"C:\a"#, #"%NOBODY%\x;%USERPROFILE%\y;C:\50%"#), #"C:\a;%NOBODY%\x;C:\Users\me\y;C:\50%"#, "a name nobody set stays as written")
        XCTAssertEqual(merged(#"C:\a;"#, #"C:\b"#), #"C:\a;C:\b"#)
        XCTAssertEqual(merged("", #"C:\b"#), #"C:\b"#)
        XCTAssertEqual(merged(#"C:\a;;C:\a"#), #"C:\a;;C:\a"#, "nothing read: as it was")
    }

    func testAToolRunAsInTheTerminalGetsTheSearchPathItWasFoundWith() throws {
        // What this process has comes first, whatever this computer's registry adds; the request's own still wins.
        let own = try XCTUnwrap(ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value)
        let result = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "set PATH"], asInTerminal: true)))
        let lines = result.text.split(whereSeparator: \.isNewline).map(String.init).filter { $0.uppercased().hasPrefix("PATH=") }
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines.first?.dropFirst(5).hasPrefix(own) == true)
        XCTAssertEqual(PlatformHost.processRunner.locate("cmd", searchFirst: [], asInTerminal: true),
                       PlatformHost.processRunner.locate("cmd", searchFirst: [], asInTerminal: false))
        let given = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "echo %PATH%"], environment: ["PATH": #"C:\Windows\System32"#], asInTerminal: true)))
        XCTAssertEqual(given.text.trimmingCharacters(in: .whitespacesAndNewlines), #"C:\Windows\System32"#)
    }

    func testAToolRunsAndItsOutputAndExitCodeComeBack() throws {
        let said = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "echo hello& echo oops 1>&2"])))
        XCTAssertEqual(said.ending, .exited(0))
        XCTAssertTrue(said.succeeded)
        XCTAssertEqual(said.text.trimmingCharacters(in: .whitespacesAndNewlines), "hello")
        XCTAssertEqual(String(decoding: said.errorOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "oops")

        let failed = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "exit 3"])))
        XCTAssertEqual(failed.ending, .exited(3))
        XCTAssertFalse(failed.succeeded)

        let missing = try XCTUnwrap(run(ProcessRequest(command: "ds-control-no-such-tool")))
        XCTAssertEqual(missing.ending, .notStarted("not found: ds-control-no-such-tool"))
    }

    func testEnvironmentFolderAndInputReachTheTool() throws {
        let folder = FileManager.default.temporaryDirectory.path
        let result = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "echo %DS_CONTROL_TEST%& cd"],
                                                      environment: ["DS_CONTROL_TEST": "from the request"], workingDirectory: folder)))
        let lines = result.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines.first, "from the request")
        // Foundation writes the folder with forward slashes; `cd` prints it the system's way.
        let printed = lines.last?.lowercased().replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: ["/"])
        XCTAssertEqual(printed, folder.lowercased().replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: ["/"]))

        // `findstr` with a pattern that matches everything copies its input to its output.
        let echoed = try XCTUnwrap(run(ProcessRequest(command: "findstr", arguments: ["/r", ".*"], input: Data("one\r\ntwo\r\n".utf8))))
        XCTAssertEqual(echoed.text.split(whereSeparator: \.isNewline).map(String.init), ["one", "two"])
    }

    func testAScriptWithSpacesInItsPathRunsAndTwoToolsKeepOutOfEachOthersPipes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds control \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("@echo %~1\r\n".utf8).write(to: folder.appendingPathComponent("say.cmd"))
        // The slow one is there meanwhile: had it the script's pipe, the script's output would end only with it.
        let slow = PlatformHost.processRunner.run(ProcessRequest(command: "ping", arguments: ["-n", "30", "127.0.0.1"])) { _ in }
        defer { slow.cancel() }
        let began = Date()
        let said = try XCTUnwrap(run(ProcessRequest(command: "say", arguments: ["two words"], searchFirst: [folder.path])))
        XCTAssertEqual(said.text.trimmingCharacters(in: .whitespacesAndNewlines), "two words")
        XCTAssertLessThan(Date().timeIntervalSince(began), 15)
    }

    func testALargeOutputDoesNotStallTheTool() throws {
        // 20,000 lines: far more than a pipe holds, so this only ends if the output is read while the tool runs.
        let result = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "for /L %i in (1,1,20000) do @echo line %i"])))
        XCTAssertEqual(result.ending, .exited(0))
        XCTAssertEqual(result.text.split(whereSeparator: \.isNewline).count, 20000)
    }

    func testATimeoutStopsTheToolAndSaysSo() throws {
        let began = Date()
        let result = try XCTUnwrap(run(ProcessRequest(command: "ping", arguments: ["-n", "30", "127.0.0.1"], timeout: 0.5)))
        XCTAssertEqual(result.ending, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(began), 20, "stopped long before the 30 pings were over")
    }

    func testCancellingStopsTheToolAndReportsNothing() {
        var result: ProcessResult?
        let began = Date()
        let cancel = PlatformHost.processRunner.run(ProcessRequest(command: "ping", arguments: ["-n", "30", "127.0.0.1"])) { result = $0 }
        wait(0.5) { false }
        cancel.cancel()
        wait(3) { false }
        XCTAssertNil(result, "a cancelled run does not call back")
        XCTAssertLessThan(Date().timeIntervalSince(began), 20)
    }

    func testEnvironmentNamesIgnoreCase() throws {
        // Windows' variable names ignore case: given under two spellings, the tool must see one variable, not two.
        let result = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "set DS_CONTROL_CASE"],
                                                      environment: ["DS_CONTROL_CASE": "one"])))
        XCTAssertEqual(result.text.split(whereSeparator: \.isNewline).count, 1)
        let path = try XCTUnwrap(run(ProcessRequest(command: "cmd", arguments: ["/c", "echo %PATH%"], environment: ["PATH": #"C:\Windows\System32"#])))
        XCTAssertEqual(path.text.trimmingCharacters(in: .whitespacesAndNewlines), #"C:\Windows\System32"#, "the request's PATH replaced the process's Path")
    }

    func testAFolderPacksIntoAZipAndUnpacksTheSame() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("ds-control-archive-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("source"), copy = root.appendingPathComponent("copy")
        try files.createDirectory(at: source.appendingPathComponent("sounds"), withIntermediateDirectories: true)
        let contents: [String: Data] = ["config.json": Data(#"{"version":2}"#.utf8), "sounds/a.wav": Data((0..<5000).map { UInt8($0 % 251) }),
                                        "empty.txt": Data()]
        for (name, data) in contents { try data.write(to: source.appendingPathComponent(name)) }
        let archive = root.appendingPathComponent("setup.zip")

        try PlatformHost.archive.pack(folder: source.path, into: archive.path)
        XCTAssertEqual(try Data(contentsOf: archive).prefix(2), Data("PK".utf8), "a zip file, not a tar file")
        try PlatformHost.archive.unpack(archive.path, into: copy.path)
        for (name, data) in contents { XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent(name)), data, name) }

        XCTAssertThrowsError(try PlatformHost.archive.pack(folder: root.appendingPathComponent("none").path, into: archive.path))
        XCTAssertThrowsError(try PlatformHost.archive.unpack(root.appendingPathComponent("none.zip").path, into: copy.path))
    }

    func testAnArchiveWithAnEntryThatClimbsOutIsRefusedWhole() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("ds-control-archive-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let inner = root.appendingPathComponent("a/b")
        try files.createDirectory(at: inner, withIntermediateDirectories: true)
        // Two stored entries, made with Python's zipfile: "ok.txt" and "../escape.txt".
        let evil = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAAAAIQCSVKm+BAAAAAQAAAAGAAAAb2sudHh0ZmluZVBLAwQUAAAAAAAAACEAmW3quQMAAAADAAAADQAAAC4uL2VzY2FwZS50eHRvdXRQSwECFAAUAAAAAAAAACEAklSpvgQAAAAEAAAABgAAAAAAAAAAAAAAgAEAAAAAb2sudHh0UEsBAhQAFAAAAAAAAAAhAJlt6rkDAAAAAwAAAA0AAAAAAAAAAAAAAIABKAAAAC4uL2VzY2FwZS50eHRQSwUGAAAAAAIAAgBvAAAAVgAAAAAA"))
        let archive = root.appendingPathComponent("evil.zip")
        try evil.write(to: archive)
        XCTAssertThrowsError(try PlatformHost.archive.unpack(archive.path, into: inner.path))
        XCTAssertFalse(files.fileExists(atPath: inner.appendingPathComponent("ok.txt").path), "nothing of it is written")
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("a/escape.txt").path))
    }
}
#endif
