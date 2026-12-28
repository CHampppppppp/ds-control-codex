import XCTest
@testable import DSTesting
@testable import ds_pad

/// The mode of the file by number, which only macOS has (AgentPermissionsTests asks `Files.isPrivate` on both systems).
final class ConfirmedValuesModeTests: XCTestCase {
    func testTheConfirmedValuesAreReadableByThisUserOnly() throws {
        let dir = try ConfigFixture.directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let confirmed = ConfirmedValues(file: dir.appendingPathComponent("confirmed.json"))
        confirmed.set(AgentPermissions.confirmedKey, AgentPermissions.encode(Configuration.Agent(tier: .direct)))
        let mode = try FileManager.default.attributesOfItem(atPath: confirmed.file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }
}
