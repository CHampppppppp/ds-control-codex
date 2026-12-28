import XCTest
@testable import ds_pad

final class AHAPCommandTests: XCTestCase {
    func run(_ arguments: [String], in directory: URL) throws -> (Int32, Data, String) {
        let process = Process()
        let bundle = Bundle(for: AHAPCommandTests.self).bundleURL
        let debug = bundle.deletingLastPathComponent()
        process.executableURL = try canonicalURL(debug.appendingPathComponent("ds-haptic-convert"))
        process.arguments = arguments
        let out = directory.appendingPathComponent(UUID().uuidString)
        let err = directory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: out.path, contents: nil)
        FileManager.default.createFile(atPath: err.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: out), stderr = try FileHandle(forWritingTo: err)
        defer { try? stdout.close(); try? stderr.close() }
        process.standardOutput = stdout; process.standardError = stderr
        try process.run(); process.waitUntilExit()
        return (process.terminationStatus, try Data(contentsOf: out), String(decoding: try Data(contentsOf: err), as: UTF8.self))
    }
    func testCLIProducesCleanJSONPreviewAndAtomicFailure() throws {
        let root = try canonicalURL(URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"]
            ?? FileManager.default.temporaryDirectory.path))
        let directory = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let temp = try canonicalURL(directory)
        let alias = temp.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: temp)
        XCTAssertEqual(try canonicalURL(alias), temp)
        let input = alias.appendingPathComponent("input.ahap"), output = alias.appendingPathComponent("preset.json")
        try Data(#"{"Pattern":[{"Event":{"EventType":"HapticTransient",},},],}"#.utf8).write(to: input)
        let args = [input.path,"--name","cli","--feel","f","--purpose","p"]
        let success = try run(args + ["--preview"], in: temp)
        XCTAssertEqual(success.0, 0, success.2)
        XCTAssertEqual(try HapticPresets(json: success.1).names, ["cli"])
        XCTAssertTrue(success.2.contains("strong")); XCTAssertTrue(success.2.contains("weak"))
        XCTAssertTrue(success.2.contains("30"))
        let written = try run(args + ["--out",output.path], in: temp)
        XCTAssertEqual(written.0, 0, written.2); XCTAssertTrue(written.1.isEmpty)
        XCTAssertEqual(try Data(contentsOf: output), success.1)
        for bad in [["--gain","NaN"], ["--gain","1","--gain","1"], ["--sample-ms","9"],
                    ["--sample-ms","10.5"], ["--unknown"], ["--out"], ["--name","again"]] {
            let failure = try run(args + ["--out",output.path] + bad, in: temp)
            XCTAssertNotEqual(failure.0, 0); XCTAssertTrue(failure.1.isEmpty); XCTAssertFalse(failure.2.isEmpty)
            XCTAssertEqual(try Data(contentsOf: output), success.1)
        }
        try Data("{".utf8).write(to: input)
        let damaged = try run(args + ["--out", output.path], in: temp)
        XCTAssertNotEqual(damaged.0, 0); XCTAssertTrue(damaged.1.isEmpty)
        XCTAssertEqual(try Data(contentsOf: output), success.1)
        let help = try run(["--help"], in: temp)
        XCTAssertEqual(help.0, 0); XCTAssertFalse(help.1.isEmpty)
    }
}
