import XCTest
import Foundation
import Darwin
@testable import ds_pad

enum AppTestDirectory {
    static func make()throws->URL {
        let base=URL(fileURLWithPath:ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()).resolvingSymlinksInPath()
        let path=base.appendingPathComponent("ds-control-tests-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
        return path
    }
    static func process(_ test:String,environment:[String:String])->Process {
        let child=Process()
        child.executableURL=URL(fileURLWithPath:"/Applications/Xcode.app/Contents/Developer/usr/bin/xctest")
        child.arguments=["-XCTest",test,Bundle(for:AppLifecycleTests.self).bundlePath]
        child.environment=ProcessInfo.processInfo.environment.merging(environment) {_,new in new}
        child.standardOutput=FileHandle.nullDevice;child.standardError=FileHandle.nullDevice
        return child
    }
}

final class AppLifecycleTests:XCTestCase {
    func testFileLockOwnershipErrorsAndSymlinks()throws {
        let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
        let path=root.appendingPathComponent("instance.lock")
        var first:AppInstanceLock?=try AppInstanceLock(url:path)
        XCTAssertNotNil(first)
        XCTAssertThrowsError(try AppInstanceLock(url:path)) {XCTAssertTrue($0 is AppStartError)}
        first=nil
        let next=try AppInstanceLock(url:path);withExtendedLifetime(next) {}
        let link=root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:path)
        XCTAssertThrowsError(try AppInstanceLock(url:link))
        XCTAssertThrowsError(try AppInstanceLock(url:root.appendingPathComponent("no-parent/lock")))
        XCTAssertThrowsError(try AppInstanceLock(url:root.appendingPathComponent("error"),acquire:{_ in (-1,EIO)}))
    }
    func testUsageSlotsStayBoundedAndRejectLinks()throws {
        let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
        for _ in 0..<12 {
            let path=try XCTUnwrap(AppStorage.nextUsage(in:root))
            try Data("history".utf8).write(to:path)
        }
        let slots=root.appendingPathComponent("usage")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:slots.path).count,5)
        let victim=slots.appendingPathComponent("run-0")
        try FileManager.default.removeItem(at:victim)
        try FileManager.default.createSymbolicLink(at:victim,withDestinationURL:root)
        XCTAssertNil(AppStorage.nextUsage(in:root))
        XCTAssertTrue(FileManager.default.fileExists(atPath:slots.path))
    }
    func testLockChild()throws {
        guard let path=ProcessInfo.processInfo.environment["APP_TEST_LOCK"] else {return}
        let mode=ProcessInfo.processInfo.environment["APP_TEST_LOCK_MODE"] ?? "hold"
        do {
            let lock=try AppInstanceLock(url:URL(fileURLWithPath:path))
            if mode=="try" {exit(0)}
            try Data("ready".utf8).write(to:URL(fileURLWithPath:path+".ready"))
            withExtendedLifetime(lock) {_=FileHandle.standardInput.readDataToEndOfFile()}
        } catch {exit(73)}
    }
    func testKernelReleasesLockAfterNormalExitAndKill()throws {
        for killed in [false,true] {
            let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
            let path=root.appendingPathComponent("instance.lock").path
            let first=AppTestDirectory.process("ds_padTests.AppLifecycleTests/testLockChild",environment:["APP_TEST_LOCK":path])
            let input=Pipe();first.standardInput=input
            try first.run();defer {if first.isRunning {kill(first.processIdentifier,SIGKILL)}}
            let deadline=Date(timeIntervalSinceNow:5)
            while !FileManager.default.fileExists(atPath:path+".ready"),first.isRunning,Date()<deadline {
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath:path+".ready"))
            let second=AppTestDirectory.process("ds_padTests.AppLifecycleTests/testLockChild",environment:["APP_TEST_LOCK":path,"APP_TEST_LOCK_MODE":"try"])
            try second.run();second.waitUntilExit();XCTAssertEqual(second.terminationStatus,73)
            if killed {kill(first.processIdentifier,SIGKILL)} else {try input.fileHandleForWriting.close()}
            first.waitUntilExit()
            let third=AppTestDirectory.process("ds_padTests.AppLifecycleTests/testLockChild",environment:["APP_TEST_LOCK":path,"APP_TEST_LOCK_MODE":"try"])
            try third.run();third.waitUntilExit();XCTAssertEqual(third.terminationStatus,0)
            XCTAssertTrue(FileManager.default.fileExists(atPath:path))
        }
    }
}
