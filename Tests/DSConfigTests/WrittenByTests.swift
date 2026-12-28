import XCTest
@testable import DSConfig

/// AC-COVER B1 (supplement §四 2): `writtenBy` records the build that saved the file, and nothing more. The reader
/// checks its shape and then ignores it: it is not in the configuration, its version, or any change a tool says.
final class WrittenByTests: XCTestCase {
    func file(_ extra: String) -> Data { Data(#"{"schemaVersion":1,"base":{"cross":"copy"}\#(extra)}"#.utf8) }

    func testItIsRecordedAndIgnored() throws {
        let plain = try Configuration.validated(file(""))
        let one = try Configuration.validated(file(#","writtenBy":"0.4.5 / 20261130120000-abc1234""#))
        let other = try Configuration.validated(file(#","writtenBy":"0.4.6 / 20261201120000-def5678""#))
        XCTAssertEqual(one, plain)
        XCTAssertEqual(one.version, plain.version, "the version is the configuration's, not who wrote it")
        XCTAssertEqual(other.version, plain.version)
        XCTAssertEqual(CLIChanges.lines(from: one, to: other), [], "no change to say")
        XCTAssertNil(one.fileObject["writtenBy"])
    }

    func testTheSaveWritesItAndOnlyWhenAsked() throws {
        let c = try Configuration.validated(file(""))
        let saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: c.encoded(differencesOnly: true, local: false, writtenBy: "0.4.5 / x")) as? [String: Any])
        XCTAssertEqual(saved["writtenBy"] as? String, "0.4.5 / x")
        let export = try XCTUnwrap(try JSONSerialization.jsonObject(with: c.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertNil(export["writtenBy"], "an export or check carries no writer")
        XCTAssertEqual(try Configuration.validated(c.encoded(differencesOnly: true, local: false, writtenBy: "0.4.5 / x")), c)
    }

    func testOnlyShortTextIsAccepted() {
        for bad in [#","writtenBy":4"#, #","writtenBy":{"v":"1"}"#, #","writtenBy":"\#(String(repeating: "x", count: 201))""#] {
            XCTAssertThrowsError(try Configuration.validated(file(bad)), bad) { error in
                XCTAssertTrue("\(error)".contains("writtenBy"), "\(error)")
            }
        }
    }
}
