import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// CFG-CORE · 扳机: each trigger use plays the preset its call site named before (024e81a), and `triggerUses`
/// replaces `--safe-trigger`.
final class TriggerUsesTests: XCTestCase {
    private func preset(_ name: String) throws -> [UInt8] { try XCTUnwrap(try HapticPresets.builtIn.preset(named: name).triggerBytes()) }

    func testUsesPlayTheOldPresets() throws {
        let c = Configuration.builtIn
        XCTAssertEqual(TriggerUse.bytes("safety-wall", in: c), try preset("confirm-wall"))
        XCTAssertEqual(TriggerUse.bytes("press-confirm", in: c), try preset("confirm-wall"))
        XCTAssertEqual(TriggerUse.bytes("recording", in: c), try preset("recording-pulse"))
        XCTAssertEqual(TriggerUse.bytes("pad-section", in: c), try preset("pad-section-step"))
        XCTAssertEqual(TriggerUse.bytes("pad-drawer", in: c), try preset("pad-drawer-pull"), "M2: the list's head, R2 pulled like a drawer")
        XCTAssertNil(TriggerUse.bytes("no-such-use", in: c))
    }
    func testSafetyWallChoiceMatchesTheOldFlag() throws {
        let flagged = Configuration.builtIn.applyingLaunch(["--safe-trigger", "damped"])
        XCTAssertEqual(TriggerUse.effect("safety-wall", in: flagged), "damped-wall")
        XCTAssertEqual(TriggerUse.bytes("safety-wall", in: flagged), try preset("damped-wall"))
        // Any other value kept the wall, as `--safe-trigger` did.
        XCTAssertEqual(TriggerUse.effect("safety-wall", in: Configuration.builtIn.applyingLaunch(["--safe-trigger", "wall"])), "confirm-wall")

        var configured = Configuration.builtIn
        configured.triggerUses[use: "safety-wall"] = "damped-wall"
        XCTAssertEqual(TriggerUse.bytes("safety-wall", in: configured), try preset("damped-wall"))
        // Setting it back to the default leaves nothing to write.
        configured.triggerUses[use: "safety-wall"] = "confirm-wall"
        XCTAssertEqual(configured.triggerUses, Configuration.builtIn.triggerUses)
    }
    /// CFG-TRIGGER: every use is a setting and may pick any effect (`off`, a built-in, a library entry); the old one
    /// `safety-wall` row is still read, for older files.
    func testEveryUseIsASetting() {
        XCTAssertEqual(Configuration.TriggerUses.fields.map(\.name), Names.table.triggerUses.map(\.name) + ["safety-wall"])
        for use in Names.table.triggerUses where use.effect != "off" {
            XCTAssertNoThrow(try HapticPresets.builtIn.preset(named: use.effect).triggerBytes(), use.name)
        }
    }
}
