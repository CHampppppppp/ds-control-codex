import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad
import DSConfig

/// The configuration's file when a system call fails, and what only this system's folders can hold. Tests of the rest are in DSRuntimeTests.
final class ConfigurationStoreTests: XCTestCase {
    private let old=Data(#"{"schemaVersion":1,"parameters":{"cursorSpeed":2100},"slashText":"old"}"#.utf8)
    private var candidate:Configuration {ConfigFixture.value(#""parameters":{"scrollSpeed":2300},"atText":"new""#)}
    private func directory() throws -> URL {
        let url=try ConfigFixture.directory()
        XCTAssertEqual(chmod(url.path,0o700),0)
        return url
    }
    private func store(_ directory:URL,files:ConfigurationFileSystem = .init()) -> ConfigurationStore {
        var boundary=files
        boundary.directoryRoot=FileManager.default.currentDirectoryPath
        return ConfigurationStore(current:try! Configuration.validated(old),path:directory.appendingPathComponent("config.json").path,source:"file",files:boundary)
    }
    private func apply(_ subject:ConfigurationStore,_ rig:MacConnectionRig,data:Data?=nil,reset:Bool=false,
                       revision:ConfigurationStore.Revision?=nil) -> Result<Configuration,Error> {
        let done=expectation(description:"configuration operation completes")
        var result:Result<Configuration,Error>!
        let complete:(Result<Configuration,Error>)->Void = {result=$0;done.fulfill()}
        if reset {subject.reset(blocks:Set(ResetBlock.allCases),expectedRevision:revision ?? subject.revision,runtime:rig.runtime,completion:complete)}
        else {subject.apply(data ?? (try! candidate.encoded()),expectedRevision:revision ?? subject.revision,runtime:rig.runtime,completion:complete)}
        wait(for:[done],timeout:5)
        return result
    }
    func testPreparationFaultsKeepOriginalAndCanRetry() throws {
        for fault in ["open","write","zeroWrite","sync","close","backupWrite"] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            let path=dir.appendingPathComponent("config.json")
            try old.write(to:path)
            var files=ConfigurationFileSystem(),writes=0
            if fault=="open" {files.openAt={fd,name,flags,mode in
                if flags & O_CREAT != 0 {errno=ENOSPC;return -1};return openat(fd,name,flags,mode)
            }}
            files.write={fd,pointer,count in
                writes += 1
                if fault=="write" || (fault=="backupWrite" && writes==2) {errno=EIO;return -1}
                if fault=="zeroWrite" {return 0}
                return Darwin.write(fd,pointer,count)
            }
            if fault=="sync" {files.sync={_ in errno=EIO;return -1}}
            if fault=="close" {files.close={fd in _ = Darwin.close(fd);errno=EIO;return -1}}
            let subject=store(dir,files:files),revision=subject.revision
            XCTAssertThrowsError(try subject.prepare(candidate,over:.builtIn,actor:.ui).prepared,fault)
            XCTAssertEqual(try Data(contentsOf:path),old,fault)
            XCTAssertEqual(subject.current,try Configuration.validated(old),fault);XCTAssertEqual(subject.revision,revision)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path),["config.json"],fault)
            try store(dir).prepare(candidate,over:.builtIn,actor:.ui).prepared.commit()
            XCTAssertEqual(try Configuration.validated(Data(contentsOf:path)),candidate,fault)
        }
    }
    func testShortWritesAndInterruptedWritesAreCompleted() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json")
        try old.write(to:path)
        var files=ConfigurationFileSystem(),interrupted=false
        files.write={fd,pointer,count in
            if !interrupted {interrupted=true;errno=EINTR;return -1}
            return Darwin.write(fd,pointer,min(count,3))
        }
        try store(dir,files:files).prepare(candidate,over:.builtIn,actor:.ui).prepared.commit()
        XCTAssertEqual(try Configuration.validated(Data(contentsOf:path)),candidate)
        XCTAssertEqual(try Data(contentsOf:dir.appendingPathComponent("config.json.bak")),old)
    }
    func testCommitFaultsPreserveTargetAndCurrentValue() throws {
        for fault in ["backupRename","targetRename","resetUnlink"] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            let path=dir.appendingPathComponent("config.json")
            try old.write(to:path)
            var files=ConfigurationFileSystem()
            files.rename={source,name,destination,target in
                if (fault=="backupRename" && target.hasSuffix(".bak")) || (fault=="targetRename" && target=="config.json") {errno=EIO;return -1}
                return renameat(source,name,destination,target)
            }
            files.unlink={fd,name in
                if fault=="resetUnlink" && name=="config.json" {errno=EIO;return -1};return unlinkat(fd,name,0)
            }
            let subject=store(dir,files:files),revision=subject.revision
            let prepared=try subject.prepare(fault=="resetUnlink" ? .builtIn:candidate,over:.builtIn,reset:fault=="resetUnlink",actor:.ui).prepared
            XCTAssertThrowsError(try prepared.commit(),fault)
            XCTAssertEqual(try Data(contentsOf:path),old,fault)
            XCTAssertEqual(subject.current,try Configuration.validated(old));XCTAssertEqual(subject.revision,revision)
            if fault != "backupRename" {XCTAssertEqual(try Data(contentsOf:dir.appendingPathComponent("config.json.bak")),old)}
        }
    }
    func testConcurrentFileOrDirectoryReplacementIsRejected() throws {
        for change in ["rewrite","replace","remove","directory"] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            let path=dir.appendingPathComponent("config.json")
            try old.write(to:path)
            let subject=store(dir),prepared=try subject.prepare(candidate,over:.builtIn,actor:.ui).prepared
            let external=Data(#"{"schemaVersion":1,"atText":"ext"}"#.utf8)
            if change=="remove" {try FileManager.default.removeItem(at:path)}
            else if change=="directory" {
                let moved=dir.appendingPathExtension("moved")
                try FileManager.default.moveItem(at:dir,to:moved)
                defer {try? FileManager.default.removeItem(at:moved)}
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                try external.write(to:path)
            } else {try external.write(to:path,options:change=="replace" ? .atomic:[])}
            XCTAssertThrowsError(try prepared.verify(),change);XCTAssertThrowsError(try prepared.commit(),change)
            if change=="remove" {XCTAssertFalse(FileManager.default.fileExists(atPath:path.path))}
            else {XCTAssertEqual(try Data(contentsOf:path),external,change)}
            XCTAssertEqual(subject.current,try Configuration.validated(old))
        }
    }
    func testUnsafePathsCannotReadOrOverwriteVictim() throws {
        for kind in ["fileLink","brokenLink","backupLink","directoryLink","fifo","oversize","writableDirectory"] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            let victim=dir.appendingPathComponent("victim"),parent=dir.appendingPathComponent("settings")
            try old.write(to:victim)
            try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            let path=parent.appendingPathComponent("config.json")
            switch kind {
            case "fileLink":try FileManager.default.createSymbolicLink(at:path,withDestinationURL:victim)
            case "brokenLink":try FileManager.default.createSymbolicLink(atPath:path.path,withDestinationPath:dir.appendingPathComponent("absent").path)
            case "backupLink":try old.write(to:path);try FileManager.default.createSymbolicLink(at:parent.appendingPathComponent("config.json.bak"),withDestinationURL:victim)
            case "directoryLink":try FileManager.default.removeItem(at:parent);try FileManager.default.createSymbolicLink(at:parent,withDestinationURL:dir)
            case "fifo":XCTAssertEqual(mkfifo(path.path,0o600),0)
            case "oversize":try Data(repeating:32,count:1048577).write(to:path)
            default:XCTAssertEqual(chmod(parent.path,0o777),0)
            }
            var files=ConfigurationFileSystem();files.directoryRoot=FileManager.default.currentDirectoryPath
            let subject=ConfigurationStore(current:try Configuration.validated(old),path:path.path,files:files)
            XCTAssertThrowsError(try subject.prepare(candidate,over:.builtIn,actor:.ui).prepared,kind)
            XCTAssertEqual(try Data(contentsOf:victim),old,kind)
            XCTAssertEqual(subject.current,try Configuration.validated(old),kind)
        }
    }
    func testTransactionCommitFailureNeverPublishesNewMemoryOrRevision() throws {
        for fault in ["backup","rename","unlink"] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            let path=dir.appendingPathComponent("config.json")
            try old.write(to:path)
            var files=ConfigurationFileSystem()
            files.rename={from,name,to,target in
                if target==(fault=="backup" ? "config.json.bak":"config.json"),fault != "unlink" {errno=EIO;return -1}
                return renameat(from,name,to,target)
            }
            files.unlink={fd,name in if fault=="unlink",name=="config.json" {errno=EIO;return -1};return unlinkat(fd,name,0)}
            let subject=store(dir,files:files),rig=MacConnectionRig(configuration:subject.current);defer {rig.close()}
            Desktop.coordinator.useConfiguration {subject.current};rig.connect()
            let revision=subject.revision
            XCTAssertThrowsError(try apply(subject,rig,reset:fault=="unlink").get(),fault)
            XCTAssertEqual(subject.current,try Configuration.validated(old),fault)
            XCTAssertEqual(Desktop.session.configuration,subject.current,fault);XCTAssertEqual(subject.revision,revision)
            XCTAssertEqual(try Data(contentsOf:path),old);XCTAssertTrue(rig.runtime.accepting)
            rig.input(.init());rig.input(.init(buttons:[.square]))
            XCTAssertTrue(rig.events.contains {$0.type == .keyDown},fault)
        }
    }
    func testFreezeUsesLatestSwitchAndPhysicalStateAfterPreparation() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        try old.write(to:dir.appendingPathComponent("config.json"))
        let writing=expectation(description:"worker is preparing file"),gate=DispatchSemaphore(value:0)
        var files=ConfigurationFileSystem(),first=true
        files.write={fd,pointer,count in
            if first {first=false;DispatchQueue.main.async {writing.fulfill()};_ = gate.wait(timeout:.now()+5)}
            return Darwin.write(fd,pointer,count)
        }
        let subject=store(dir,files:files),rig=MacConnectionRig(configuration:subject.current);defer {rig.close()}
        Desktop.coordinator.useConfiguration {subject.current};rig.connect()
        let done=expectation(description:"apply after file barrier")
        subject.apply(try candidate.encoded(),expectedRevision:subject.revision,runtime:rig.runtime) {result in
            do {_ = try result.get()} catch {XCTFail("Apply failed: \(error)")}
            done.fulfill()
        }
        wait(for:[writing],timeout:5)
        XCTAssertEqual(subject.current,try Configuration.validated(old));XCTAssertTrue(rig.runtime.accepting)
        rig.input(.init(buttons:[.l3]));rig.input(.init(buttons:[.l3],l2:0.95))
        XCTAssertFalse(Desktop.session.state.sticksEnabled)
        rig.controller.buttonX.setValue(1)
        gate.signal();wait(for:[done],timeout:5)
        XCTAssertFalse(Desktop.session.state.sticksEnabled)
        let boundary=rig.events.count
        rig.input(.init(buttons:[.square]));XCTAssertEqual(rig.events.count,boundary)
        rig.input(.init());rig.input(.init(buttons:[.square]))
        XCTAssertTrue(rig.events.dropFirst(boundary).contains {$0.type == .keyDown})
    }
}
