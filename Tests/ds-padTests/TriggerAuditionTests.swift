import XCTest
import Foundation
import IOKit
import IOKit.hid
@testable import ds_pad

/// Only the external HID boundary is replaced; sessions consume real USB report bytes.
private final class AuditionDevice {
    var writes: [[UInt8]] = []
    var failures: Set<Int> = []
    var input: ((HIDInputReport) -> Void)?
    var matched: ((HIDEndpoint) -> Void)?, removed: ((UInt64) -> Void)?
    var available: [HIDEndpoint] = []
    var starts=0, scans=0, stops=0, cancels=0
    var openResult: IOReturn=kIOReturnSuccess
    func endpoint(id:UInt64=1, transport:String="USB", subscribable:Bool=true) -> HIDEndpoint {
        let endpoint=HIDEndpoint(id:id,vendor:0x054c,product:0x0ce6,transport:transport,usagePage:1,usage:5) { bytes in
            self.writes.append(bytes)
            return self.failures.contains(self.writes.count) ? kIOReturnError:kIOReturnSuccess
        }
        if subscribable {
            endpoint.subscribeInput = { receive in self.input=receive; return { self.cancels += 1 } }
        }
        return endpoint
    }
    var system: HIDSystem {
        .init(start:{ matched,removed in
            self.starts += 1; self.matched=matched; self.removed=removed; return self.openResult
        },scan:{ self.scans += 1; return self.available },stop:{ self.stops += 1 })
    }
    func send(hat:UInt8=8, shoulders:UInt8=0, circle:Bool=false, includesID:Bool=true) {
        var bytes=[UInt8](repeating:0,count:64); bytes[0]=1
        bytes[8]=hat | (circle ? 0x20:0); bytes[9]=shoulders
        input?(.init(bytes:includesID ? bytes:Array(bytes.dropFirst())))
    }
}

final class TriggerAuditionTests: XCTestCase {
    private func options(_ extra:[String]=[]) throws -> TriggerAuditionOptions {
        try TriggerAuditionOptions(arguments:["--trigger-audition"]+extra)
    }
    private func session(_ device:AuditionDevice, _ extra:[String]=[],
                         notice:@escaping(String)->Void = {_ in}, ended:@escaping(Int32)->Void = {_ in}) throws -> TriggerAuditionSession {
        try TriggerAuditionSession(options:options(extra),system:device.system,notice:notice,ended:ended)
    }
    private func report(_ name:String?=nil, left:Bool=false) throws -> [UInt8] {
        var bytes=[UInt8](repeating:0,count:63); bytes[0]=2; bytes[1]=12
        if let name { bytes.replaceSubrange(left ? 22...32:11...21,
                                           with:try XCTUnwrap(HapticPresets.builtIn.preset(named:name).triggerBytes())) }
        return bytes
    }

    func testOptionsDefaultsStrictParsingAndListHasNoDeviceIO() throws {
        let defaults=try options()
        XCTAssertEqual(defaults.preset,"audition-soft-resistance"); XCTAssertEqual(defaults.side,.right)
        XCTAssertEqual(try options(["--side","l2"]).side,.left)
        let device=AuditionDevice(); var messages:[String]=[]
        XCTAssertEqual(TriggerAuditionCLI.run(arguments:["--trigger-audition","--list"],system:device.system,notice:{ messages.append($0) }),0)
        XCTAssertEqual(device.starts,0); XCTAssertEqual(device.scans,0); XCTAssertTrue(device.writes.isEmpty)
        let text=messages.joined(separator:"\n")
        for name in HapticPresets.builtIn.names {
            let preset=try HapticPresets.builtIn.preset(named:name)
            XCTAssertEqual(text.contains(name),preset.trigger != nil,name)
        }
        XCTAssertTrue(text.contains("手感待人工验证"))
        for invalid in [["--side"],["--side","left"],["--preset"],["--no-desktop"],["--list","--list"],
                        ["--side","l2","--side","r2"],["--trigger-audition"],["unexpected"]] {
            XCTAssertThrowsError(try options(invalid),"\(invalid)")
        }
        for name in ["missing","click"] {
            XCTAssertThrowsError(try session(device,["--preset",name]))
        }
    }

    func testStartAndExitWriteExactReportsAndCleanupIsIdempotent() throws {
        for left in [false,true] {
            let device=AuditionDevice(); device.available=[device.endpoint()]
            var messages:[String]=[], results:[Int32]=[]
            let runtime=try session(device,["--side",left ? "l2":"r2","--preset","audition-bow"],
                                    notice:{ messages.append($0) },ended:{ results.append($0) })
            runtime.start(); runtime.start()
            XCTAssertEqual(device.writes,try [report(),report("audition-bow",left:left)])
            XCTAssertTrue(messages.joined().contains("手感待人工验证"))
            device.send(circle:true)
            XCTAssertEqual(device.writes.last,try report()); XCTAssertEqual(results,[0])
            XCTAssertEqual(device.cancels,1); XCTAssertEqual(device.stops,1); XCTAssertEqual(device.starts,1)
            XCTAssertTrue(messages.joined().contains("关闭报告已写出"))
            runtime.stop(); device.send(hat:2); device.matched?(device.endpoint(id:2)); device.removed?(1)
            XCTAssertEqual(device.writes.count,3); XCTAssertEqual(results,[0])
        }
    }

    func testCycleWrapHeldEdgesSideChangeAndExitPriority() throws {
        let device=AuditionDevice(); device.available=[device.endpoint()]
        let runtime=try session(device,["--preset","confirm-wall"]); runtime.start()
        device.send(hat:6)
        XCTAssertEqual(device.writes.last,try report("audition-machine"))
        let count=device.writes.count
        device.send(hat:6); XCTAssertEqual(device.writes.count,count)
        device.send(); device.send(hat:2,includesID:false)
        XCTAssertEqual(device.writes.last,try report("confirm-wall"))
        device.send(); device.send(shoulders:1)
        XCTAssertEqual(Array(device.writes.suffix(2)),try [report(),report("confirm-wall",left:true)])
        let switched=device.writes.count
        device.send(shoulders:1); XCTAssertEqual(device.writes.count,switched)
        device.send(); device.send(shoulders:3)
        XCTAssertEqual(device.writes.count,switched)
        device.send(); device.send(hat:2,shoulders:2)
        XCTAssertEqual(Array(device.writes.suffix(2)),try [report(),report("damped-wall")])
        device.send(); device.send(hat:2,shoulders:1,circle:true)
        XCTAssertEqual(device.writes.count,switched+3); XCTAssertEqual(device.writes.last,try report())
        runtime.stop()
    }

    func testInputLayoutsDirectionsAndMalformedReports() throws {
        for includesID in [true,false] {
            for hat:UInt8 in [1,2,3,5,6,7] {
                let device=AuditionDevice(); device.available=[device.endpoint()]
                let runtime=try session(device,["--preset","confirm-wall"]); runtime.start()
                device.send(hat:hat,includesID:includesID)
                XCTAssertEqual(device.writes.last,try report(hat < 4 ? "damped-wall":"audition-machine"))
                runtime.stop()
            }
        }
        for invalid in [HIDInputReport(bytes:[]), HIDInputReport(bytes:Array(repeating:0,count:64)),
                        HIDInputReport(result:kIOReturnError,bytes:[])] {
            let device=AuditionDevice(); device.available=[device.endpoint()]; var results:[Int32]=[]
            let runtime=try session(device,ended:{results.append($0)}); runtime.start(); device.input?(invalid)
            XCTAssertEqual(results,[1]); XCTAssertEqual(device.writes.last,try report()); XCTAssertEqual(device.cancels,1)
        }
        let device=AuditionDevice(); device.available=[device.endpoint()]
        let runtime=try session(device); runtime.start()
        device.input?(.init(reportID:2,bytes:[]))
        device.input?(.init(type:.feature,bytes:[]))
        XCTAssertEqual(device.writes.count,2)
        device.send(hat:9); XCTAssertEqual(device.writes.last,try report()); runtime.stop()
    }

    func testDiscoveryTimeoutAmbiguityAndLateCallbacks() throws {
        let device=AuditionDevice(); var results:[Int32]=[]
        let runtime=try session(device,ended:{results.append($0)}); runtime.start()
        device.matched?(device.endpoint(transport:"Bluetooth")); XCTAssertTrue(device.writes.isEmpty)
        device.matched?(device.endpoint()); XCTAssertEqual(device.writes.count,2)
        device.matched?(device.endpoint()); XCTAssertEqual(device.writes.count,2)
        runtime.timeout(); XCTAssertTrue(results.isEmpty)
        device.matched?(device.endpoint(id:2)); XCTAssertEqual(results,[1]); XCTAssertEqual(device.writes.last,try report())
        device.send(hat:2); XCTAssertEqual(device.writes.count,3)
        let empty=AuditionDevice(); var emptyResult:[Int32]=[], messages:[String]=[]
        let waiting=try session(empty,notice:{messages.append($0)},ended:{emptyResult.append($0)})
        waiting.start(); waiting.timeout(); waiting.stop()
        XCTAssertEqual(emptyResult,[1]); XCTAssertTrue(empty.writes.isEmpty); XCTAssertEqual(empty.stops,1)
        XCTAssertTrue(messages.joined().contains("未应用"))
        let many=AuditionDevice(); many.available=[many.endpoint(),many.endpoint(id:2)]
        var manyResult:[Int32]=[]
        let ambiguous=try session(many,ended:{manyResult.append($0)}); ambiguous.start()
        XCTAssertEqual(manyResult,[1]); XCTAssertTrue(many.writes.isEmpty)
    }

    func testFaultsCleanupResultAndNoPlaybackAfterFailure() throws {
        for failures:Set<Int> in [[1],[2],[3],[2,3],[3,4]] {
            let device=AuditionDevice(); device.failures=failures; device.available=[device.endpoint()]
            var results:[Int32]=[], messages:[String]=[]
            let runtime=try session(device,notice:{messages.append($0)},ended:{results.append($0)})
            runtime.start()
            if results.isEmpty { device.send(shoulders:1) }
            XCTAssertEqual(results,[1]); XCTAssertEqual(device.writes.last,try report())
            let count=device.writes.count; device.send(hat:2); runtime.stop()
            XCTAssertEqual(device.writes.count,count); XCTAssertEqual(device.stops,1)
            if failures.contains(count) { XCTAssertTrue(messages.joined().contains("清理失败（")) }
            else { XCTAssertTrue(messages.joined().contains("关闭报告已写出")) }
        }
        let device=AuditionDevice(); device.available=[device.endpoint()]; var result:[Int32]=[]
        let runtime=try session(device,ended:{result.append($0)}); runtime.start(); device.removed?(1)
        XCTAssertEqual(result,[1]); XCTAssertEqual(device.writes.last,try report()); XCTAssertEqual(device.cancels,1)
        for missingSubscription in [true,false] {
            let bad=AuditionDevice(); bad.available=[bad.endpoint(subscribable:!missingSubscription)]
            if !missingSubscription { bad.openResult=kIOReturnError }
            var exits:[Int32]=[]
            let failed=try session(bad,ended:{exits.append($0)}); failed.start()
            XCTAssertEqual(exits,[1]); XCTAssertEqual(bad.stops,1); XCTAssertTrue(bad.writes.isEmpty)
        }
    }

    func testExternalStopUsesSameCleanupAndReportsCleanupFailure() throws {
        for failure in [false,true] {
            let device=AuditionDevice(); device.available=[device.endpoint()]
            if failure { device.failures=[3] }
            var exits:[Int32]=[], messages:[String]=[]
            let runtime=try session(device,notice:{messages.append($0)},ended:{exits.append($0)})
            runtime.start(); runtime.stop(); runtime.stop()
            XCTAssertEqual(exits,[failure ? 1:0]); XCTAssertEqual(device.writes.last,try report())
            XCTAssertTrue(messages.joined().contains(failure ? "清理失败（":"关闭报告已写出"))
        }
    }

    func testRealCLIListAndInvalidOptionsNeverStartOfficeMode() throws {
        let bundle=URL(fileURLWithPath:Bundle(for:Self.self).bundlePath).resolvingSymlinksInPath()
        let executable=bundle.deletingLastPathComponent().appendingPathComponent("ds-pad").resolvingSymlinksInPath()
        // test-slim: one launch of the real binary, with an option it refuses (`--list` is checked in-process above).
        for extra in [["--no-desktop"]] {
            let process=Process(), output=Pipe()
            process.executableURL=executable; process.arguments=["--trigger-audition"]+extra
            process.standardOutput=output; process.standardError=output
            try process.run(); process.waitUntilExit()
            let text=String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            XCTAssertEqual(process.terminationStatus,extra == ["--list"] ? 0:64)
            XCTAssertFalse(text.contains("豆包")); XCTAssertFalse(text.contains("配置："))
            if extra == ["--list"] { XCTAssertTrue(text.contains("audition-bow")) }
        }
    }
}
