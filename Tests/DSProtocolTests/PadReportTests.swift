import XCTest
import PAL
import PALTesting
import VoiceCoil
@testable import DSProtocol

/// XP-107: which input report is which, on the recorded controller reports VoiceCoil's tests use, and the fake
/// controller system (`FakeHID`) carrying them.
final class PadReportTests: XCTestCase {
    /// Tests/VoiceCoilTests/Fixtures/input-resting.hex: a controller lying on the desk for a second, USB.
    private func recorded() throws -> [[UInt8]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VoiceCoilTests/Fixtures/input-resting.hex")
        return try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map { line in
            stride(from: 0, to: line.utf8.count - 1, by: 2).map { offset in
                let start = line.index(line.startIndex, offsetBy: offset)
                return UInt8(line[start..<line.index(start, offsetBy: 2)], radix: 16)!
            }
        }
    }

    /// The Bluetooth report a controller would send for a USB state block: 0x31, control frame, the block, checksum.
    private func overBluetooth(_ usb: [UInt8], header: UInt8 = 0x01) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: 78)
        packet[0] = 0x31; packet[1] = header
        packet.replaceSubrange(2..<65, with: usb[1..<64])
        let checksum = CRC32.checksum(packet[..<74], continuing: CRC32.checksum([0xa1]))
        for index in 0..<4 { packet[74 + index] = UInt8(truncatingIfNeeded: checksum >> (index * 8)) }
        return packet
    }

    func testRecordedReportsDecodeTheSameOverBothLinks() throws {
        let reports = try recorded()
        XCTAssertGreaterThan(reports.count, 100)
        for usb in reports {
            XCTAssertEqual(usb.count, 64)
            let direct = try XCTUnwrap(PadReport.state(HIDInputReport(bytes: usb)))
            XCTAssertEqual(direct, usb)
            // macOS hands some reports over without their id.
            XCTAssertEqual(PadReport.usbState(reportID: 1, bytes: Array(usb.dropFirst())), usb)
            let wireless = try XCTUnwrap(PadReport.state(HIDInputReport(reportID: 0x31, bytes: overBluetooth(usb), transport: .bluetooth)))
            XCTAssertEqual(wireless, usb)
            let a = try XCTUnwrap(InputReport.parse(direct)), b = try XCTUnwrap(InputReport.parse(wireless))
            XCTAssertEqual(a.buttons, b.buttons)
            XCTAssertEqual([a.leftX, a.leftY, a.rightX, a.rightY, a.l2, a.r2], [b.leftX, b.leftY, b.rightX, b.rightY, b.l2, b.r2])
        }
    }

    func testTheReportIdDecidesNotTheLength() throws {
        let usb = try XCTUnwrap(try recorded().first)
        // Windows pads Bluetooth's short report 0x01 to the full 78 bytes: never a state block, whatever it holds.
        var padded = [UInt8](repeating: 0, count: 78)
        padded.replaceSubrange(0..<10, with: [0x01, 128, 128, 128, 128, 8, 0, 0, 0, 0])
        let short = HIDInputReport(reportID: 1, bytes: padded, transport: .bluetooth)
        XCTAssertNil(PadReport.state(short))
        XCTAssertTrue(PadReport.isShortBluetooth(short))
        // The same 78 bytes of a real 0x31 report, delivered under report id 1, are not one either.
        XCTAssertNil(PadReport.state(HIDInputReport(reportID: 1, bytes: overBluetooth(usb), transport: .bluetooth)))
        // A USB report is never the short Bluetooth one; a full Bluetooth report is not short.
        XCTAssertFalse(PadReport.isShortBluetooth(HIDInputReport(bytes: usb)))
        XCTAssertFalse(PadReport.isShortBluetooth(HIDInputReport(reportID: 0x31, bytes: overBluetooth(usb), transport: .bluetooth)))
        // USB: 78 bytes under id 1 is not the 64-byte report; another id is not state.
        XCTAssertNil(PadReport.usbState(reportID: 1, bytes: padded))
        XCTAssertNil(PadReport.usbState(reportID: 0x31, bytes: usb))
        // Bluetooth: a microphone frame (header bit 1) and a frame of another kind are not control state.
        XCTAssertNil(PadReport.bluetoothState(reportID: 0x31, bytes: overBluetooth(usb, header: 0x03)))
        XCTAssertNil(PadReport.bluetoothState(reportID: 0x31, bytes: overBluetooth(usb, header: 0x00)))
        var damaged = overBluetooth(usb); damaged[20] ^= 0x40
        XCTAssertNil(PadReport.bluetoothState(reportID: 0x31, bytes: damaged), "the checksum no longer fits")
    }

    // MARK: the fake controller system

    func testLoopBackReturnsEveryReportInOrder() throws {
        let hid = FakeHID()
        hid.loopsBack = true
        var arrived: [UInt64] = [], gone: [UInt64] = []
        XCTAssertEqual(hid.start(matched: { arrived.append($0.id) }, removed: { gone.append($0) }), HIDCode.success)
        let endpoint = hid.attach(id: 7, link: .bluetooth)
        XCTAssertEqual(arrived, [7])
        XCTAssertTrue(endpoint.eligible)
        var received: [[UInt8]] = []
        let cancel = try XCTUnwrap(endpoint.subscribeInput)({ received.append($0.bytes) })
        let sent: [[UInt8]] = try (0..<500).map { index in
            var report = [UInt8](repeating: 0, count: 63)
            report[0] = 2; report[45] = UInt8(truncatingIfNeeded: index); report[46] = UInt8(truncatingIfNeeded: index >> 8)
            return try XCTUnwrap(BluetoothReport.output(report, sequence: UInt8(index % 16)))
        }
        for packet in sent { XCTAssertEqual(endpoint.write(packet), HIDCode.success) }
        XCTAssertEqual(received, sent, "N written, N read, in the order written")
        XCTAssertEqual(hid.writes.map(\.bytes), sent)
        cancel()
        XCTAssertEqual(hid.subscribers(7), 0)
        XCTAssertEqual(endpoint.write(sent[0]), HIDCode.success)
        XCTAssertEqual(received.count, 500, "nothing after the cancel")
        hid.detach(7)
        XCTAssertEqual(gone, [7])
        XCTAssertEqual(endpoint.write(sent[0]), HIDCode.notReady, "a write to a device that left fails")
        XCTAssertTrue(hid.scan().isEmpty)
    }

    func testMicrophoneReportsLeaveTheInputStreamOnlyWhileSomeoneTakesThem() throws {
        let hid = FakeHID()
        hid.isMicrophone = BluetoothReport.isMicrophone
        let endpoint = hid.attach(id: 1, link: .bluetooth)
        var input = 0, audio = 0
        _ = try XCTUnwrap(endpoint.subscribeInput)({ _ in input += 1 })
        var frame = [UInt8](repeating: 0, count: 78); frame[0] = 0x31; frame[1] = 0x02
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: frame, transport: .bluetooth))
        XCTAssertEqual([input, audio], [1, 0], "no microphone receiver: it comes with the rest, as on macOS")
        endpoint.microphoneReports?({ _ in audio += 1 })
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: frame, transport: .bluetooth))
        frame[1] = 0x01
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: frame, transport: .bluetooth))
        XCTAssertEqual([input, audio], [2, 1])
        endpoint.microphoneReports?(nil)
        frame[1] = 0x02
        hid.deliver(1, HIDInputReport(reportID: 0x31, bytes: frame, transport: .bluetooth))
        XCTAssertEqual([input, audio], [3, 1])
    }

    func testTwoSystemsAsOneAndWhatAFailedStartLeaves() {
        let here = FakeHID(), there = FakeHID()
        here.attach(id: 1); there.attach(id: 2, link: .remote)
        let both = HIDSystem.combined(HIDSystem(here), HIDSystem(there))
        var arrived: [UInt64] = []
        XCTAssertEqual(both.start({ arrived.append($0.id) }, { _ in }), HIDCode.success)
        XCTAssertEqual(both.scan().map(\.id), [1, 2])
        XCTAssertEqual(both.scan().map(\.link), [.usb, .remote])
        there.attach(id: 3, link: .remote); here.attach(id: 4, link: .bluetooth)
        XCTAssertEqual(arrived, [3, 4])
        both.stop()
        XCTAssertFalse(here.started); XCTAssertFalse(there.started)
        here.attach(id: 5)
        XCTAssertEqual(arrived, [3, 4], "nothing is reported after stop")

        let broken = FakeHID(); broken.startResult = HIDCode.notReady
        XCTAssertEqual(HIDSystem(broken).start({ _ in XCTFail("not started") }, { _ in }), HIDCode.notReady)
        broken.attach(id: 9)
        XCTAssertFalse(broken.started)
    }

    func testSeizeFeatureReportsAndWriteFailures() {
        let hid = FakeHID()
        let endpoint = hid.attach(id: 1, link: .bluetooth)
        XCTAssertEqual(endpoint.exclusive(true), HIDCode.success); XCTAssertTrue(hid.isSeized(1))
        hid.exclusiveResult = { _, _ in HIDCode.unsupported }
        XCTAssertEqual(endpoint.exclusive(false), HIDCode.unsupported); XCTAssertTrue(hid.isSeized(1), "a refused release changes nothing")
        hid.features[1] = [0x05: [0x05, 1, 2, 3]]
        XCTAssertEqual(endpoint.readFeature?(0x05, 41), [0x05, 1, 2, 3])
        XCTAssertEqual(endpoint.readFeature?(0x05, 2), [0x05, 1])
        XCTAssertNil(endpoint.readFeature?(0x09, 20))
        hid.writeResult = { $0.bytes.first == 2 ? HIDCode.success : HIDCode.badArgument }
        XCTAssertEqual(endpoint.write([2, 0]), HIDCode.success)
        XCTAssertEqual(endpoint.write([9, 0]), HIDCode.badArgument)
        XCTAssertEqual(hid.writes.count, 2, "a refused write is kept too")
        XCTAssertEqual(HIDEndpoint(id: 2, vendor: 0, product: 0, transport: "USB", usagePage: 1, usage: 5) { _ in 0 }.exclusive(true),
                       HIDCode.unsupported, "an endpoint that was given no seize refuses it")
    }
}
