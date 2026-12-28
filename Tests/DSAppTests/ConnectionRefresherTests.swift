import DSAudio
import DSBase
import DSConfig
import DSRuntime
import PAL
import XCTest
@testable import DSApp
@testable import DSTesting

/// A connection with its configuration on disk, and the refresh that reads both again.
final class RefreshFixture {
    let rig:ConnectionRig
    let store:ConfigurationStore
    let service:ConnectionRefresher
    let directory:URL
    let old=ConfigFixture.value(#""parameters":{"cursorSpeed":2100},"slashText":"old""#)
    var path:URL {directory.appendingPathComponent("config.json")}
    init() throws {
        directory=try ConfigFixture.directory()
        store=ConfigurationStore(current:old,path:directory.appendingPathComponent("config.json").path,source:"file",files:ConfigFixture.files)
        rig=ConnectionRig(configuration:old)
        Desk.control.coordinator.useConfiguration { [store] in store.current }
        service=ConnectionRefresher(runtime:rig.runtime,store:store,scheduler:rig.clock.scheduler)
        service.start();rig.connect()
        XCTAssertTrue(rig.runtime.accepting)
        rig.hardware.initial=[rig.hardware.endpoint(2)]
        try old.encoded().write(to:path)
    }
    func close() {service.stop();rig.close();try? FileManager.default.removeItem(at:directory)}
}

final class ConnectionRefresherTests:XCTestCase {
    private func refresh(_ fixture:RefreshFixture) throws -> [String:Any] {
        let ready=expectation(description:"new OS discovery subscribed"),done=expectation(description:"refresh completed")
        fixture.rig.hardware.onStart={ready.fulfill()}
        var result:Result<[String:Any],Error>!
        fixture.service.refresh {result=$0;done.fulfill()}
        wait(for:[ready],timeout:5)
        fixture.rig.hardware.onStart=nil;fixture.rig.clock.advance(2.01)
        wait(for:[done],timeout:5)
        return try result.get()
    }
    func testConfigurationAndConnectionOutcomesRemainIndependent() throws {
        for disk in ["valid","invalid","missing"] {for connection in ["connected","notDetected","ambiguous","openFailure","writeFailure"] {
            let f=try RefreshFixture();defer {f.close()}
            let candidate=ConfigFixture.value(#""parameters":{"cursorSpeed":3100},"atText":"new""#)
            switch disk {
            case "valid":try candidate.encoded(differencesOnly:true).write(to:f.path)
            case "invalid":try Data(#"{"schemaVersion":1,"atText":"private-secret"}"#.utf8).write(to:f.path)
            default:try FileManager.default.removeItem(at:f.path)
            }
            switch connection {
            case "notDetected":f.rig.hardware.initial=[]
            case "ambiguous":f.rig.hardware.initial.append(f.rig.hardware.endpoint(3))
            case "openFailure":f.rig.hardware.openResult=HIDCode.notPermitted
            case "writeFailure":f.rig.hardware.failure=HIDCode.error
            default:break
            }
            let revision=f.store.revision,result=try refresh(f)
            let config=result["configuration"] as! [String:Any],link=result["connection"] as! [String:Any]
            XCTAssertEqual(link["outcome"] as? String,connection.hasSuffix("Failure") ? "failed":connection,"\(disk)/\(connection)")
            let valid=disk=="valid" || disk=="missing"
            XCTAssertEqual(config["outcome"] as? String,valid ? "reloaded":"retained")
            XCTAssertEqual(f.store.current,valid ? (disk=="missing" ? .shipped:candidate):f.old)
            XCTAssertEqual(f.store.revision.counter,revision.counter+(valid ? 1:0))
            XCTAssertEqual(config["error"] is NSNull,valid)
            XCTAssertEqual(link["error"] is NSNull,!connection.hasSuffix("Failure"))
            let text=String(data:try JSONSerialization.data(withJSONObject:result),encoding:.utf8)!
            XCTAssertFalse(text.contains("private-secret"))
            if disk=="invalid" {XCTAssertEqual(try String(contentsOf:f.path,encoding:.utf8),#"{"schemaVersion":1,"atText":"private-secret"}"#)}
            if disk=="missing" {XCTAssertFalse(FileManager.default.fileExists(atPath:f.path.path))}
            XCTAssertFalse(FileManager.default.fileExists(atPath:f.path.path+".bak"))
            XCTAssertEqual(f.service.refreshing,false)
        }}
    }
    func testDuplicateRefreshAndApplyShareOneBusyToken() throws {
        let f=try RefreshFixture();defer {f.close()}
        let ready=expectation(description:"rebuilding subscribed"),done=expectation(description:"first result")
        f.rig.hardware.onStart={ready.fulfill()}
        f.service.refresh {_ in done.fulfill()}
        var duplicate:Result<[String:Any],Error>?,apply:Result<Configuration,Error>?
        f.service.refresh {duplicate=$0}
        f.store.apply(try f.old.encoded(),expectedRevision:f.store.revision,runtime:f.rig.runtime) {apply=$0}
        XCTAssertThrowsError(try duplicate!.get()) {XCTAssertEqual($0 as? ConfigurationStore.Failure,.busy)}
        XCTAssertThrowsError(try apply!.get()) {XCTAssertEqual($0 as? ConfigurationStore.Failure,.busy)}
        wait(for:[ready],timeout:5);f.rig.hardware.onStart=nil
        XCTAssertEqual(f.rig.hardware.running,1);XCTAssertEqual(f.rig.hardware.starts,2)
        f.rig.clock.advance(2.01);wait(for:[done],timeout:5)
        XCTAssertEqual(f.store.phase,.idle)
        XCTAssertEqual((try refresh(f)["connection"] as! [String:Any])["outcome"] as? String,"connected")
    }
    func testOldCallbacksCannotAffectRebuiltDiscoveryAndResourcesStayOwned() throws {
        let f=try RefreshFixture();defer {f.close()}
        var normalTasks:Int?
        for _ in 0..<8 {
            let oldMatch=f.rig.hardware.match!,oldRemove=f.rig.hardware.remove!
            let oldInput=f.rig.hardware.inputHandlers.values.flatMap {$0}.last!
            let oldTasks=f.rig.clock.jobs.map(\.action)
            _ = try refresh(f)
            XCTAssertEqual(f.rig.hardware.running,1);XCTAssertEqual(f.rig.hardware.activeInputs,1)
            if let normalTasks {XCTAssertEqual(f.rig.clock.active,normalTasks)} else {normalTasks=f.rig.clock.active}
            let events=f.rig.events.count,fn=f.rig.fn.count,revision=f.store.revision
            oldMatch(f.rig.hardware.endpoint(99));oldRemove(2);oldInput(TouchSamples.report([(7,100,100)]));oldTasks.forEach {$0()}
            XCTAssertTrue(f.rig.runtime.accepting);XCTAssertEqual(f.rig.runtime.hidCount,1)
            XCTAssertEqual(f.store.revision,revision);XCTAssertEqual(f.rig.events.count,events);XCTAssertEqual(f.rig.fn.count,fn)
            f.rig.input(.init());f.rig.input(.init(buttons:[.square]));f.rig.input(.init())
            XCTAssertTrue(f.rig.events.dropFirst(events).contains {$0.type == .keyDown})
        }
        f.service.stop();f.rig.runtime.stop()
        XCTAssertEqual(f.rig.hardware.running,0);XCTAssertEqual(f.rig.hardware.activeInputs,0)
        XCTAssertEqual(f.rig.clock.active,0)
        f.rig.hardware.match?(f.rig.hardware.endpoint(1))
        XCTAssertFalse(f.rig.runtime.accepting)
    }
    func testReleaseFailureDoesNotBuildSecondInputPathAndCanRefreshAfterCleanup() throws {
        let f=try RefreshFixture();defer {f.close()}
        XCTAssertTrue(Desk.control.pointer.button(.left,down:true));f.rig.failMouse=true
        let starts=f.rig.hardware.starts,subscriptions=f.rig.hardware.starts,revision=f.store.revision
        let done=expectation(description:"release pending result")
        var result:[String:Any]?
        f.service.refresh {outcome in result=try? outcome.get();done.fulfill()}
        wait(for:[done],timeout:5)
        XCTAssertEqual(result?["cleanupPending"] as? Bool,true)
        XCTAssertEqual((result?["connection"] as? [String:Any])?["outcome"] as? String,"failed")
        XCTAssertEqual(f.rig.hardware.starts,starts);XCTAssertEqual(f.rig.hardware.starts,subscriptions)
        XCTAssertEqual(f.rig.hardware.running,0);XCTAssertEqual(f.rig.hardware.activeInputs,0)
        XCTAssertEqual(f.store.revision,revision);XCTAssertEqual(f.store.current,f.old)
        f.rig.clock.advance(3);XCTAssertFalse(f.rig.runtime.accepting)
        f.rig.failMouse=false;f.rig.clock.advance(1.1)
        XCTAssertEqual(f.store.phase,.idle);XCTAssertFalse(f.rig.runtime.accepting)
        XCTAssertEqual((try refresh(f)["connection"] as! [String:Any])["outcome"] as? String,"connected")
    }
    func testMissingParentReloadDoesNotCreateDirectoriesAndNextFileIsRead() throws {
        let f=try RefreshFixture();defer {f.close()}
        f.service.stop()
        let target=f.directory.appendingPathComponent("absent/sub/config.json")
        let files = ConfigFixture.files
        let store=ConfigurationStore(current:f.old,path:target.path,files:files)
        Desk.control.coordinator.useConfiguration {store.current}
        let service=ConnectionRefresher(runtime:f.rig.runtime,store:store,scheduler:f.rig.clock.scheduler)
        defer {service.stop()}
        let ready=expectation(description:"fresh subscription"),done=expectation(description:"missing result")
        f.rig.hardware.onStart={ready.fulfill()}
        service.refresh {result in
            XCTAssertEqual((try? result.get()["configuration"] as? [String:Any])?["outcome"] as? String,"reloaded")
            done.fulfill()
        }
        wait(for:[ready],timeout:5);f.rig.hardware.onStart=nil;f.rig.clock.advance(2.01);wait(for:[done],timeout:5)
        XCTAssertEqual(store.current,.shipped)
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.directory.appendingPathComponent("absent").path))
    }
    func testStoppingInvalidatesSettlingAndHIDCallbacks() throws {
        let f=try RefreshFixture();defer {f.close()}
        let ready=expectation(description:"settling after subscription")
        f.rig.hardware.onStart={ready.fulfill()}
        var completions=0
        f.service.refresh {_ in completions += 1}
        wait(for:[ready],timeout:5);f.rig.hardware.onStart=nil
        let callbacks=f.rig.clock.jobs.map(\.action),match=f.rig.hardware.match!
        f.service.stop();f.rig.runtime.stop()
        let revision=f.store.revision,events=f.rig.events.count
        callbacks.forEach {$0()};match(f.rig.hardware.endpoint(99))
        f.rig.clock.advance(10)
        XCTAssertEqual(completions,0);XCTAssertFalse(f.rig.runtime.accepting)
        XCTAssertEqual(f.rig.hardware.running,0);XCTAssertEqual(f.rig.hardware.activeInputs,0)
        XCTAssertEqual(f.rig.clock.active,0);XCTAssertEqual(f.store.revision,revision);XCTAssertEqual(f.rig.events.count,events)
    }
}
