import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// R2/R3: the session follows the front app's thin layer and never swaps under a held input.
final class ProfileSwitchTests: XCTestCase {
    // Issue 32: a Profile turned off stays in the file, and Global applies in its app until it is on again.
    func testAProfileTurnedOffLeavesGlobalInEffect() throws {
        let layer=#""base":{"options":"tab"},"apps":{"com.test.a":{"base":{"options":"mouse_right"}"#
        let on=ConfigFixture.value(layer+"}}"),off=ConfigFixture.value(layer+#","enabled":false}}"#)
        XCTAssertEqual(off.apps["com.test.a"]?.base["options"],.mouse_right,"still there to edit")
        let written=try off.encoded(differencesOnly:true)
        XCTAssertEqual(try Configuration.candidate(written,cli:.init()),off);XCTAssertNotEqual(on.version,off.version)
        XCTAssertFalse(String(decoding:try on.encoded(differencesOnly:true),as:UTF8.self).contains("enabled"),"on is not written")
        for bad in [#""apps":{"com.test.a":{"enabled":"no"}}"#,"\"apps\":{\"\(Configuration.selfApp)\":{\"enabled\":false}}"] {
            XCTAssertThrowsError(try Configuration.candidate(Data("{\"schemaVersion\":1,\(bad)}".utf8),cli:.init()))
        }

        let r=ConnectionRig(configuration:off)
        defer {r.close()};r.connect()
        r.runtime.frontAppChanged("com.test.a")
        XCTAssertNil(r.runtime.activeProfile);XCTAssertEqual(Desk.session.configuration.base["options"],.tab)
        r.runtime.configurationPublication(on)()
        XCTAssertEqual(r.runtime.activeProfile,"com.test.a");XCTAssertEqual(Desk.session.configuration.base["options"],.mouse_right)
        r.runtime.configurationPublication(off)()
        XCTAssertNil(r.runtime.activeProfile)
    }
    func testFrontAppSwitchesLayerOnlyOnceNothingIsHeld() {
        let config=ConfigFixture.value(#""base":{"options":"tab"},"apps":{"com.test.a":{"base":{"options":"mouse_right"}}}"#)
        let r=ConnectionRig(configuration:config)
        defer {r.close()};r.connect()
        r.runtime.frontAppChanged("com.test.a")
        XCTAssertEqual(r.runtime.activeProfile,"com.test.a")
        XCTAssertEqual(Desk.session.configuration.base["options"],.mouse_right)
        XCTAssertEqual(Desk.session.configuration.base["cross"],.mouse_left) // follows Global
        r.events=[]
        r.input(.init(buttons:[.options]));r.clock.advance(0.1);r.input(.init())
        XCTAssertEqual(r.events.filter{$0.type == .rightMouseDown}.count,1)

        r.input(.init(buttons:[.cross]))                     // hold ✕ (left mouse) across the switch
        r.runtime.frontAppChanged("com.other")
        XCTAssertEqual(r.runtime.activeProfile,"com.test.a")
        r.input(.init())                                 // releasing completes the click, then the swap happens
        XCTAssertNil(r.runtime.activeProfile)
        XCTAssertEqual(r.events.filter{$0.type == .leftMouseDown}.count,r.events.filter{$0.type == .leftMouseUp}.count)
        XCTAssertEqual(Desk.session.configuration.base["options"],.tab)
    }
}
