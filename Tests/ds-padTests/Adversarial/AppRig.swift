import Darwin
import PlatformMac
import XCTest
import WebWire
import DSConfig
@testable import DSTesting
@testable import ds_pad

/// AC-RED: the App's side of the tool layer as it runs, in a temporary folder with a fake controller — the real
/// `ConfigurationStore`, the real tool service on a socket of its own, the real `dsctl` binary, the real file watcher.
/// Adversarial tests only *act* through the public ways in: `dsctl`, the socket, and writing `config.json`; the rig's
/// handles on the store are for setting up and for looking at what actually runs.
///
/// Nothing touches `~/.config/ds-pad`, the real Agent Skill folders or the real UserDefaults: `HOME` for `dsctl` is the
/// temporary folder, the Skill switch lives in a throwaway defaults suite, and the socket path is passed explicitly.
final class AppRig {
    let dir: URL
    let socket: String
    let history: ConfigHistory
    let store: ConfigurationStore
    let connection: MacConnectionRig
    let handler: ToolCommandHandler
    let service: ToolService
    private(set) var watcher: ConfigWatcher?
    var cues: [ToolCue] = []
    var fileCues: [ConfigCue] = []
    /// The watcher's reads of the file that have finished, whatever came of them (an unchanged file changes nothing else).
    private(set) var reads = 0
    private let savedAssets = Assets.shared, savedHashes = AssetHashes.shared
    private let suite = "ac-red-\(UUID().uuidString)"

    var config: URL { dir.appendingPathComponent("config.json") }
    var local: URL { dir.appendingPathComponent("local.json") }
    var calls: URL { ToolCalls.file(in: dir.appendingPathComponent("history")) }

    init(start: Configuration = .shipped, watch: Bool = true) throws {
        dir = try ConfigFixture.directory()
        XCTAssertEqual(chmod(dir.path, 0o700), 0)
        socket = (NSTemporaryDirectory() as NSString).appendingPathComponent("acred-\(UUID().uuidString.prefix(8)).sock")
        Assets.shared = Assets(root: dir)
        AssetHashes.shared = AssetHashes(file: dir.appendingPathComponent("history/assets.json"))
        history = ConfigHistory(directory: dir.appendingPathComponent("history"))
        var files = ConfigurationFileSystem(); files.directoryRoot = FileManager.default.currentDirectoryPath
        store = ConfigurationStore(current: start, path: dir.appendingPathComponent("config.json").path, source: "builtIn", files: files,
                                   transaction: ConfigTransaction(history: history))
        connection = MacConnectionRig(configuration: store.current)
        Desktop.coordinator.useConfiguration { [store] in store.current }
        connection.connect()
        let skills = AgentSkill(defaults: UserDefaults(suiteName: suite)!, content: nil, home: dir.appendingPathComponent("home"))
        handler = ToolCommandHandler(host: StoreToolHost(store: store, runtime: connection.runtime, skills: skills))
        service = ToolService(path: socket, history: dir.appendingPathComponent("history"), server: MacLocalSocketServer(), log: { _ in }) { [handler] in
            handler.handle($0, onProgress: $1, done: $2)
        }
        handler.cue = { [unowned self] in cues.append(ToolCue(rawValue: $0)!) }
        try service.start()
        if watch {
            var environment = ConfigWatcher.Environment.live(store: store, runtime: connection.runtime)
            environment.emit = { [unowned self] in fileCues.append($0) }
            // test-slim: the watcher's waits a tenth as long (the rig writes the file in one go; 0.5 s of debounce per write
            // was most of these tests).
            environment.after = { DispatchQueue.main.asyncAfter(deadline: .now() + $0 / 10, execute: $1) }
            let reload = environment.reload
            environment.reload = { [unowned self] done in reload { self.reads += 1; done($0) } }
            environment.log = { _ in }
            let watcher = ConfigWatcher(path: config.path, environment: environment)
            watcher.start()
            self.watcher = watcher
        }
    }

    func close() {
        watcher?.stop()
        service.stop()
        connection.close()
        Assets.shared = savedAssets; AssetHashes.shared = savedHashes
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(atPath: socket)
    }

    // MARK: Waiting on the main thread (the store and the service answer there)

    func spin(until condition: () -> Bool, seconds: Double = 5) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    func settle(_ seconds: Double) { spin(until: { false }, seconds: seconds) }

    // MARK: dsctl, the real binary

    static var dsctlURL: URL {
        Bundle(for: AppRig.self).bundleURL.deletingLastPathComponent().appendingPathComponent("dsctl")
    }
    /// What `dsctl … --json` printed: the same facts as its text, and the text.
    struct Reply {
        var status: Int32
        var json: [String: Any]
        var ok: Bool { json["ok"] as? Bool == true }
        var code: String? { json["code"] as? String }
        var text: String { json["text"] as? String ?? json["raw"] as? String ?? "" }
        var data: [String: Any] { json["data"] as? [String: Any] ?? [:] }
        /// The version (hash) the reply is about: what runs after a write, what was read.
        var version: String? { json["version"] as? String }
    }
    func process(_ arguments: [String], stdin: String? = nil) throws -> (Process, Pipe) {
        let process = Process(), out = Pipe()
        process.executableURL = Self.dsctlURL
        process.arguments = arguments
        process.environment = ["DS_CONTROL_TOOL_SOCKET": socket, "HOME": dir.appendingPathComponent("home").path]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        if let stdin {
            let input = Pipe(); process.standardInput = input
            try process.run()
            input.fileHandleForWriting.write(Data(stdin.utf8)); try input.fileHandleForWriting.close()
        } else {
            process.standardInput = FileHandle.nullDevice
            try process.run()
        }
        return (process, out)
    }
    func finish(_ started: [(Process, Pipe)]) -> [Reply] {
        var outputs = [Data](repeating: Data(), count: started.count)
        let group = DispatchGroup()
        for (index, (_, pipe)) in started.enumerated() {
            group.enter()
            DispatchQueue.global().async { outputs[index] = pipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        }
        spin(until: { started.allSatisfy { !$0.0.isRunning } }, seconds: 30)
        spin(until: { group.wait(timeout: .now()) == .success }, seconds: 5)
        return started.enumerated().map { index, item in
            Reply(status: item.0.terminationStatus,
                  json: (try? JSONSerialization.jsonObject(with: outputs[index]) as? [String: Any]) ?? ["raw": String(decoding: outputs[index], as: UTF8.self)])
        }
    }
    /// `dsctl <arguments> --json`, as an Agent would run it.
    @discardableResult
    func dsctl(_ arguments: String..., stdin: String? = nil) throws -> Reply { try dsctl(arguments, stdin: stdin) }
    @discardableResult
    func dsctl(_ arguments: [String], stdin: String? = nil) throws -> Reply { finish([try process(arguments + ["--json"], stdin: stdin)])[0] }
    /// Several `dsctl` at once.
    func parallel(_ commands: [[String]]) throws -> [Reply] { finish(try commands.map { try process($0 + ["--json"]) }) }

    /// The version `dsctl` (status) reports as running (opaque).
    func version() throws -> String { try XCTUnwrap(try dsctl([]).version) }

    // MARK: The socket, by hand (what any local program could send)

    func send(_ frame: [String: Any]) -> [String: Any]? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(socket.utf8) + [0]) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { Darwin.close(fd); return nil }
        guard let data = try? WebWire.frame(frame) else { Darwin.close(fd); return nil }
        _ = WebWire.writeAll(fd, data)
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
        spin(until: { finished }, seconds: 5)
        Darwin.close(fd)
        return reply
    }
    /// A request as `dsctl` sends it (the words of a command line), straight to the socket.
    func request(_ words: [String], lines: [String]? = nil) -> [String: Any]? {
        send(ToolWire.request(CLIRequest(words: words, agent: "ac-red", lines: lines)))
    }

    // MARK: Writing config.json from outside

    /// Writes the file as an editor would and waits until the watcher has read it (or `seconds` pass).
    func writeFile(_ text: String, atomically: Bool = true, seconds: Double = 5) throws {
        let before = store.status().lastExternalChange?.at, read = reads
        try Data(text.utf8).write(to: config, options: atomically ? .atomic : [])
        // test-slim: a file the same as what runs is read as unchanged and leaves no mark on the status; waiting for
        // that mark cost every rig the whole 5 seconds.
        spin(until: { store.status().lastExternalChange?.at != before || (watcher != nil && reads > read) }, seconds: seconds)
        settle(0.02)
    }

    /// What actually runs: the store's configuration, and the one the input coordinator uses.
    var running: Configuration { store.current }
    var coordinatorVersion: String { Desktop.coordinator.configuration.version }
    var fileText: String? { try? String(contentsOf: config, encoding: .utf8) }

    func callLines() -> [String] {
        service.flush()
        return ((try? String(contentsOf: calls, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    /// Every file under `history/`, as text.
    func historyText() -> String {
        history.flush(); service.flush()
        var all = ""
        for case let url as URL in FileManager.default.enumerator(at: dir.appendingPathComponent("history"), includingPropertiesForKeys: nil)! {
            all += (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        return all
    }
}

/// Every reply body a rig gave, as one assertion message.
func describe(_ reply: AppRig.Reply) -> String { "\(reply.status) \(reply.json)" }

/// What runs re-reads as itself and passes every safety rule (the same check as DSConfigTests' AdversarialLab).
func assertRunsOnlyValid(_ configuration: Configuration, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        let read = try Configuration.validated(configuration.encoded())
        XCTAssertEqual(read.version, configuration.version, "the running configuration reads back as itself " + message(), file: file, line: line)
        for rule in SafetyRules.all { try rule.check(read) }
    } catch {
        XCTFail("the running configuration does not pass: \(error) " + message(), file: file, line: line)
    }
}
