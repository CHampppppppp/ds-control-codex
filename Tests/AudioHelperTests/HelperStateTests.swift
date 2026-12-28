import XCTest
@testable import AudioHelperCore

/// The root helper's decisions (Sources/AudioHelperCore/HelperState.swift), without XPC.
final class HelperStateTests: XCTestCase {
    func testDevicesExistOnlyWhileTheAppHoldsABluetoothController() {
        var s = HelperState()
        XCTAssertEqual(s.pluginHello(1), [])
        XCTAssertEqual(s.request(.micStart, from: 1).status, HelperState.noDevice)
        XCTAssertEqual(s.appHello(2), [.lease(app: 2, mic: false, speaker: false)])
        XCTAssertEqual(s.request(.micStart, from: 1).status, HelperState.noDevice)
        XCTAssertEqual(s.presence(true, from: 2), [.presence(plugin: 1, connected: true)])
        XCTAssertEqual(s.presence(true, from: 2), [])
        let start = s.request(.micStart, from: 1)
        XCTAssertEqual(start.status, HelperState.ok); XCTAssertEqual(start.effects, [.lease(app: 2, mic: true, speaker: false)])
        XCTAssertEqual(s.request(.speakerStart, from: 1).effects, [.lease(app: 2, mic: true, speaker: true)])
        XCTAssertEqual(s.request(.micStop, from: 1).effects, [.lease(app: 2, mic: false, speaker: true)])
        // The controller left: leases end and the plug-in hides its devices.
        XCTAssertEqual(s.presence(false, from: 2), [.lease(app: 2, mic: false, speaker: false), .presence(plugin: 1, connected: false)])
    }

    func testOnlyTheActivePeersAreHeard() {
        var s = HelperState()
        _ = s.pluginHello(1); _ = s.appHello(2)
        XCTAssertEqual(s.presence(true, from: 9), []); XCTAssertFalse(s.connected)
        XCTAssertEqual(s.request(.micStart, from: 9).status, HelperState.io)
        XCTAssertEqual(s.link(fast: true, from: 9), [])
    }

    func testTheAppLeavingEndsEverythingItStarted() {
        var s = HelperState()
        _ = s.pluginHello(1); _ = s.appHello(2); _ = s.presence(true, from: 2)
        _ = s.request(.micStart, from: 1)
        XCTAssertEqual(s.link(fast: true, from: 2), [.link(fast: true)])
        XCTAssertEqual(s.link(fast: true, from: 2), [])
        XCTAssertEqual(s.gone(2), [.link(fast: false), .presence(plugin: 1, connected: false)])
        XCTAssertFalse(s.mic); XCTAssertFalse(s.fast); XCTAssertNil(s.app)
    }

    func testANewAppReplacesTheOldOneAndLearnsTheLeases() {
        var s = HelperState()
        _ = s.pluginHello(1); _ = s.appHello(2); _ = s.presence(true, from: 2); _ = s.link(fast: true, from: 2)
        _ = s.request(.speakerStart, from: 1)
        XCTAssertEqual(s.appHello(3), [.cancel(2), .link(fast: false), .presence(plugin: 1, connected: false),
                                       .lease(app: 3, mic: false, speaker: false)])
        XCTAssertEqual(s.presence(true, from: 3), [.presence(plugin: 1, connected: true)])
    }

    func testANewPluginDropsTheOldPluginsLeases() {
        var s = HelperState()
        _ = s.pluginHello(1); _ = s.appHello(2); _ = s.presence(true, from: 2)
        _ = s.request(.micStart, from: 1)
        XCTAssertEqual(s.pluginHello(4), [.cancel(1), .lease(app: 2, mic: false, speaker: false)])
        XCTAssertEqual(s.request(.micStart, from: 1).status, HelperState.io)
        XCTAssertEqual(s.request(.micStart, from: 4).status, HelperState.ok)
        XCTAssertEqual(s.gone(4), [.lease(app: 2, mic: false, speaker: false)])
    }

    /// HANDOFF-RADIO: only the App holds the radio pause, once; it ends when the App goes away or a new one says hello.
    func testRadioPauseIsHeldByTheAppAndEndsWithIt() {
        var s = HelperState()
        _ = s.pluginHello(1); _ = s.appHello(2)
        XCTAssertEqual(s.quietRadio(true, from: 1), [])
        XCTAssertEqual(s.quietRadio(true, from: 2), [.quietRadio(true)])
        XCTAssertEqual(s.quietRadio(true, from: 2), [])
        XCTAssertEqual(s.quietRadio(false, from: 2), [.quietRadio(false)])
        _ = s.quietRadio(true, from: 2)
        XCTAssertEqual(s.gone(2), [.quietRadio(false)])
        XCTAssertFalse(s.quiet)
        _ = s.appHello(3); _ = s.quietRadio(true, from: 3)
        XCTAssertEqual(s.appHello(4), [.cancel(3), .quietRadio(false), .lease(app: 4, mic: false, speaker: false)])
    }

}
