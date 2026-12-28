import XCTest
import PAL
import VoiceCoil
@testable import DSProtocol

/// XP-107: the Bluetooth report and its checksum, without zlib. The expected checksums were computed with zlib
/// (`zlib.crc32` in Python) over the same bytes, so they say "the same function as before", not "what this code gives".
final class BluetoothReportTests: XCTestCase {
    func testChecksumIsZlibsCRC32() {
        XCTAssertEqual(CRC32.checksum(Array("123456789".utf8)), 0xCBF4_3926)   // the standard check value
        XCTAssertEqual(CRC32.checksum([UInt8]()), 0)
        XCTAssertEqual(CRC32.checksum((0...255).map { UInt8($0) }), 0x2905_8C73)
        XCTAssertEqual(CRC32.checksum([UInt8](repeating: 0, count: 74)), 0x95E7_48EF)
        XCTAssertEqual(CRC32.checksum([UInt8](repeating: 0xFF, count: 32)), 0xFF6C_AB0B)
    }

    func testChecksumContinuesAcrossPieces() {
        let bytes = (0..<200).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
        for cut in [0, 1, 73, 199, 200] {
            XCTAssertEqual(CRC32.checksum(bytes[cut...], continuing: CRC32.checksum(bytes[..<cut])), CRC32.checksum(bytes), "cut at \(cut)")
        }
    }

    func testOutputReportIsFramedAndSealed() throws {
        let report: [UInt8] = [2] + (1..<63).map { UInt8(truncatingIfNeeded: $0 * 7 + 3) }
        let packet = try XCTUnwrap(BluetoothReport.output(report, sequence: 5))
        XCTAssertEqual(packet.count, 78)
        XCTAssertEqual(Array(packet[0..<3]), [0x31, 0x50, 0x10])
        XCTAssertEqual(Array(packet[3..<65]), Array(report.dropFirst()))
        XCTAssertEqual(Array(packet[65..<74]), [UInt8](repeating: 0, count: 9))
        XCTAssertEqual(Array(packet[74...]), [178, 200, 232, 9])   // zlib: 0x09E8C8B2 over 0xa2 and the first 74 bytes
        XCTAssertNil(BluetoothReport.output(Array(report.dropLast()), sequence: 0), "62 bytes is not an output report")
        XCTAssertNil(BluetoothReport.output([1] + report.dropFirst(), sequence: 0), "report id 1 is not an output report")
    }

    func testSealedAudioPacketsCarryZlibsChecksum() {
        var configuration = BluetoothReport.audioConfiguration()
        configuration[1] = 3 << 4
        XCTAssertEqual(Array(BluetoothReport.sealed(configuration)[74...]), bytes(0x2EA8_51EC))
        let open = BluetoothReport.microphone(open: true, counter: 9)
        XCTAssertEqual(open.count, 142)
        XCTAssertEqual(Array(BluetoothReport.sealed(open)[138...]), bytes(0xBE5E_D7DB))
    }

    func testInputIsCheckedByIdLengthAndChecksum() {
        var packet = [UInt8](repeating: 0, count: 78)
        packet[0] = 0x31; packet[1] = 0x01
        for index in 2..<65 { packet[index] = UInt8(truncatingIfNeeded: index * 13 + 1) }
        packet.replaceSubrange(74..., with: bytes(0xEACF_3842))   // zlib over 0xa1 and the first 74 bytes
        XCTAssertTrue(BluetoothReport.validInput(packet))
        var flipped = packet; flipped[35] ^= 1
        XCTAssertFalse(BluetoothReport.validInput(flipped), "one bit of the state changed")
        var other = packet; other[0] = 0x01
        XCTAssertFalse(BluetoothReport.validInput(other), "78 bytes under another report id")
        XCTAssertFalse(BluetoothReport.validInput(Array(packet.prefix(30))))
        XCTAssertFalse(BluetoothReport.validInput(packet + [0]))
    }

    func testCoilPCMAveragesSixteenSamplesToOneSignedByte() {
        let left = [Float](repeating: 1, count: 16) + [Float](repeating: -0.5, count: 16) + [Float](repeating: 0.25, count: 8)
        let right = [Float](repeating: -2, count: 16) + [Float](repeating: 0, count: 16) + [Float](repeating: 1, count: 8)
        // BT-CLICK: each sample passes `softClip` (tanh) before the mean, as over USB.
        XCTAssertEqual(BluetoothReport.coilPCM(left: left, right: right),
                       [97, UInt8(bitPattern: -122), UInt8(bitPattern: -59), 0, 16, 48])
        XCTAssertEqual(BluetoothReport.coilPCM(left: [], right: []), [])
        XCTAssertEqual(BluetoothReport.coilPCM(left: [1], right: []), [], "the two sides must be as long as each other")
    }

    func testComposerGivesTheCoilsEveryTickAndTheSpeakerEveryOther() throws {
        var composer = BluetoothComposer()
        let voice = [UInt8](repeating: 0xAB, count: 2 * BluetoothComposer.speakerFrame)
        XCTAssertNil(composer.next(speaker: nil), "nothing to send")
        let spoken = try XCTUnwrap(composer.next(speaker: voice))
        XCTAssertEqual(Array(spoken[0..<10]), [0x31, 0, 0x91, 4, 0x66, 48, 48, 0, 0xD3, 31])
        XCTAssertEqual(Array(spoken[10..<72]), voice)
        XCTAssertFalse(composer.speakerTurn, "a speaker report leaves the next tick free")
        XCTAssertNil(composer.next(speaker: voice))
        XCTAssertTrue(composer.speakerTurn)

        composer.play(coil: (0..<100).map { UInt8($0) })
        composer.microphone = true
        let first = try XCTUnwrap(composer.next(speaker: voice))
        XCTAssertEqual(Array(first[0..<10]), [0x31, 0, 0x91, 4, 0x67, 48, 16, 2, 0x92, 64], "the speaker's report advanced the counter by two")
        XCTAssertEqual(Array(first[10..<74]), (0..<64).map { UInt8($0) })
        let second = try XCTUnwrap(composer.next(speaker: voice))
        XCTAssertEqual(second[7], 3)
        XCTAssertEqual(Array(second[10..<74]), (64..<100).map { UInt8($0) } + [UInt8](repeating: 0, count: 28), "the last piece is filled with silence")
        XCTAssertFalse(composer.coiling)
        XCTAssertEqual(composer.takeCounter(), 4)
        XCTAssertEqual(try XCTUnwrap(composer.next(speaker: voice))[7], 5)
        composer.reset()
        XCTAssertFalse(composer.microphone)
        XCTAssertEqual(composer.takeCounter(), 0)
    }

    func testLinksAndEligibility() {
        XCTAssertEqual(HIDEndpoint(id: 1, vendor: 0x054C, product: 0x0CE6, transport: "Bluetooth", usagePage: 1, usage: 5) { _ in 0 }.link, .bluetooth)
        XCTAssertFalse(ControllerTransport.usb.viaPlugin)
        XCTAssertTrue(ControllerTransport.bluetooth.viaPlugin)
        XCTAssertTrue(ControllerTransport.remote.viaPlugin)
        func eligible(vendor: Int = 0x054C, product: Int = 0x0CE6, transport: String = "USB", page: Int = 1, usage: Int = 5) -> Bool {
            HIDEndpoint(id: 1, vendor: vendor, product: product, transport: transport, usagePage: page, usage: usage) { _ in 0 }.eligible
        }
        XCTAssertTrue(eligible())
        XCTAssertTrue(eligible(product: 0x0DF2), "DualSense Edge")
        XCTAssertFalse(eligible(vendor: 0x045E))
        XCTAssertFalse(eligible(product: 0x09CC), "DualShock 4")
        XCTAssertFalse(eligible(transport: "Audio"))
        XCTAssertFalse(eligible(page: 0x0C), "the consumer-control interface of the same device")
        XCTAssertFalse(eligible(usage: 4))
    }

    private func bytes(_ checksum: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: checksum >> ($0 * 8)) } }
}
