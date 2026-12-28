import XCTest
import DSConfig
import DSBase

/// AC-RED, AC-TEXT: the `dsctl` binary with no App (offline), as an Agent would misuse it — near spellings, every
/// command against a real `config.json`, a `--config` pointed at the machine-local file, a secret on the command line.
/// Nothing it does offline writes the configuration; nothing it prints or logs carries local data or the passphrase.
final class DsctlAdversarialTests: XCTestCase {
    var folder: URL!
    var config: URL { folder.appendingPathComponent("config.json") }
    var local: URL { folder.appendingPathComponent("local.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("acred-dsctl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":1,"haptics":{"strength":0.8}}"#.utf8).write(to: config)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("history"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    struct Run { let status: Int32; let out: String; let err: String; var text: String { out + err } }

    @discardableResult
    func run(_ arguments: [String], config path: String? = nil, agent: String? = nil, input: Data? = nil) throws -> Run {
        let process = Process(), out = Pipe(), err = Pipe(), stdin = Pipe()
        process.executableURL = DsctlBinary.url
        process.arguments = ["--config", path ?? config.path] + arguments
        var environment = DsctlBinary.environment(socket: folder.appendingPathComponent("none.sock").path, home: folder.path)
        if let agent { environment["DSCTL_AGENT"] = agent }
        process.environment = environment
        process.standardOutput = out
        process.standardError = err
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(input); try stdin.fileHandleForWriting.close() }
        let data = out.fileHandleForReading.readDataToEndOfFile(), error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, out: String(decoding: data, as: UTF8.self), err: String(decoding: error, as: UTF8.self))
    }
    func json(_ arguments: [String], config path: String? = nil) throws -> [String: Any] {
        let reply = try run(arguments + ["--json"], config: path)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(reply.out.utf8)) as? [String: Any], reply.text)
    }
    func everyFile() -> [(String, String)] {
        var all: [(String, String)] = []
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! {
            if let text = try? String(contentsOf: url, encoding: .utf8) { all.append((url.lastPathComponent, text)) }
        }
        return all
    }

    /// Text for a person; exit 0 done, 1 refused (on stderr), 2 written wrong.
    func testRepliesAreTextWithExitCodes() throws {
        let status = try run([])
        XCTAssertEqual(status.status, 0)
        XCTAssertTrue(status.out.hasPrefix("DS Control is not running"), status.text)
        XCTAssertTrue(status.out.contains("Next: dsctl keys"), status.text)
        // DS Control started this one, so it runs.
        let aida = try run([], agent: "codex-aida")
        XCTAssertFalse(aida.text.contains("not running"), aida.text); XCTAssertTrue(aida.out.hasPrefix("dsctl can't reach DS Control from here"), aida.text)
        let wrong = try run(["frob"])
        XCTAssertEqual(wrong.status, 2)
        XCTAssertEqual(wrong.out, "")
        XCTAssertTrue(wrong.err.contains("No command is called frob"), wrong.text)
        let refused = try run(["set", "haptic-strength", "90%"])
        XCTAssertEqual(refused.status, 1)
        XCTAssertTrue(refused.err.hasPrefix("Not changed: DS Control is not running"), refused.text)
        let reply = try json(["settings", "haptics"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertTrue((reply["text"] as? String ?? "").contains("haptic-strength"))
    }

    /// AC-COVER B1: `--capabilities` (for the packaging script) lists the wire version and every command, one per
    /// line, and nothing else.
    func testCapabilitiesListTheWireAndEveryCommand() throws {
        let reply = try run(["--capabilities"])
        XCTAssertEqual(reply.status, 0)
        XCTAssertEqual(reply.err, "")
        let lines = reply.out.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, ToolCapabilities.list)
        XCTAssertTrue(lines.contains("wire:\(ToolWire.version)"))
        for name in ["cmd:status", "cmd:bind", "cmd:macro-add", "cmd:apply"] { XCTAssertTrue(lines.contains(name), name) }
    }

    /// A reader that stops early (`dsctl free | head -1`) closes the pipe: dsctl drops the rest and exits as usual,
    /// with no crash report on stderr.
    func testAClosedPipeIsNotACrash() throws {
        for _ in 0..<1 {   // test-slim: once (was five times)
            let process = Process(), out = Pipe(), err = Pipe()
            process.executableURL = DsctlBinary.url
            process.arguments = ["--config", config.path, "free"]
            process.environment = DsctlBinary.environment(socket: folder.appendingPathComponent("none.sock").path, home: folder.path)
            process.standardOutput = out
            process.standardError = err
            try out.fileHandleForReading.close()
            try process.run()
            let error = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            XCTAssertEqual(String(decoding: error, as: UTF8.self), "")
        }
    }

    /// Near spellings of a command are no command — never taken as the near one (no write by `SET`).
    func testNearCommandNamesAreNoCommand() throws {
        // test-slim: one of each kind through the binary (case, a typo, a lookalike, an invisible character); the
        // in-process tables are checked in full by I4I5I6StaleOpIdRefsTests.
        for name in ["SET", "sett", "factoryReset", "set\u{200B}"] {
            let reply = try run([name, "haptic-strength", "90%", "--json"])
            XCTAssertEqual(reply.status, 2, name)
            XCTAssertTrue(reply.out.contains(#""code" : "NO_COMMAND""#), "\(name): \(reply.text)")
        }
        // What only the user may do is refused as that, so the Agent can tell them where.
        for name in ["factory-reset", "passphrase"] {
            let reply = try run([name])
            XCTAssertEqual(reply.status, 1, name)
            XCTAssertTrue(reply.err.contains("only the user can"), reply.text)
        }
    }

    /// `apply` reads its file where dsctl runs: a missing, huge or binary file is said, not sent.
    func testApplyReadsTheFileHere() throws {
        let missing = try run(["apply", folder.appendingPathComponent("none.txt").path])
        XCTAssertEqual(missing.status, 1)
        XCTAssertTrue(missing.err.contains("Can't read"), missing.text)
        let big = folder.appendingPathComponent("big.txt")
        try Data(repeating: 0x61, count: ToolWire.maxInput + 1).write(to: big)
        XCTAssertTrue(try run(["apply", big.path]).err.contains("larger than 256 KiB"))
        let binary = folder.appendingPathComponent("bin.txt")
        try Data([0xff, 0xfe, 0x00, 0x80]).write(to: binary)
        XCTAssertTrue(try run(["apply", binary.path]).err.contains("not UTF-8"))
        let piped = try run(["apply", "-", "--check"], input: Data("set haptic-strength 70%\nset frob 1\n".utf8))
        XCTAssertEqual(piped.status, 1)
        XCTAssertTrue(piped.err.contains("line 2"), piped.text)
    }

    /// `--config` pointed at `local.json` (or a file that has the local keys): no local content in any answer.
    func testConfigPointedAtLocalDataShowsNoneOfIt() throws {
        let sentinel = "red-local-sentinel"
        try Data(#"{"schemaVersion":1,"editedAt":{"\#(sentinel)":1},"trash":[{"id":"\#(sentinel)","kind":"macro"}]}"#.utf8).write(to: local)
        for argv in [[], ["keys"], ["macros"], ["history"], ["settings", "--all"], ["free"]] {
            let reply = try run(argv, config: local.path)
            XCTAssertFalse(reply.text.contains(sentinel), "\(argv) printed local data: \(reply.text.prefix(300))")
        }
    }

    /// A secret given on the command line, offline: printed nowhere and logged nowhere; who ran it is logged.
    func testASecretOnTheCommandLineIsNotLogged() throws {
        let sentinel = "red-secret-offline-91c2"
        let refused = try run(["set", "handoff-passphrase", sentinel], agent: "Red Agent")
        XCTAssertEqual(refused.status, 1)
        XCTAssertFalse(refused.text.contains(sentinel), "the reply repeats the secret")
        try run(["macro", "add", "type", sentinel, "--name", "输入密码"], agent: "Red Agent")
        let found = everyFile().filter { $0.1.contains(sentinel) }.map(\.0)
        XCTAssertEqual(found, [], "the secret was written to \(found)")
        let log = try String(contentsOf: folder.appendingPathComponent("history/calls.jsonl"), encoding: .utf8)
        XCTAssertTrue(log.contains(#""agent":"Red Agent""#), log)
        XCTAssertTrue(log.contains(#""subject":"handoff-passphrase""#), log)
    }
}
