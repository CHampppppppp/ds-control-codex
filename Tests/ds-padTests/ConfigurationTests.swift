import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad

/// Reading the file on this system: calls that fail, links and pipes. The configuration itself is in DSConfigTests.
final class ConfigurationTests: XCTestCase {
    func testReadFailuresAndObservedChangesRejectEveryOverride() throws {
        let dir=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json")
        let json=Data(#"{"schemaVersion":1,"base":{"square":"tab"},"parameters":{"cursorSpeed":2100}}"#.utf8)
        for mode in ["io","short","grow","truncate"] {
            try json.write(to:path)
            var hits=0
            let r=Configuration.resolve(arguments:["--config",path.path,"--scroll-speed","2300"],home:dir.path,cwd:dir.path,readBytes:{fd,pointer,count in
                hits += 1
                if mode == "io" {errno=EIO;return -1}
                if mode == "short" {return 0}
                let n=Darwin.read(fd,pointer,count)
                if hits == 1 {
                    let writer=try! FileHandle(forWritingTo:path)
                    if mode == "grow" {writer.seekToEndOfFile();writer.write(Data([32]))}
                    else {writer.truncateFile(atOffset:1)}
                    writer.closeFile()
                }
                return n
            })
            XCTAssertGreaterThan(hits,0,mode)
            XCTAssertFalse(r.diagnostics.isEmpty,mode);XCTAssertEqual(r.configuration,.builtIn,mode)
        }
        try json.write(to:path)
        XCTAssertEqual(chmod(path.path,0),0)
        XCTAssertFalse(Configuration.resolve(arguments:["--config",path.path],home:dir.path,cwd:dir.path).diagnostics.isEmpty)
        XCTAssertEqual(chmod(path.path,0o600),0)
        let fifo=dir.appendingPathComponent("fifo")
        XCTAssertEqual(mkfifo(fifo.path,0o600),0)
        XCTAssertFalse(Configuration.resolve(arguments:["--config",fifo.path],home:dir.path,cwd:dir.path).diagnostics.isEmpty)
    }
    func testImplicitDefaultFileAndEveryRelatedCLI() throws {
        let dir=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let parent=dir.appendingPathComponent(".config/ds-pad")
        try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
        let path=parent.appendingPathComponent("config.json")
        let cliOnly=Configuration.resolve(arguments:["--invert-scroll","--cursor-speed","2500"],home:dir.path,cwd:dir.path)
        XCTAssertTrue(cliOnly.diagnostics.isEmpty);XCTAssertNil(cliOnly.path)
        XCTAssertTrue(cliOnly.configuration.parameters.invertScroll);XCTAssertEqual(cliOnly.configuration.parameters.cursorSpeed,2500)
        try Data(#"{"schemaVersion":1,"base":{"square":"none"}}"#.utf8).write(to:path)
        XCTAssertEqual(Configuration.resolve(arguments:[],home:dir.path,cwd:dir.path).configuration.base["square"],Configuration.Action.none)
        try FileManager.default.removeItem(at:path)
        try FileManager.default.createSymbolicLink(atPath:path.path,withDestinationPath:dir.appendingPathComponent("absent").path)
        XCTAssertFalse(Configuration.resolve(arguments:[],home:dir.path,cwd:dir.path).diagnostics.isEmpty)
        for flag in ["--cursor-speed","--scroll-speed","--touchpad-sensitivity","--touchpad-deadzone","--touchpad-acceleration"] {
            for args in [[flag],[flag,"NaN"],[flag,"-1"],[flag,"1",flag,"2"]] {
                let r=ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"square":"tab"}}"#,args)
                XCTAssertEqual(r.configuration,.builtIn);XCTAssertTrue(r.diagnostics.joined().contains(flag))
            }
        }
    }
    func testFilePathsMissingSymlinkAndImmutableRestart() throws {
        let dir = try ConfigFixture.directory(); defer {try? FileManager.default.removeItem(at:dir)}
        let path = dir.appendingPathComponent("settings.json")
        let missing = Configuration.resolve(arguments:[],home:dir.path,cwd:dir.path)
        XCTAssertTrue(missing.diagnostics.isEmpty); XCTAssertEqual(missing.configuration,.shipped)
        XCTAssertFalse(FileManager.default.fileExists(atPath:dir.appendingPathComponent(".config").path))
        let json = #"{"schemaVersion":1,"base":{"square":"tab"}}"#
        try Data(json.utf8).write(to:path)
        for p in ["settings.json","~/settings.json",path.path] {
            let r = Configuration.resolve(arguments:["--config",p],home:dir.path,cwd:dir.path)
            XCTAssertTrue(r.diagnostics.isEmpty); XCTAssertEqual(r.configuration.base["square"],.tab)
        }
        let link=dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(atPath:link.path,withDestinationPath:path.path)
        let old=Configuration.resolve(arguments:["--config",link.path],home:dir.path,cwd:dir.path).configuration
        try Data(#"{"schemaVersion":1,"base":{"square":"backspace"}}"#.utf8).write(to:path)
        XCTAssertEqual(old.base["square"],.tab)
        XCTAssertEqual(Configuration.resolve(arguments:["--config",link.path],home:dir.path,cwd:dir.path).configuration.base["square"],.backspace)
        try FileManager.default.removeItem(at:path)
        for p in [path.path,link.path,dir.path] {
            let r=Configuration.resolve(arguments:["--config",p,"--cursor-speed","2000"],home:dir.path,cwd:dir.path)
            XCTAssertEqual(r.configuration,.builtIn); XCTAssertFalse(r.diagnostics.isEmpty)
        }
    }
}
