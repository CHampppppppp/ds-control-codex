import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad

/// Real filesystem fixtures; only the OS read/stat seams are replaced in race/error cases.
final class AgentFiles {
    let parent: String
    var directory: String { parent + "/channel" }
    var file: String { directory + "/status.json" }
    init(temporaryRoot: String? = nil) throws {
        let root = temporaryRoot ?? ProcessInfo.processInfo.environment["TMPDIR"] ?? FileManager.default.currentDirectoryPath + "/.build"
        guard let resolved=realpath(root,nil) else { throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO) }
        defer { free(resolved) }
        // Resolve only the trusted system temporary root, never the channel under test.
        parent = String(cString:resolved) + "/agent-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    func write(_ text: String) throws { try Data(text.utf8).write(to: URL(fileURLWithPath: file)); _ = chmod(file, 0o600) }
    func replace(_ text: String) throws {
        let path = directory + "/next"
        try Data(text.utf8).write(to: URL(fileURLWithPath: path)); _ = chmod(path, 0o600)
        XCTAssertEqual(rename(path, file), 0)
    }
    deinit { try? FileManager.default.removeItem(atPath: parent) }
}

func agentJSON(_ source: String = "build", _ seq: UInt64 = 1, _ state: String = "done") -> String {
    "{\"source\":\"\(source)\",\"seq\":\(seq),\"state\":\"\(state)\"}\n"
}

final class AgentStatusInputTests: XCTestCase {
    func testTemporaryRootAliasWorksWhileChannelAliasesRemainRejected() throws {
        let f=try AgentFiles(), clock=ConnectionClock()
        let alias=f.parent+"/temporary-alias"
        XCTAssertEqual(symlink(f.parent,alias),0)
        let throughAlias=try AgentFiles(temporaryRoot:alias)
        XCTAssertTrue(throughAlias.parent.hasPrefix(f.parent+"/agent-"))
        var received:[Data]=[]
        let input=try AgentStatusInput(directory:throughAlias.directory,scheduler:clock.scheduler,receive:{received.append($0)})
        input.start();defer {input.stop()}
        try throughAlias.write(agentJSON());clock.advance(0.2)
        XCTAssertEqual(received,[Data(agentJSON().utf8)])
        let channelAlias=f.parent+"/channel-alias"
        XCTAssertEqual(symlink(throughAlias.directory,channelAlias),0)
        for path in [channelAlias,alias+"/"+URL(fileURLWithPath:throughAlias.parent).lastPathComponent+"/channel",throughAlias.parent+"/../"+URL(fileURLWithPath:throughAlias.parent).lastPathComponent+"/channel"] {
            XCTAssertThrowsError(try AgentStatusInput(directory:path,scheduler:clock.scheduler,receive:{_ in XCTFail("untrusted alias accepted")}))
        }
        XCTAssertThrowsError(try AgentFiles(temporaryRoot:f.parent+"/absent"))
    }
    func testStartupSnapshotPollingPartialWritesAndAtomicReplacement() throws {
        let f = try AgentFiles(), clock = ConnectionClock()
        var received: [Data] = []
        let input = try AgentStatusInput(directory: f.directory, scheduler: clock.scheduler, receive: { received.append($0) })
        defer { input.stop() }
        var info = stat()
        XCTAssertEqual(lstat(f.directory, &info), 0); XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertEqual(lstat(f.file, &info), 0); XCTAssertEqual(info.st_mode & 0o777, 0o600)
        input.start()
        try f.write("{\"source\":")
        clock.advance(0.1); XCTAssertTrue(received.isEmpty)
        try f.write(agentJSON()); clock.advance(0.099); XCTAssertTrue(received.isEmpty)
        clock.advance(0.002); XCTAssertEqual(received, [Data(agentJSON().utf8)])
        clock.advance(1); XCTAssertEqual(received.count, 1)
        try f.replace(agentJSON("build", 2, "error")); clock.advance(0.1)
        XCTAssertEqual(received.last, Data(agentJSON("build", 2, "error").utf8))
        let old = clock.jobs.map(\.action)
        input.stop(); try f.write(agentJSON("build", 3)); let count = received.count
        old.forEach { $0() }; clock.advance(1); XCTAssertEqual(received.count, count)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.file))
        let restarted = try AgentStatusInput(directory: f.directory, scheduler: clock.scheduler, receive: { received.append($0) })
        restarted.start(); clock.advance(0.2); XCTAssertEqual(received.count, count)
        try f.write(agentJSON("new-session")); clock.advance(0.1)
        XCTAssertEqual(received.count, count + 1); restarted.stop()
    }

    func testTrustChecksRejectDirectoriesLinksFIFOAndWrongPermissionsWithoutRepair() throws {
        for fault in ["mode", "symlink", "hardlink", "directory", "fifo"] {
            let f = try AgentFiles(), c = ConnectionClock()
            var received = 0, faults = 0
            let input = try AgentStatusInput(directory: f.directory, scheduler: c.scheduler,
                receive: { _ in received += 1 }, unavailable: { faults += 1 })
            input.start(); defer { input.stop() }
            try f.write(agentJSON())
            if fault == "mode" { XCTAssertEqual(chmod(f.file, 0o644), 0) }
            else {
                XCTAssertEqual(unlink(f.file), 0)
                switch fault {
                case "symlink": XCTAssertEqual(symlink("missing", f.file), 0)
                case "hardlink":
                    let other = f.directory + "/other"
                    try Data(agentJSON().utf8).write(to: URL(fileURLWithPath: other)); _ = chmod(other, 0o600)
                    XCTAssertEqual(link(other, f.file), 0)
                case "directory": try FileManager.default.createDirectory(atPath: f.file, withIntermediateDirectories: false)
                default: XCTAssertEqual(mkfifo(f.file, 0o600), 0)
                }
            }
            c.advance(0.2); XCTAssertEqual(received, 0, fault); XCTAssertGreaterThan(faults, 0, fault)
            if fault == "mode" {
                var s = stat(); XCTAssertEqual(lstat(f.file, &s), 0); XCTAssertEqual(s.st_mode & 0o777, 0o644)
            }
            try FileManager.default.removeItem(atPath: f.file)
            try f.write(agentJSON("build", 2)); c.advance(0.1); XCTAssertEqual(received, 1, fault)
        }
    }

    func testDirectoryIdentityAndPermissionRecoveryDoNotFollowReplacement() throws {
        let f = try AgentFiles(), c = ConnectionClock()
        var received = 0, faults = 0
        let input = try AgentStatusInput(directory: f.directory, scheduler: c.scheduler,
            receive: { _ in received += 1 }, unavailable: { faults += 1 })
        defer { input.stop() }; input.start()
        try f.write(agentJSON()); c.advance(0.1); XCTAssertEqual(received, 1)
        XCTAssertEqual(chmod(f.directory, 0o755), 0)
        c.advance(0.1); XCTAssertGreaterThan(faults, 0)
        XCTAssertEqual(chmod(f.directory, 0o700), 0)
        let original = f.parent + "/original"
        XCTAssertEqual(rename(f.directory, original), 0)
        try FileManager.default.createDirectory(atPath: f.directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        try f.write(agentJSON("build", 2)); c.advance(0.1); XCTAssertEqual(received, 1)
        try FileManager.default.removeItem(atPath: f.directory)
        XCTAssertEqual(rename(original, f.directory), 0)
        try f.write(agentJSON("build", 3)); c.advance(0.1); XCTAssertEqual(received, 2)
    }

    func testUnsafePathArgumentsAncestorsAndOwnershipAreRejected() throws {
        let f = try AgentFiles(), c = ConnectionClock()
        for path in ["relative", f.parent + "/../channel", f.parent + "/./channel", f.parent + "/absent/channel"] {
            XCTAssertThrowsError(try AgentStatusInput(directory: path, scheduler: c.scheduler, receive: { _ in }), path)
        }
        XCTAssertEqual(chmod(f.parent, 0o777), 0)
        XCTAssertThrowsError(try AgentStatusInput(directory: f.directory, scheduler: c.scheduler, receive: { _ in }))
        XCTAssertEqual(chmod(f.parent, 0o700), 0)
        let alias = f.parent + "/alias"
        XCTAssertEqual(symlink(f.parent, alias), 0)
        XCTAssertThrowsError(try AgentStatusInput(directory: alias + "/channel", scheduler: c.scheduler, receive: { _ in }))
        var io = AgentFileIO.live
        let original = io.inspect
        io.inspect = { fd in
            guard var s = original(fd) else { return nil }
            if s.st_mode & S_IFMT == S_IFDIR { s.st_uid = geteuid() + 1 }
            return s
        }
        XCTAssertThrowsError(try AgentStatusInput(directory: f.directory, scheduler: c.scheduler, io: io, receive: { _ in }))
        XCTAssertNil(try AgentStatusInput.directory(arguments: ["--no-light"]))
        XCTAssertEqual(try AgentStatusInput.directory(arguments: ["--agent-status-dir", f.directory]), f.directory)
        for args in [["--agent-status-dir"], ["--agent-status-dir", "relative"],
                     ["--agent-status-dir", f.directory, "--agent-status-dir", f.directory]] {
            XCTAssertThrowsError(try AgentStatusInput.directory(arguments: args))
        }
    }

    func testBoundedInputAndReadRacesRecoverOnNextStableSnapshot() throws {
        for race in ["replace", "truncate", "short", "io", "uid"] {
            let f = try AgentFiles(), c = ConnectionClock()
            var received: [Data] = [], armed = false, triggered = false
            var io = AgentFileIO.live
            let read = io.read, inspect = io.inspect
            io.read = { fd, limit in
                let bytes = read(fd, limit)
                if armed && !triggered {
                    triggered = true
                    switch race {
                    case "replace": try? f.replace(agentJSON("build", 2))
                    case "truncate": try? f.write("")
                    case "short": return bytes.map { Data($0.dropLast()) }
                    case "io": return nil
                    default: break
                    }
                }
                return bytes
            }
            io.inspect = { fd in
                guard var s = inspect(fd) else { return nil }
                if armed && race == "uid" && s.st_mode & S_IFMT == S_IFREG { s.st_uid = geteuid() + 1; triggered = true }
                return s
            }
            let input = try AgentStatusInput(directory: f.directory, scheduler: c.scheduler, io: io, receive: { received.append($0) })
            input.start(); defer { input.stop() }
            armed = true; try f.write(agentJSON()); c.advance(0.1)
            XCTAssertTrue(triggered, race); XCTAssertTrue(received.isEmpty, race)
            armed = false; try f.write(agentJSON("build", 3)); c.advance(0.1)
            XCTAssertEqual(received, [Data(agentJSON("build", 3).utf8)], race)
        }
        let f = try AgentFiles(), c = ConnectionClock()
        var received: [Data] = []
        let input = try AgentStatusInput(directory: f.directory, scheduler: c.scheduler, receive: { received.append($0) })
        input.start(); defer { input.stop() }
        let base = agentJSON().dropLast()
        let maxLine = String(base) + String(repeating: " ", count: 1023 - base.utf8.count) + "\n"
        try f.write(maxLine); c.advance(0.1); XCTAssertEqual(received.first?.count, 1024)
        try f.write(String(repeating: " ", count: 4096)); c.advance(0.1); XCTAssertEqual(received.count, 1)
        try f.write(agentJSON("build", 2)); c.advance(0.1); XCTAssertEqual(received.count, 2)
        try f.write(agentJSON("A")); try f.write(agentJSON("B")); c.advance(0.1)
        XCTAssertEqual(received.last, Data(agentJSON("B").utf8))
    }
}
