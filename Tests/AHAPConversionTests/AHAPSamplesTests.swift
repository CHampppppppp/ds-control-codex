import XCTest
import Darwin
import AHAPConversion
@testable import ds_pad

// Canonicalize both repository and temporary paths: macOS TMPDIR may itself be a symlink.
func canonicalURL(_ url: URL) throws -> URL {
    guard let path = realpath(url.path, nil) else { throw CocoaError(.fileReadNoSuchFile) }
    defer { free(path) }
    return URL(fileURLWithPath: String(cString: path))
}

final class AHAPSamplesTests: XCTestCase {
    func testAll21OriginalSamplesValidateAndRepeatByteForByte() throws {
        let root = try canonicalURL(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        let samples = root.appendingPathComponent("samples/haptics/ahap")
        let paths = try XCTUnwrap(FileManager.default.enumerator(at: samples, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "ahap" }.sorted { $0.path < $1.path }
        XCTAssertEqual(paths.count, 21)
        for path in paths {
            let input = try Data(contentsOf: path)
            let first = try AHAPConverter.convert(input, name: path.deletingPathExtension().lastPathComponent, feel: "素材预览", purpose: "测试")
            let second = try AHAPConverter.convert(input, name: path.deletingPathExtension().lastPathComponent, feel: "素材预览", purpose: "测试")
            XCTAssertEqual(first.json, second.json, path.path)
            XCTAssertEqual(first.report.text, second.report.text, path.path)
            let catalog = try HapticPresets(json: first.json)
            XCTAssertEqual(catalog.names, [path.deletingPathExtension().lastPathComponent])
            XCTAssertFalse(first.pulses.isEmpty, path.path)
            XCTAssertLessThanOrEqual(first.report.durationMS, 5000, path.path)
        }
    }
}
