#!/usr/bin/env swift
// Reproducible software workload. No HID, window or hardware CPU claim.
import Foundation

func run(_ executable: String, _ arguments: [String], at directory: URL? = nil,
         environment: [String: String]? = nil, log: URL? = nil) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    if let directory { process.currentDirectoryURL = directory }
    if let environment { process.environment = environment }
    let pipe = Pipe()
    process.standardOutput = pipe; process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if let log { try data.write(to: log) }
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "measure-input", code: Int(process.terminationStatus),
            userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "command failed"])
    }
    return String(data: data, encoding: .utf8) ?? ""
}

let harness = #"""
import Foundation
import CoreGraphics
import Darwin

let moving = CommandLine.arguments.contains("--moving")
let constant = CommandLine.arguments.contains("--constant")
let realtime = CommandLine.arguments.contains("--realtime")
let seconds = moving ? 30.0 : 60.0
var now = 0.0, queries = 0, queryAvailable = 0, querySeconds = 0.0, outputs = 0
var digest: UInt64 = 14695981039346656037
var feedback = 0
func readSession() -> Bool {
    queries += 1
    if !constant {
        let start = ProcessInfo.processInfo.systemUptime
        if Desktop.InputCoordinator.systemSessionAvailable() { queryAvailable += 1 }
        querySeconds += ProcessInfo.processInfo.systemUptime - start
    }
    // Both versions run a valid synthetic session; raw availability is reported separately.
    return true
}
__PERMIT__
Desktop.dryRun = true
let keyboard = KeyboardOutput(); keyboard.dryRun = true
let coordinator = Desktop.InputCoordinator(keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
    sessionAvailable: available, notifications: false,
    optionsScheduler: .init(now: { now }, schedule: { _, _, _ in {} }))
Desktop.coordinator = coordinator
coordinator.onNavigationContext = { _, _ in feedback += 1; _ = coordinator.navigationAllowed }
Desktop.onFeedback = { _ in feedback += 1; _ = coordinator.navigationAllowed }
coordinator.observe = { _, events, _ in
    for event in events {
        outputs += 1
        for byte in String(reflecting: event).utf8 { digest = (digest ^ UInt64(byte)) &* 1099511628211 }
    }
}
var input = DesktopInput.Snapshot()
if moving { input.leftX = 0.8; input.rightY = 0.5 }
let start = ProcessInfo.processInfo.systemUptime, cpu = clock()
var refreshes = 0
func advance(_ time: Double) {
    if realtime {
        let remaining = start + time - ProcessInfo.processInfo.systemUptime
        if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
    }
    now = time
    __REFRESH__
}
advance(0)
coordinator.begin(.init(), at: 0)
var tick = 1.0 / 120
let reports = Int(seconds * 500)
for i in 0..<reports {
    let reportTime = Double(i) / 500
    while tick <= reportTime {
        advance(tick); coordinator.receive(input, cause: .tick, at: tick); tick += 1.0 / 120
    }
    advance(reportTime)
    coordinator.receive(input, cause: .input, at: now)
    coordinator.receiveTouch(.contacts([]), at: now)
}
let result: [String: Any] = ["synthetic": true, "moving": moving, "constant": constant,
    "pace": realtime ? "realtime" : "compressed", "virtual_seconds": seconds, "reports": reports,
    "cpu_seconds": Double(clock() - cpu) / Double(CLOCKS_PER_SEC),
    "wall_seconds": ProcessInfo.processInfo.systemUptime - start,
    "queries": queries, "raw_available": queryAvailable, "query_wall_seconds": querySeconds,
    "feedback": feedback, "outputs": outputs, "output_digest": String(digest)]
print("MEASURE " + String(data: try! JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
coordinator.end(at: now)
Desktop.onFeedback = nil; coordinator.onNavigationContext = nil
"""#

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.contains("--help") {
        print("swift scripts/measure-input.swift --revision SHA [--revision SHA] --out DIR [--rounds 3] [--realtime] [--sample]")
        exit(0)
    }
    func values(_ flag: String) -> [String] {
        arguments.indices.compactMap { i in arguments[i] == flag && i + 1 < arguments.count ? arguments[i + 1] : nil }
    }
    let revisions = values("--revision")
    guard !revisions.isEmpty, let output = values("--out").first else {
        throw NSError(domain: "measure-input", code: 64, userInfo: [NSLocalizedDescriptionKey: "Use --help; fixed revisions and --out required"])
    }
    let rounds = Int(values("--rounds").first ?? "3") ?? 0
    guard rounds > 0 else { throw NSError(domain: "measure-input", code: 64) }
    let root = URL(fileURLWithPath: output, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let repository = URL(fileURLWithPath: try run("/Library/Developer/CommandLineTools/usr/bin/git", ["rev-parse", "--show-toplevel"]).trimmingCharacters(in: .whitespacesAndNewlines))
    let clt = "/Library/Developer/CommandLineTools"
    let sdk = clt + "/SDKs/MacOSX.sdk"
    var environment = ProcessInfo.processInfo.environment
    environment["DEVELOPER_DIR"] = clt; environment["SDKROOT"] = sdk
    environment["TMPDIR"] = root.path + "/"
    environment["CLANG_MODULE_CACHE_PATH"] = root.appendingPathComponent("modules").path
    environment["SWIFTPM_MODULECACHE_OVERRIDE"] = root.appendingPathComponent("modules").path
    var binaries: [(String, URL)] = []
    for revision in revisions {
        let sha = try run("/Library/Developer/CommandLineTools/usr/bin/git", ["rev-parse", "--verify", revision + "^{commit}"], at: repository).trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = root.appendingPathComponent(String(sha.prefix(12)), isDirectory: true)
        guard !FileManager.default.fileExists(atPath: snapshot.path) else {
            throw NSError(domain: "measure-input", code: 64, userInfo: [NSLocalizedDescriptionKey: "Use a new output directory; refusing stale snapshot " + snapshot.path])
        }
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        let archive = snapshot.appendingPathComponent("source.tar")
        _ = try run("/Library/Developer/CommandLineTools/usr/bin/git", ["archive", "--format=tar", "--output=" + archive.path, sha], at: repository)
        _ = try run("/usr/bin/tar", ["-xf", archive.path, "-C", snapshot.path])
        try FileManager.default.removeItem(at: archive)
        let cached = FileManager.default.fileExists(atPath: snapshot.appendingPathComponent("Sources/ds-pad/SessionAvailability.swift").path)
        let permit = cached
            ? "let lease = SessionAvailability(now: { now }, read: readSession)\nlet available: () -> Bool = { lease.allowed }\nvar nextRefresh = 0.0"
            : "let available: () -> Bool = readSession"
        let source = harness.replacingOccurrences(of: "__PERMIT__", with: permit)
            .replacingOccurrences(of: "__REFRESH__", with: cached ? "if now >= nextRefresh { lease.refresh(); refreshes += 1; nextRefresh += 0.050 }" : "")
        try source.write(to: snapshot.appendingPathComponent("Sources/ds-pad/main.swift"), atomically: true, encoding: .utf8)
        let build = snapshot.appendingPathComponent("build")
        _ = try run(clt + "/usr/bin/swift", ["build", "--build-system", "native", "--disable-sandbox", "--cache-path", root.appendingPathComponent("cache").path,
            "--config-path", root.appendingPathComponent("config").path, "--security-path", root.appendingPathComponent("security").path,
            "--scratch-path", build.path, "--sdk", sdk, "--toolchain", clt, "-c", "release", "--product", "ds-pad"],
            at: snapshot, environment: environment, log: snapshot.appendingPathComponent("build.log"))
        binaries.append((sha, build.appendingPathComponent("release/ds-pad")))
    }
    var records: [[String: Any]] = []
    for round in 1...rounds {
        let order = round % 2 == 0 ? Array(binaries.reversed()) : binaries
        for (sha, binary) in order {
            for moving in [false, true] {
                for constant in [false, true] {
                    var flags = moving ? ["--moving"] : []
                    if constant { flags.append("--constant") }
                    if arguments.contains("--realtime") { flags.append("--realtime") }
                    let text = try run(binary.path, flags, environment: environment)
                    guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("MEASURE ") }),
                        var record = try JSONSerialization.jsonObject(with: Data(line.dropFirst(8).utf8)) as? [String: Any] else {
                        throw NSError(domain: "measure-input", code: 1)
                    }
                    record["revision"] = sha; record["round"] = round
                    records.append(record)
                    print(String(data: try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]), encoding: .utf8)!)
                }
            }
        }
    }
    if arguments.contains("--sample") {
        for (sha, binary) in binaries {
            let process = Process()
            process.executableURL = binary; process.arguments = ["--realtime"]
            process.environment = environment; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run()
            _ = try run("/usr/bin/sample", [String(process.processIdentifier), "3", "-file", root.appendingPathComponent(String(sha.prefix(12)) + ".sample").path])
            process.terminate(); process.waitUntilExit()
        }
    }
    let identity: [String: Any] = ["clt": clt, "sdk": sdk,
        "toolchain": try run(clt + "/usr/bin/swift", ["--version"], environment: environment), "records": records]
    try JSONSerialization.data(withJSONObject: identity, options: [.sortedKeys, .prettyPrinted]).write(to: root.appendingPathComponent("results.json"))
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
