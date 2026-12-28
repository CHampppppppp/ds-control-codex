import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad

/// A process killed while it writes; the rest of the log is in DSRuntimeTests.
final class UsageLogTests: XCTestCase {
    func testCrashChild() throws {
        guard let path = ProcessInfo.processInfo.environment["USAGE_CRASH_CHILD"] else {
            throw XCTSkip("Only executed by the isolated crash child")
        }
        let url = URL(fileURLWithPath: path)
        let writer = try UsageWriter.open(url: url)
        var tracker = UsageTracker()
        let press = tracker.observe(["cross"], now: 0) + tracker.observe([], now: 0.05)
        XCTAssertTrue(writer.submit(press))
        // The ready marker means active is already durable, not that a tail event exists.
        try Data("ready".utf8).write(to: url.appendingPathExtension("ready"))
        while true { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }
    func testKilledProcessCannotBeReportedComplete() throws {
        let url = try ConfigFixture.directory().appendingPathComponent("usage.jsonl")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest")
        child.arguments = ["-XCTest", "ds_padTests.UsageLogTests/testCrashChild", Bundle(for: UsageLogTests.self).bundlePath]
        child.environment = ProcessInfo.processInfo.environment.merging(["USAGE_CRASH_CHILD": url.path]) { _, rhs in rhs }
        let output = Pipe()
        child.standardOutput = output; child.standardError = output
        try child.run()
        defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
        let ready = url.appendingPathExtension("ready")
        let deadline = Date(timeIntervalSinceNow: 5)
        while !FileManager.default.fileExists(atPath: ready.path), child.isRunning, Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: ready.path))
        kill(child.processIdentifier, SIGKILL)
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertEqual(UsageReport.read(url: url).exitCode, 2)
    }
}
