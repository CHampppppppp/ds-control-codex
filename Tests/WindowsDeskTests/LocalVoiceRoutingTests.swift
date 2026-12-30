import DSProtocol
import Foundation
import PlatformHost
import XCTest
@testable import WindowsDesk

final class LocalVoiceRoutingTests: XCTestCase {
    func testPhysicalDefaultInputReturnsToSelectedFallback() throws {
        let env = ProcessInfo.processInfo.environment
        guard let homeUID = env["DS_TEST_FALLBACK_UID"], let usbUID = env["DS_TEST_USB_UID"] else {
            throw XCTSkip("Requires an explicitly selected fallback and wired controller")
        }
        let pin = PlatformHost.defaultInputPin
        let devices = pin.inputDevices()
        let home = try XCTUnwrap(devices.first { $0.uid == homeUID })
        let controller = try XCTUnwrap(devices.first { $0.uid == usbUID })
        guard pin.defaultInput() == home.id, home.id != controller.id else { throw XCTSkip("Default input changed") }
        let routing = WindowsPage.microphoneLock
        routing.transport = { .usb }
        routing.configure(enabled: false, fallback: homeUID)
        defer {
            routing.routeHold(false)
            if pin.defaultInput() == controller.id { _ = pin.setDefaultInput(home.id) }
        }
        routing.routeHold(true)
        XCTAssertEqual(pin.defaultInput(), controller.id)
        routing.routeHold(false)
        XCTAssertEqual(pin.defaultInput(), home.id)
    }
}
