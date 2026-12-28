import XCTest
import Foundation
import Darwin
@testable import ds_pad

final class AppLoggingTests:XCTestCase {
    func testUnsafeLogPathsAreRejectedAndOversizedOldLogsRemoved()throws {
        let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
        let outside=root.appendingPathComponent("private")
        try Data("private".utf8).write(to:outside)
        let path=root.appendingPathComponent("runtime.log")
        try FileManager.default.createSymbolicLink(at:path,withDestinationURL:outside)
        XCTAssertThrowsError(try AppLogStore(root:root))
        XCTAssertEqual(try Data(contentsOf:outside),Data("private".utf8))
        try FileManager.default.removeItem(at:path)
        try Data(repeating:1,count:200).write(to:path)
        let store=try AppLogStore(root:root,limit:64);store.append(.started)
        XCTAssertLessThanOrEqual(try Data(contentsOf:path).count,64)
        XCTAssertThrowsError(try AppLogStore(root:root,limit:0))
    }
    private func snapshot(_ root:URL)throws->[String:Data] {
        try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
            .reduce(into:[:]) {$0[$1.lastPathComponent]=try Data(contentsOf:$1)}
    }
    func testCaptureChild()throws {
        guard let path=ProcessInfo.processInfo.environment["APP_CAPTURE_CHILD"] else {return}
        let mode=ProcessInfo.processInfo.environment["APP_CAPTURE_MODE"] ?? "normal"
        let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0)
        var first=true
        let io=AppLogIO(write:{handle,data in
            if mode=="failure" {throw NSError(domain:NSPOSIXErrorDomain,code:Int(ENOSPC))}
            if mode=="slow",first {first=false;entered.signal();_=release.wait(timeout:.now()+5)}
            try handle.write(contentsOf:data)
        })
        let capture=try AppOutputCapture(root:URL(fileURLWithPath:path),limit:1024,copies:5,io:io)
        if mode=="slow" {
            XCTAssertEqual(entered.wait(timeout:.now()+5),.success)
            for _ in 0..<10000 {capture.record(.started)}
            XCTAssertEqual(capture.status,L10n.t("app.appMenu.logDropped.status"))
            let gate=AppExitGate();var quit=false
            gate.request {quit=true};XCTAssertTrue(quit,"exit request must not wait for the blocked disk")
            release.signal()
        }
        let secret="PRIVATE_DICTATION_AND_KEYS_口令"
        let inputs=[secret,"  [dry-run] Fn 按下", "  [dry-run] mouse 1 down",
            "  [dry-run] keyboard计划 5 对down/up；未发送",
            "● 开始听写(双击并按住语音快捷键)  前台 App: \(secret)",
            "配置 /Users/\(secret)/参数.json：未知字段 \(secret)","Agent \(secret) #4: error（接收）"]
        for line in inputs {
            print(line);FileHandle.standardError.write(Data((line+"\n").utf8))
        }
        let safe=AppOutputFilter.whitelist.keys.sorted()[0]
        let raw=Data((String(repeating:secret,count:10000)+safe+"\n").utf8)
        FileHandle.standardError.write(raw)
        let line=Data((safe+"\n").utf8)
        for byte in line {FileHandle.standardOutput.write(Data([byte]))}
        FileHandle.standardError.write(Data([0xff,10]))
        print("○ 结束听写；语音快捷键释放流程已启动")
        FileHandle.standardOutput.write(Data(secret.utf8)) // EOF fragment is not a log line.
        let stopped=expectation(description:"captured output drained")
        capture.stop {stopped.fulfill()}
        wait(for:[stopped],timeout:10)
        if mode=="failure" {XCTAssertEqual(capture.status,L10n.t("app.appMode.logTakeover.status"))}
    }
    func testSlowDiskAndFailedWriterStillDrainActualOutputAndPermitExit()throws {
        for mode in ["slow","failure"] {
            let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
            let child=AppTestDirectory.process("ds_padTests.AppLoggingTests/testCaptureChild",
                environment:["APP_CAPTURE_CHILD":root.path,"APP_CAPTURE_MODE":mode])
            try child.run();child.waitUntilExit();XCTAssertEqual(child.terminationStatus,0,mode)
            let files=try snapshot(root)
            XCTAssertLessThanOrEqual(files.count,5);XCTAssertTrue(files.values.allSatisfy{$0.count<=1024})
            XCTAssertFalse(files.values.contains{String(decoding:$0,as:UTF8.self).contains("PRIVATE_DICTATION")})
        }
    }
    func testSensitiveSentinelsThroughRealStdoutAndStderrNeverReachDisk()throws {
        let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
        let child=AppTestDirectory.process("ds_padTests.AppLoggingTests/testCaptureChild",environment:["APP_CAPTURE_CHILD":root.path])
        try child.run();child.waitUntilExit();XCTAssertEqual(child.terminationStatus,0)
        let files=try snapshot(root)
        XCTAssertFalse(files.isEmpty)
        let all=files.keys.sorted().reduce(Data()) {$0+(files[$1] ?? Data())}
        let text=String(decoding:all,as:UTF8.self)
        for forbidden in ["PRIVATE_DICTATION","口令","dry-run","/Users/","前台 App","Agent ","keyboard计划"] {
            XCTAssertFalse(text.contains(forbidden),forbidden)
        }
        XCTAssertTrue(text.contains(AppLogEvent.voiceEnded.rawValue),"positive control proves real stdout was captured")
        XCTAssertTrue(text.contains(AppOutputFilter.whitelist[AppOutputFilter.whitelist.keys.sorted()[0]]!.rawValue))
        let allowed=Set(AppLogEvent.allCases.map(\.rawValue))
        // B10: every line is a fixed event after its wall-clock stamp (to line up with bluetoothd's log).
        let stamped=try NSRegularExpression(pattern:"^\\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d\\.\\d{3}[+-]\\d{4} ")
        for line in text.split(separator:"\n").map(String.init) {
            let range=NSRange(line.startIndex...,in:line)
            let match=try XCTUnwrap(stamped.firstMatch(in:line,range:range),line)
            XCTAssertTrue(allowed.contains(String(line.dropFirst(match.range.length))),line)
        }
        XCTAssertLessThanOrEqual(files.count,5);XCTAssertTrue(files.values.allSatisfy{$0.count<=1024})
    }
}
