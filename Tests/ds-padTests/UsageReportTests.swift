import XCTest
import Foundation
@testable import DSTesting
@testable import ds_pad

/// The command line of the built app. The report itself is in DSRuntimeTests.
final class UsageReportTests: XCTestCase {
    func testRealReportCLIExitsBeforeHardwareAndValidatesArguments() throws {
        let executable = Bundle(for: UsageReportTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ds-pad")
        for (args, code): ([String], Int32) in [
            (["--usage-report", "--usage-log", "/nonexistent/usage.jsonl"], 2),
            (["--usage-report", "--usage-short-ms", "-1"], 64)
        ] {
            let process = Process()
            process.executableURL = executable
            process.arguments = args
            let pipe = Pipe()
            process.standardOutput = pipe; process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, code)
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(text.contains("辅助功能权限"))
            XCTAssertFalse(text.contains("ds-pad 启动"))
        }
    }
}
