import DSBase
import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class AppLoggingTests:XCTestCase {
    func testExactWholeLineFilterDropsSecretsAndOversizedSuffixes() {
        let safe=AppOutputFilter.whitelist.keys.sorted()[0]
        for width in [1,7,4096] {
            var filter=AppOutputFilter(),result:[AppLogEvent]=[]
            let raw=Data(("PRIVATE\n"+String(repeating:"x",count:5000)+safe+"\n"+safe+"\r\n").utf8)
            for offset in stride(from:0,to:raw.count,by:width) {
                result += filter.consume(raw.subdata(in:offset..<min(offset+width,raw.count)))
            }
            XCTAssertEqual(result,[AppOutputFilter.whitelist[safe]!])
            XCTAssertTrue(filter.consume(Data([0xff,10])).isEmpty)
            XCTAssertTrue(filter.consume(Data(safe.utf8)).isEmpty,"no newline must not be persisted")
        }
    }
    func testRotationHasHardFileAndByteBoundsAndPausesOnFailure()throws {
        let root=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:root)}
        let store=try AppLogStore(root:root,limit:128,copies:3)
        for _ in 0..<100 {store.append(.started)}
        let files=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
        XCTAssertEqual(files.count,3)
        for file in files {XCTAssertLessThanOrEqual(try Data(contentsOf:file).count,128)}
        XCTAssertFalse(store.paused)
        for fault in ["write","move","remove"] {
            let directory=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:directory)}
            let error=NSError(domain:NSPOSIXErrorDomain,code:Int(ENOSPC))
            let io=AppLogIO(move:{a,b in if fault=="move" {throw error};try FileManager.default.moveItem(at:a,to:b)},
                remove:{a in if fault=="remove" {throw error};try FileManager.default.removeItem(at:a)},
                write:{handle,data in
                    if fault=="write" {try handle.write(contentsOf:data.prefix(1));throw error}
                    try handle.write(contentsOf:data)
                })
            let failing=try AppLogStore(root:directory,limit:64,copies:2,io:io)
            for _ in 0..<100 {failing.append(.started)}
            XCTAssertTrue(failing.paused,fault)
            let before=try snapshot(directory)
            for _ in 0..<10 {failing.append(.stopped)}
            XCTAssertEqual(try snapshot(directory),before,"paused writer must not append")
            XCTAssertTrue(before.values.allSatisfy{$0.count<=64})
        }
    }
    private func snapshot(_ root:URL)throws->[String:Data] {
        try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
            .reduce(into:[:]) {$0[$1.lastPathComponent]=try Data(contentsOf:$1)}
    }
    func testRuntimeLineCarriesAWallClockStamp() {
        let date=Date(timeIntervalSince1970:1_765_084_921.25)
        let line=AppLogRecorder.line(.rhythmStuck,at:date)
        XCTAssertTrue(line.hasSuffix(" link_rhythm_stuck"),line)
        XCTAssertEqual(line.count,"2026-12-07 13:22:01.250+0800 link_rhythm_stuck".count,line)
        XCTAssertTrue(line.contains(".250"),line)
    }
    /// Design 15: the key log is off by default and records only while switched on.
    func testKeyLogRecordsOnlyWhileSwitchedOn() {
        let log=KeyLog()
        log.record("按下 R1");XCTAssertTrue(log.recent.isEmpty)
        log.enabled=true;log.record("按下 R1");XCTAssertEqual(log.recent.count,1)
        log.enabled=false;log.record("松开 R1");XCTAssertEqual(log.recent.count,1)
    }
}
