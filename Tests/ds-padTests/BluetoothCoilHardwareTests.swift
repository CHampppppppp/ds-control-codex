import Foundation
import IOKit
import XCTest
@testable import ds_pad

final class BluetoothCoilHardwareTests: XCTestCase {
    func testPhysicalCoilsWithAccelerometer() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSCTRL_TEST_PHYSICAL_COILS"] == "1")
        let link=HIDConnection(system:.live()); link.start(); defer { link.stop() }
        RunLoop.current.run(until:Date().addingTimeInterval(0.3))
        let id=try XCTUnwrap(link.devices.count == 1 ? link.devices.first:nil)
        XCTAssertTrue(link.activate(id)); guard link.transport == .bluetooth else { return XCTFail("Bluetooth required") }
        var readings=[[Double]]()
        let cancel=link.subscribeInput { report in
            guard report.reportID == 0x31,BluetoothReport.validInput(report.bytes),report.bytes[1] & 2 == 0 else { return }
            readings.append([23,25,27].map { offset in
                Double(Int16(bitPattern:UInt16(report.bytes[offset]) | UInt16(report.bytes[offset+1])<<8))
            })
        }; defer { cancel() }
        func energy() throws -> Double {
            readings.removeAll(); RunLoop.current.run(until:Date().addingTimeInterval(0.55))
            guard readings.count >= 10 else { throw XCTSkip("Insufficient IMU samples") }
            let delta=zip(readings,readings.dropFirst()).reduce(0.0) { sum,pair in
                sum + zip(pair.0,pair.1).reduce(0.0) { $0 + pow($1.0-$1.1,2) }
            }
            return sqrt(delta / Double(readings.count-1))
        }
        let tone=(0..<28800).map { Float(0.5*sin(2 * Double.pi * 83 * Double($0)/48000)) }
        let quiet=[Float](repeating:0,count:tone.count)
        for left in [true,false] {
            RunLoop.current.run(until:Date().addingTimeInterval(1.25)); let baseline=try energy()
            XCTAssertTrue(link.playCoils(left:left ? tone:quiet,right:left ? quiet:tone) { XCTFail("Coil write failed: \($0)") })
            let driven=try energy(); link.stopCoils()
            print("Coil IMU \(left ? "L":"R") baseline=\(baseline) driven=\(driven)")
            XCTAssertGreaterThan(driven,baseline*2,"Place controller motionless on a stable surface")
        }
    }
}
