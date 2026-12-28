import XCTest
import Foundation
@testable import DSConfig

/// XP-117 (design.md §6): contracts/bridge.json is the one source of the page bridge. The generated Swift table must
/// say what the JSON says (scripts/gen-bridge.mjs), and `hello` answers from it on both systems.
final class BridgeContractTests: XCTestCase {
    private static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("contracts/bridge.json")

    private func json() throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: Self.source)) as? [String: Any])
    }

    func testTheGeneratedTableIsTheJSON() throws {
        let json = try json()
        XCTAssertEqual(json["contract"] as? Int, BridgeContract.contract)
        XCTAssertEqual(json["envelopeVersion"] as? Int, BridgeContract.envelopeVersion)
        XCTAssertEqual(json["assetBase"] as? String, BridgeContract.assetBase)
        XCTAssertEqual(json["events"] as? [String], BridgeContract.events)
        XCTAssertEqual((json["capabilities"] as? [String: Any]).map { Set($0.keys) }, Set(BridgeContract.capabilities))
        let requests = try XCTUnwrap(json["requests"] as? [String: [String: Any]])
        XCTAssertEqual(Set(requests.keys), Set(BridgeContract.requests.keys))
        for (name, fields) in requests {
            let request = BridgeContract.requests[name]
            XCTAssertEqual(fields["domain"] as? String, request?.domain, name)
            XCTAssertEqual((fields["required"] as? [String]).map(Set.init), request?.required, name)
            XCTAssertEqual((fields["optional"] as? [String]).map(Set.init), request?.optional, name)
        }
        let labels = try XCTUnwrap(json["keyLabels"] as? [String: [String: String]])
        for system in KeyCatalog.System.allCases {
            let generated = BridgeContract.keyLabels[system] ?? [:]
            XCTAssertEqual(labels[system.rawValue], Dictionary(uniqueKeysWithValues: generated.map { ($0.key.rawValue, $0.value) }))
        }
    }
    /// Which requests there are is in AppBridgeCommandsTests, by name.
    func testEveryRequestHasADomainAndNoFieldIsBothRequiredAndOptional() {
        for (name, request) in BridgeContract.requests {
            XCTAssertFalse(request.domain.isEmpty, name)
            XCTAssertTrue(request.required.isDisjoint(with: request.optional), name)
        }
    }

    func testHelloOnEachSystem() throws {
        let mac = BridgeContract.hello(system: .mac, reported: ["audio.virtualMic": true, "made.up": true])
        XCTAssertEqual(mac["contract"] as? Int, 2)
        XCTAssertEqual(mac["variant"] as? String, "mac")
        XCTAssertEqual(mac["assetBase"] as? String, "dscontrol://app/")
        let macFlags = try XCTUnwrap(mac["capabilities"] as? [String: Bool])
        XCTAssertEqual(macFlags, ["keys.system": false, "keys.fn": true, "audio.virtualMic": true, "input.elevatedTargets": false],
                       "unreported is false, unknown names are not passed on")
        let macKeys = try XCTUnwrap(mac["keys"] as? [String: Any])
        XCTAssertEqual(macKeys["layout"] as? String, "apple-ansi")
        let macLabels = try XCTUnwrap(macKeys["labels"] as? [String: String])
        XCTAssertEqual(macLabels["PrimaryLeft"], "⌘")
        XCTAssertEqual(macLabels["AltLeft"], "⌥")
        XCTAssertEqual(macLabels["Fn"], "fn")
        XCTAssertNil(macLabels["KeyA"], "only modifiers")

        let win = BridgeContract.hello(system: .win, reported: [:])
        XCTAssertEqual(win["variant"] as? String, "win")
        let winFlags = try XCTUnwrap(win["capabilities"] as? [String: Bool])
        XCTAssertEqual(winFlags["keys.system"], true)
        XCTAssertEqual(winFlags["keys.fn"], false)
        let winLabels = try XCTUnwrap((win["keys"] as? [String: Any])?["labels"] as? [String: String])
        XCTAssertEqual(winLabels["PrimaryLeft"], "Ctrl")
        XCTAssertNil(winLabels["Fn"], "Windows has no Fn key the App sees")
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: win), "the answer crosses the bridge as JSON")
    }
}
