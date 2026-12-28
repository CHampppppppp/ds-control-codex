import Darwin
import PlatformMac
import XCTest
import WebWire
@testable import DSConfig
@testable import DSTesting
@testable import ds_pad

/// AC-CLI, AC-TEXT: the App's end of `dsctl` — the socket (0600, this user only, I/O off the main thread), the handler
/// (the engine with the App as host: human-only, busy, cues) and the call record, against a stand-in for the store.
final class ToolServiceTests: XCTestCase {
    var folder: URL!
    var socket: String!
    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: "/tmp/dsctl-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        socket = folder.appendingPathComponent("t.sock").path
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func spin(until condition: () -> Bool, seconds: Double = 5) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    func connect() -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(socket.utf8) + [0]) }
        let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(result, 0)
        return fd
    }
    /// Reads one reply frame (or nil when the App closed without one), off the main thread, while main spins.
    func readReply(_ fd: Int32, seconds: Double = 5) -> [String: Any]? {
        var reply: [String: Any]?, finished = false
        DispatchQueue.global().async {
            var decoder = WebWire.Decoder(), chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = read(fd, &chunk, chunk.count)
                if count <= 0 { break }
                if let first = (try? decoder.append(Data(chunk[0..<count])))?.first { reply = try? WebWire.object(first); break }
            }
            finished = true
        }
        spin(until: { finished }, seconds: seconds)
        close(fd)
        return reply
    }
    func service(_ handler: ToolCommandHandler, owner: uid_t = getuid()) throws -> ToolService {
        let service = ToolService(path: socket, history: folder, server: MacLocalSocketServer(owner: owner), log: { _ in }) { handler.handle($0, onProgress: $1, done: $2) }
        try service.start(seconds: 1)
        return service
    }
    func calls() -> [[String: Any]] {
        ((try? String(contentsOf: ToolCalls.file(in: folder), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    func frame(_ line: String) throws -> Data {
        try WebWire.frame(ToolWire.request(CLIRequest(words: line.split(separator: " ").map(String.init), agent: "Test")))
    }

    // MARK: Socket

    func testTheSocketIsThisUsersOnly() throws {
        let handler = ToolCommandHandler(host: FakeToolHost(history: nil))
        let service = try service(handler, owner: getuid() + 1)   // as if the peer were another user
        defer { service.stop() }
        let mode = try FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        let fd = connect()
        _ = WebWire.writeAll(fd, try frame(""))
        XCTAssertNil(readReply(fd), "another user's connection is closed unanswered")
        service.flush()
        spin { calls().contains { $0["code"] as? String == "PEER_REFUSED" } }
        XCTAssertEqual(calls().last?["code"] as? String, "PEER_REFUSED")
    }

    /// The other end sent its request and was gone before it was accepted: the reply fails, the App goes on (no SIGPIPE).
    func testACallerThatHasGoneDoesNotStopTheApp() throws {
        let listener = try MacLocalSocketServer().listen(socket, seconds: 1)
        defer { listener.close() }
        let fd = connect()
        XCTAssertTrue(WebWire.writeAll(fd, Data("asked".utf8)))
        close(fd)
        let caller = try XCTUnwrap(listener.accept())
        XCTAssertEqual(caller.read(most: 16), .bytes(Data("asked".utf8)))
        XCTAssertFalse(caller.write(Data("reply".utf8)))
    }
    func testAStuckClientNeverHoldsTheMainThreadAndTimesOut() throws {
        let handler = ToolCommandHandler(host: FakeToolHost(history: nil))
        let service = try service(handler)
        defer { service.stop() }
        let stuck = connect()   // sends nothing
        // Main stays free, and another client is answered meanwhile.
        var ran = false
        DispatchQueue.main.async { ran = true }
        spin { ran }
        XCTAssertTrue(ran)
        let other = connect()
        _ = WebWire.writeAll(other, try frame(""))
        let started = Date()
        let answer = readReply(other)
        XCTAssertEqual(answer?["ok"] as? Bool, true)
        XCTAssertEqual(answer?["v"] as? Int, ToolWire.version)
        XCTAssertTrue((answer?["text"] as? String ?? "").hasPrefix("DS Control is running"), "\(answer ?? [:])")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        let late = readReply(stuck, seconds: 5)
        XCTAssertEqual(late?["code"] as? String, "PROTOCOL")
    }

    func testOversizedAndOldRequestsAreRefused() throws {
        let handler = ToolCommandHandler(host: FakeToolHost(history: nil))
        let service = try service(handler)
        defer { service.stop() }
        let big = connect()
        let lines = [String](repeating: String(repeating: "x", count: 4096), count: ToolWire.maxRequest / 4096 + 2)
        _ = WebWire.writeAll(big, try WebWire.frame(ToolWire.request(CLIRequest(words: ["apply", "-"], lines: lines))))
        XCTAssertEqual(readReply(big)?["code"] as? String, "PROTOCOL")
        // The first protocol's frames (a command and its arguments) and a later one: said, never run.
        for old: [String: Any] in [["v": 1, "command": "status", "args": [:] as [String: Any]], ["v": 99, "words": ["set", "haptics", "off"]]] {
            let fd = connect()
            _ = WebWire.writeAll(fd, try WebWire.frame(old))
            let reply = readReply(fd)
            XCTAssertEqual(reply?["code"] as? String, "PROTOCOL", "\(old)")
            XCTAssertTrue((reply?["text"] as? String ?? "").contains("different versions"), "\(reply ?? [:])")
        }
    }

    // MARK: End to end, with the real dsctl

    struct Run { let status: Int32; let out: String; let err: String; var text: String { out + err } }
    func dsctl(_ arguments: [String], environment: [String: String] = [:], input: String? = nil) throws -> Run {
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = Bundle(for: ToolServiceTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("dsctl")
        process.arguments = arguments
        process.environment = ["DS_CONTROL_TOOL_SOCKET": socket, "HOME": folder.path].merging(environment) { $1 }
        process.standardOutput = out
        process.standardError = err
        let stdin = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)); try stdin.fileHandleForWriting.close() }
        var data = Data(), error = Data(), read = 0
        DispatchQueue.global().async { data = out.fileHandleForReading.readDataToEndOfFile(); DispatchQueue.main.async { read += 1 } }
        DispatchQueue.global().async { error = err.fileHandleForReading.readDataToEndOfFile(); DispatchQueue.main.async { read += 1 } }
        spin(until: { !process.isRunning }, seconds: 20)
        spin(until: { read == 2 }, seconds: 2)
        return Run(status: process.terminationStatus, out: String(decoding: data, as: UTF8.self), err: String(decoding: error, as: UTF8.self))
    }

    func testDsctlAsksTheAppAndTheCallIsRecorded() throws {
        let host = FakeToolHost(history: nil)
        let handler = ToolCommandHandler(host: host)
        handler.cue = { _ in }
        let service = try service(handler)
        defer { service.stop() }
        let agent = ["DSCTL_AGENT": "Test Agent"]
        let status = try dsctl([], environment: agent)
        XCTAssertEqual(status.status, 0)
        XCTAssertTrue(status.out.hasPrefix("DS Control is running"), status.text)
        let set = try dsctl(["set", "haptic-strength", "30%"], environment: agent)
        XCTAssertEqual(set.status, 0, set.text)
        XCTAssertTrue(set.out.hasPrefix("Changed"), set.text)
        XCTAssertEqual(host.commits, 1)
        let refused = try dsctl(["set", "agent-permissions", "open"], environment: agent)
        XCTAssertEqual(refused.status, 1)
        XCTAssertTrue(refused.err.contains("only the user can"), refused.text)
        // `apply` reads its file here and sends the lines.
        let applied = try dsctl(["apply", "-"], environment: agent, input: "set haptic-strength 50%\nset cursor-speed +1\n")
        XCTAssertEqual(applied.status, 0, applied.text)
        XCTAssertEqual(host.commits, 2, "one commit for the whole file")
        let wrong = try dsctl(["set"], environment: agent)
        XCTAssertEqual(wrong.status, 2)
        service.flush()
        spin { calls().count >= 5 }
        let recorded = calls()
        XCTAssertEqual(recorded.map { ($0["words"] as? [String])?.first ?? "" }, ["", "set", "set", "apply", "set"])
        XCTAssertEqual(recorded.map { $0["code"] as? String }, ["OK", "OK", "HUMAN_ONLY", "OK", "USAGE"])
        XCTAssertTrue(recorded.allSatisfy { $0["agent"] as? String == "Test Agent" && $0["source"] as? String == "app" && $0["peerPid"] != nil })
        XCTAssertEqual(recorded[3]["lines"] as? [String], ["set haptic-strength 50%", "set cursor-speed +1"])
    }

    func testOfflineReadsWorkAndWritesAreRefused() throws {
        // No App: nothing listens on the socket.
        let config = folder.appendingPathComponent("config/config.json")
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Configuration.shippedJSON.utf8).write(to: config)
        let read = try dsctl(["--config", config.path, "settings", "haptic-strength"])
        XCTAssertEqual(read.status, 0, read.text)
        XCTAssertTrue(read.out.contains("haptic-strength"), read.text)
        let set = try dsctl(["--config", config.path, "set", "haptic-strength", "30%", "--json"])
        XCTAssertEqual(set.status, 1)
        XCTAssertTrue(set.out.contains(#""code" : "OFFLINE""#), set.text)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), Configuration.shippedJSON, "the file is untouched")
        let empty = try dsctl(["--config", config.path, "apply", "-"], input: "")
        XCTAssertEqual(empty.status, 2, "an empty file is written wrong: \(empty.text)")
        XCTAssertEqual(try dsctl(["--config", config.path, "skill", "install"]).status, 1)
        let offlineCalls = (try? String(contentsOf: config.deletingLastPathComponent().appendingPathComponent("history/calls.jsonl"), encoding: .utf8)) ?? ""
        XCTAssertTrue(offlineCalls.contains(#""code":"OFFLINE""#), offlineCalls)
        XCTAssertTrue(offlineCalls.contains(#""source":"offline""#), offlineCalls)
    }
}
