import XCTest
import PAL
import PALTesting
import DSProtocol
@testable import DSRuntime

/// XP-107: the connection to one controller, on the fake controller system and the virtual loop. The App's own tests
/// of it (DualSenseHIDTests, with the App's fake hardware) stay where they are and run on macOS; these are the ones
/// every system runs.
final class HIDConnectionTests: XCTestCase {
    private var hid: FakeHID!, loop: VirtualLoop!, connection: HIDConnection!, changes = 0

    override func setUp() {
        hid = FakeHID(); hid.isMicrophone = BluetoothReport.isMicrophone
        loop = VirtualLoop()
        connection = HIDConnection(system: HIDSystem(hid))
        connection.tasks = ConnectionTasks(.on(loop, clock: loop))
        changes = 0
        connection.onChange = { [unowned self] in changes += 1 }
    }
    override func tearDown() { connection.stop(); connection = nil; hid = nil; loop = nil }

    private func report(_ marker: UInt8) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 63); bytes[0] = 2; bytes[45] = marker
        return bytes
    }

    func testFindsOnlyControllersAndTakesOneWhenThereIsOne() {
        hid.attach(id: 1, product: 0x09CC)            // another Sony controller
        hid.attach(id: 2, usagePage: 0x0C, usage: 1)  // the DualSense's other interface
        hid.attach(id: 3)
        connection.start()
        XCTAssertEqual(connection.devices, [3])
        XCTAssertNil(connection.openError)
        XCTAssertFalse(connection.ready)
        XCTAssertTrue(connection.activate(3))
        XCTAssertTrue(connection.ready)
        XCTAssertEqual(connection.transport, .usb)
        XCTAssertEqual(connection.product, 0x0CE6)
        XCTAssertTrue(hid.isSeized(3), "the App holds the controller while it has it")
        XCTAssertEqual(connection.seizeResult, HIDCode.success)

        hid.attach(id: 4, link: .bluetooth)
        XCTAssertEqual(connection.devices, [3, 4])
        connection.deactivate()
        XCTAssertFalse(connection.activate(3), "two controllers: neither is taken")
        hid.detach(4)
        XCTAssertTrue(connection.activate(3))
        hid.detach(3)
        XCTAssertFalse(connection.ready, "the controller left")
        XCTAssertTrue(connection.devices.isEmpty)
        XCTAssertGreaterThanOrEqual(changes, 4)
    }

    func testAStartTheSystemRefusesLeavesNothing() {
        hid.attach(id: 1); hid.startResult = HIDCode.notReady
        connection.start()
        XCTAssertEqual(connection.openError, HIDCode.notReady)
        XCTAssertTrue(connection.devices.isEmpty)
        XCTAssertEqual(connection.send(report(1)), HIDCode.notReady)
    }

    func testUSBWritesGoOutAsTheyAre() {
        hid.attach(id: 1); connection.start(); connection.activate(1)
        XCTAssertEqual(connection.send(report(7)), HIDCode.success)
        XCTAssertEqual(hid.writes.map(\.bytes), [report(7)])
        XCTAssertEqual(connection.send([]), HIDCode.badArgument)
    }

    func testBluetoothWritesAreFramedWithARunningSequenceAndChecksum() {
        hid.attach(id: 1, link: .bluetooth); connection.start(); connection.activate(1)
        for index in 0..<18 { XCTAssertEqual(connection.send(report(UInt8(index))), HIDCode.success) }
        XCTAssertEqual(hid.writes.count, 18)
        for (index, write) in hid.writes.enumerated() {
            XCTAssertEqual(write.bytes, BluetoothReport.output(report(UInt8(index)), sequence: UInt8(index % 16)), "write \(index)")
        }
        XCTAssertEqual(connection.send([2, 0, 0]), HIDCode.badArgument, "not a whole output report")
        XCTAssertTrue(connection.ready, "a report the connection itself refuses does not cost the controller")
    }

    func testAFailedWriteGivesTheControllerUpAndKeepsItAway() {
        hid.attach(id: 1); connection.start(); connection.activate(1)
        hid.writeResult = { _ in HIDCode.notReady }
        let before = changes
        XCTAssertEqual(connection.send(report(1)), HIDCode.notReady)
        XCTAssertFalse(connection.ready)
        XCTAssertTrue(connection.quarantined(1))
        XCTAssertEqual(changes, before + 1)
        XCTAssertFalse(connection.activate(1), "not taken again until it is replugged")
        hid.writeResult = { _ in HIDCode.success }
        hid.detach(1); hid.attach(id: 1)
        XCTAssertFalse(connection.quarantined(1))
        XCTAssertTrue(connection.activate(1))
    }

    func testInputCarriesTheLinkAndStopsWithTheSubscription() {
        hid.attach(id: 1, link: .bluetooth); connection.start(); connection.activate(1)
        var received: [HIDInputReport] = [], raw: [HIDConnection.RawReport] = []
        let cancel = connection.subscribeInput { received.append($0) }
        let stopObserving = connection.observeRawReports { raw.append($0) }
        loop.advance(by: 2)
        var state = [UInt8](repeating: 0, count: 78); state[0] = 0x31; state[1] = 0x01
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: state))   // the system's side does not say the link
        XCTAssertEqual(received.map(\.transport), [.bluetooth])
        XCTAssertEqual(raw.map(\.transport), [.bluetooth])
        XCTAssertEqual(raw.first?.host, loop.now)
        XCTAssertEqual(raw.first?.report.bytes, state)

        var voice = state; voice[1] = 0x02
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: voice))
        XCTAssertEqual(received.count, 1, "a microphone frame is never input")
        XCTAssertEqual(raw.count, 1)

        cancel()
        XCTAssertEqual(hid.subscribers(1), 0)
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: state))
        XCTAssertEqual(received.count, 1)
        stopObserving()
    }

    func testANewSubscriptionReplacesTheOldOne() {
        hid.attach(id: 1); connection.start(); connection.activate(1)
        var first = 0, second = 0
        _ = connection.subscribeInput { _ in first += 1 }
        _ = connection.subscribeInput { _ in second += 1 }
        XCTAssertEqual(hid.subscribers(1), 1)
        hid.deliver(1, HIDInputReport(bytes: [UInt8](repeating: 0, count: 64)))
        XCTAssertEqual([first, second], [0, 1])
        connection.deactivate()
        XCTAssertEqual(hid.subscribers(1), 0)
    }

    func testTheControllerIsLentToTheSystemOnMovementAtMostOnceAMinute() {
        hid.attach(id: 1); connection.start(); connection.activate(1)
        var lends = 0
        connection.onLend = { lends += 1 }
        loop.advance(by: 30)
        connection.observeInput(moving: true, held: false)
        XCTAssertTrue(hid.isSeized(1), "less than a minute since it was taken")
        loop.advance(by: HIDConnection.lendEvery)
        connection.observeInput(moving: false, held: false)
        XCTAssertFalse(connection.lent, "nothing moved")
        connection.observeInput(moving: true, held: true)
        XCTAssertFalse(connection.lent, "a button is down: the system must not see half a press")
        connection.observeInput(moving: true, held: false)
        XCTAssertTrue(connection.lent)
        XCTAssertFalse(hid.isSeized(1))
        XCTAssertEqual(lends, 1)
        connection.observeInput(moving: false, held: true)
        loop.advance(by: 0.2)
        XCTAssertTrue(connection.lent, "pressed during the lend: stays lent until released")
        connection.observeInput(moving: false, held: false)
        loop.advance(by: HIDConnection.lendFor)
        XCTAssertFalse(connection.lent)
        XCTAssertTrue(hid.isSeized(1), "held again")
        connection.observeInput(moving: true, held: false)
        XCTAssertFalse(connection.lent, "not twice within the minute")
    }

    func testVoiceCoilsStreamOneReportPerTickOnBluetoothOnly() {
        hid.attach(id: 1, link: .bluetooth); connection.start(); connection.activate(1)
        let wave = (0..<1536).map { Float($0 % 32) / 32 }   // three reports' worth: 512 samples each
        var failure: HIDResult?
        XCTAssertTrue(connection.playCoils(left: wave, right: wave) { failure = $0 })
        XCTAssertEqual(hid.writes.count, 1, "the first report goes out at once")
        loop.advance(by: BluetoothReport.coilInterval * 1.5)
        XCTAssertEqual(hid.writes.count, 2)
        loop.advance(by: 1)
        XCTAssertEqual(hid.writes.count, 3, "and nothing after the wave ended")
        for (index, write) in hid.writes.enumerated() {
            XCTAssertEqual(write.bytes.count, 78)
            XCTAssertEqual(Array(write.bytes[2..<10]), [0x91, 4, 0x66, 48, 24, UInt8(index), 0x92, 64], "three reports: the controller waits for 8 samples of each")
            XCTAssertEqual(write.bytes[1], UInt8(index) << 4, "the same sequence as every other write")
            XCTAssertEqual(write.bytes, BluetoothReport.sealed(write.bytes), "sealed")
        }
        XCTAssertNil(failure)

        hid.writeResult = { _ in HIDCode.notReady }
        XCTAssertFalse(connection.playCoils(left: wave, right: wave) { failure = $0 })
        XCTAssertEqual(failure, HIDCode.notReady, "a failed coil write is reported; nothing falls back")
        loop.advance(by: 1)
        XCTAssertEqual(hid.writes.count, 4, "and the stream stopped")
    }

    func testVoiceCoilsAreNotStreamedOverUSB() {
        hid.attach(id: 1); connection.start(); connection.activate(1)
        XCTAssertFalse(connection.playCoils(left: [1, 1], right: [1, 1]) { _ in })
        XCTAssertTrue(hid.writes.isEmpty)
    }

    func testMicrophoneSessionOpensClosesAndRoutesFrames() {
        hid.attach(id: 1, link: .bluetooth); connection.start(); connection.activate(1)
        var frames = 0
        connection.microphonePacket = { _ in frames += 1 }
        _ = connection.subscribeInput { _ in XCTFail("no control input in this test") }
        var voice = [UInt8](repeating: 0, count: 78); voice[0] = 0x31; voice[1] = 0x02
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: voice))
        XCTAssertEqual(frames, 0, "no capture is open")

        XCTAssertEqual(connection.beginCapture(), HIDCode.success)
        XCTAssertTrue(connection.microphoneOpen)
        XCTAssertEqual(hid.writes.count, 2)
        XCTAssertEqual(Array(hid.writes[0].bytes[2..<5]), [0x10, 0xE0, 0x82], "audio configuration first")
        XCTAssertEqual(hid.writes[1].bytes.count, 142)
        XCTAssertEqual([hid.writes[1].bytes[0], hid.writes[1].bytes[4]], [0x32, 0xFF], "then the open request")
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: voice))
        XCTAssertEqual(frames, 1)
        XCTAssertFalse(connection.microphoneQuiet)

        connection.endCapture()
        XCTAssertFalse(connection.microphoneOpen)
        XCTAssertEqual(hid.writes.count, 4)
        XCTAssertEqual(hid.writes[2...].map { $0.bytes[4] }, [0xFE, 0xFE], "closed twice")
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: voice))
        XCTAssertEqual(frames, 1, "a late frame reaches nobody")
        loop.advance(by: HIDConnection.closeRetry)
        XCTAssertEqual(hid.writes.count, 4, "no frame since: nothing to close again")
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: voice))
        loop.advance(by: 0.05)
        XCTAssertEqual(hid.writes.count, 6, "a frame still came: closed again")
        loop.advance(by: HIDConnection.releaseQuiet + 0.1)
        XCTAssertTrue(connection.microphoneQuiet)
        let settled = hid.writes.count
        loop.advance(by: 2)
        XCTAssertEqual(hid.writes.count, settled, "quiet: no more close requests")
    }

    /// Windows shares every controller: 2026-12-23, nobody could record over Bluetooth there because the open stopped here.
    func testTheMicrophoneOpensWhereTheControllerCannotBeSeized() {
        hid.exclusiveResult = { _, _ in HIDCode.unsupported }
        hid.attach(id: 1, link: .bluetooth); connection.start(); connection.activate(1)
        XCTAssertEqual(connection.beginCapture(), HIDCode.unsupported, "a Mac seizes: not getting it is a failure there")
        XCTAssertFalse(connection.microphoneOpen)
        connection.stop()
        connection = HIDConnection(system: HIDSystem(hid, shared: true)); connection.tasks = ConnectionTasks(.on(loop, clock: loop))
        connection.start(); connection.activate(1)
        XCTAssertEqual(connection.beginCapture(), HIDCode.success)
        XCTAssertTrue(connection.microphoneOpen)
    }

    func testGivingUpWhileTheMicrophoneStillSendsKeepsTheSeizeUntilItIsQuiet() {
        hid.attach(id: 1, link: .bluetooth); connection.start(); connection.activate(1)
        _ = connection.subscribeInput { _ in }
        XCTAssertEqual(connection.beginCapture(), HIDCode.success)
        var voice = [UInt8](repeating: 0, count: 78); voice[0] = 0x31; voice[1] = 0x02
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: voice))
        connection.deactivate()
        XCTAssertTrue(connection.holdsSeize, "microphone frames would reach the system as buttons")
        loop.advance(by: HIDConnection.releaseQuiet + 0.1)
        XCTAssertFalse(connection.holdsSeize)
        XCTAssertFalse(hid.isSeized(1))
    }

    func testWriteTimingsGoToWhoeverAsks() {
        hid.attach(id: 1); connection.start(); connection.activate(1)
        var timed: [Bool] = []
        HIDConnection.writeTimed = { seconds, ok in XCTAssertGreaterThanOrEqual(seconds, 0); timed.append(ok) }
        defer { HIDConnection.writeTimed = nil }
        _ = connection.send(report(1))
        hid.writeResult = { _ in HIDCode.notReady }
        _ = connection.send(report(2))
        XCTAssertEqual(timed, [true, false])
    }
}
