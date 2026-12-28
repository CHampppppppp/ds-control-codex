import XCTest
import Darwin
import IOKit
@testable import DSTesting
@testable import ds_pad

final class RefreshFixture {
    let rig:MacConnectionRig
    let store:ConfigurationStore
    let service:ConnectionRefresher
    let directory:URL
    let old=ConfigFixture.value(#""parameters":{"cursorSpeed":2100},"slashText":"old""#)
    var path:URL {directory.appendingPathComponent("config.json")}
    init(files:ConfigurationFileSystem = .init()) throws {
        directory=try ConfigFixture.directory();XCTAssertEqual(chmod(directory.path,0o700),0)
        var files=files;files.directoryRoot=FileManager.default.currentDirectoryPath
        store=ConfigurationStore(current:old,path:directory.appendingPathComponent("config.json").path,source:"file",files:files)
        rig=MacConnectionRig(configuration:old)
        Desktop.coordinator.useConfiguration { [store] in store.current }
        service=ConnectionRefresher(runtime:rig.runtime,store:store,scheduler:rig.clock.scheduler)
        service.start();rig.connect()
        XCTAssertTrue(rig.runtime.accepting)
        rig.hardware.initial=[rig.hardware.endpoint(2)]
        try old.encoded().write(to:path)
    }
    func close() {service.stop();rig.close();try? FileManager.default.removeItem(at:directory)}
}

final class ConnectionRefresherTests:XCTestCase {
    func testThePageReachesTheConfigurationAndThisMacsOwnCommands() throws {
        let f=try RefreshFixture();defer {f.close()}
        var access=AppSystemAccess();access.revealLogs={_ in true}
        let bridge=PageHost.bridge(store:f.store,runtime:f.rig.runtime,refresher:f.service,access:access,logs:f.directory)
        func ask(_ type:String)->[String:Any] {
            var answer:[String:Any]=[:]
            bridge.receive(Data(#"{"version":1,"id":"a","type":"\#(type)","payload":{}}"#.utf8),mainFrame:true,origin:URL(string:"dscontrol://app")!) {
                answer=(try? JSONSerialization.jsonObject(with:$0)) as? [String:Any] ?? [:]
            }
            return answer["result"] as? [String:Any] ?? [:]
        }
        XCTAssertEqual(ask("getConfig")["source"] as? String,"file")
        XCTAssertEqual(ask("openLogs")["opened"] as? Bool,true)
        XCTAssertFalse(ask("configStatus").isEmpty)   // its handler works on the App's own bridge
    }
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
    func testChangedFileIsRejectedWhileConnectionStillRebuilds() throws {
        let external=Data(#"{"schemaVersion":1,"atText":"ext"}"#.utf8)
        var target:URL?,files=ConfigurationFileSystem()
        files.close={fd in
            let result=Darwin.close(fd)
            if let target {try? external.write(to:target)}
            return result
        }
        let f=try RefreshFixture(files:files);defer {f.close()};target=f.path
        let revision=f.store.revision,result=try refresh(f)
        XCTAssertEqual((result["configuration"] as! [String:Any])["outcome"] as? String,"retained")
        XCTAssertEqual((result["connection"] as! [String:Any])["outcome"] as? String,"connected")
        XCTAssertEqual(f.store.current,f.old);XCTAssertEqual(f.store.revision,revision)
        XCTAssertEqual(try Data(contentsOf:f.path),external)
        XCTAssertFalse(f.store.diagnostics.isEmpty)
    }
    /// A file by its mode; the other files and every connection are in DSAppTests.
    func testAFileThatCannotBeReadLeavesTheConnectionIndependent() throws {
        for connection in ["connected","notDetected","ambiguous","openFailure","writeFailure"] {
            let f=try RefreshFixture();defer {f.close()}
            XCTAssertEqual(chmod(f.path.path,0),0)
            switch connection {
            case "notDetected":f.rig.hardware.initial=[]
            case "ambiguous":f.rig.hardware.initial.append(f.rig.hardware.endpoint(3))
            case "openFailure":f.rig.hardware.openResult=kIOReturnNotPermitted
            case "writeFailure":f.rig.hardware.failure=kIOReturnError
            default:break
            }
            let revision=f.store.revision,result=try refresh(f)
            let config=result["configuration"] as! [String:Any],link=result["connection"] as! [String:Any]
            XCTAssertEqual(link["outcome"] as? String,connection.hasSuffix("Failure") ? "failed":connection,"\(connection)")
            XCTAssertEqual(config["outcome"] as? String,"retained")
            XCTAssertEqual(f.store.current,f.old)
            XCTAssertEqual(f.store.revision.counter,revision.counter)
            XCTAssertFalse(config["error"] is NSNull)
            XCTAssertEqual(link["error"] is NSNull,!connection.hasSuffix("Failure"))
            XCTAssertEqual(chmod(f.path.path,0o600),0)
            XCTAssertFalse(FileManager.default.fileExists(atPath:f.path.path+".bak"))
            XCTAssertEqual(f.service.refreshing,false)
        }
    }
}
