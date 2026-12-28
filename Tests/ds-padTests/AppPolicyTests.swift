import XCTest
import Darwin
@testable import ds_pad

final class AppPolicyTests:XCTestCase {
    private func parse(_ text:String)->AppPolicy.Arguments {AppPolicy.parse(Data(text.utf8))}
    func testArgumentsPreserveResidentOptionsAndNeverInterpretShell() {
        XCTAssertEqual(AppPolicy.parse(nil),.init())
        XCTAssertEqual(parse(" \n# comment\r\n"),.init())
        let text="# comment\r\n--mic\r\n我的 USB 麦克风\r\n--config\n~/private config.json\n--dry-run\n--test-feedback\n--agent-status-dir\n$(touch /tmp/forbidden)\n"
        XCTAssertEqual(parse(text).values,["--mic","我的 USB 麦克风","--config","~/private config.json","--dry-run","--test-feedback","--agent-status-dir","$(touch /tmp/forbidden)"])
        for flag in AppPolicy.switches {XCTAssertEqual(parse(flag).values,[flag],flag)}
        for flag in AppPolicy.integers {XCTAssertEqual(parse(flag+"\n30").values,[flag,"30"],flag)}
        for flag in AppPolicy.numbers {
            let number=flag == "--touchpad-hold-threshold" ? "0.3":"1"
            XCTAssertEqual(parse(flag+"\n"+number).values,[flag,number],flag)
        }
        for (flag,choices) in AppPolicy.choices {
            for choice in choices {XCTAssertEqual(parse(flag+"\n"+choice).values,[flag,choice])}
        }
        for flag in AppPolicy.strings {XCTAssertEqual(parse(flag+"\nprivate value").values,[flag,"private value"])}
    }
    func testInvalidFilesFallBackAsAWholeWithoutLeakingContent() {
        let cases=["--mic","--unknown-secret","--mic\nsecret\n--mic\nother","--button\nsecret",
            "--gap-ms\nsecret","--mic-gate\nnan","--mic-floor\ninf","--cursor-speed\n0",
            "--usage-low-count\n-1","--dry-run\nstray-secret","--mic\nsecret\u{0}"]
        for text in cases {
            let value=parse(text);XCTAssertTrue(value.values.isEmpty,text)
            XCTAssertNotNil(value.error,text);XCTAssertFalse(value.error?.contains("secret") ?? true)
        }
        XCTAssertNotNil(AppPolicy.parse(Data([0xff])).error)
        XCTAssertNil(parse(String(repeating:"#",count:65536)).error)
        XCTAssertNotNil(parse(String(repeating:"#",count:65537)).error)
        XCTAssertNotNil(parse(Array(repeating:"--dry-run",count:257).joined(separator:"\n")).error)
        for (flag,reason) in AppPolicy.blocked {
            let result=parse("--dry-run\n"+flag)
            XCTAssertTrue(result.values.isEmpty);XCTAssertTrue(result.error?.contains(reason) ?? false)
        }
    }
    func testPermissionIdentityLockAndRecoveryPolicies() {
        let cases:[(AppPolicy.Permission,String)]=[(.authorized,"已授权"),(.denied,"未授权"),
            (.restricted,"受系统限制"),(.notRequested,"尚未请求"),(.unknown,"未知，请手动确认")]
        for (value,text) in cases {XCTAssertEqual(AppPolicy.permissionText(value),text)}
        XCTAssertTrue(AppPolicy.isApplication(id:AppPolicy.bundleID,path:"/Applications/DS Control.app"))
        XCTAssertFalse(AppPolicy.isApplication(id:nil,path:"/Applications/DS Control.app"))
        XCTAssertFalse(AppPolicy.isApplication(id:AppPolicy.bundleID,path:"/usr/bin/ds-pad"))
        XCTAssertEqual(AppPolicy.lockResult(0,error:EIO),.acquired)
        XCTAssertEqual(AppPolicy.lockResult(-1,error:EWOULDBLOCK),.busy)
        XCTAssertEqual(AppPolicy.lockResult(-1,error:EACCES),.failed)
        XCTAssertTrue(AppPolicy.recoveryText.contains("重新打开"))
        let gate=AppExitGate();var calls=0
        for _ in 0..<5 {gate.request {calls += 1}}
        XCTAssertEqual(calls,1)
    }
    func testArgumentsApplyInProcessWithoutReexec()throws {
        // MENUBAR-EXEC: no arguments.txt keeps Finder's arguments out and reports nothing; the App never re-executes.
        XCTAssertEqual(AppArgumentEntry.resolve(bootstrapped:false,read:{nil}),.init(arguments:[],diagnostic:nil))
        XCTAssertEqual(AppArgumentEntry.resolve(bootstrapped:false,read:{Data("--mic\nUSB 麦克风".utf8)}),
            .init(arguments:["--mic","USB 麦克风"],diagnostic:nil))
        XCTAssertEqual(AppArgumentEntry.resolve(bootstrapped:true,read:{XCTFail("must not read");return nil}),
            .init(arguments:nil,diagnostic:nil))
        let unreadable=AppArgumentEntry.resolve(bootstrapped:false,read:{throw AppStartError.storage})
        XCTAssertEqual(unreadable.arguments,[]);XCTAssertEqual(unreadable.diagnostic,L10n.t("app.appMode.argumentsUnreadable.error"))
        let blocked=AppArgumentEntry.resolve(bootstrapped:false,read:{Data("--no-such-flag".utf8)})
        XCTAssertEqual(blocked.arguments,[]);XCTAssertNotNil(blocked.diagnostic)
        // An execv bumps the pid version and macOS 27's MenuBarAgent refuses the status item, so the App must not exec.
        let sources=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources",isDirectory:true)
        let files=try ["ds-pad","DSRuntime","DSAudio","DSApp"].flatMap {
            try FileManager.default.contentsOfDirectory(at:sources.appendingPathComponent($0),includingPropertiesForKeys:nil)
        }
        for file in files where file.pathExtension=="swift" {
            let name=file.lastPathComponent,text=try String(contentsOf:file,encoding:.utf8)
            for call in ["execv(","execve(","execvp("] {XCTAssertFalse(text.contains(call),"\(name) calls \(call): relaunch through NSWorkspace instead")}
            // Arguments come from Configuration.launchArguments, which arguments.txt replaces in this process.
            XCTAssertFalse(text.contains("CommandLine.arguments"),"\(name) reads CommandLine.arguments: use Configuration.launchArguments")
        }
    }
    func testArgumentFileIsReadSafely()throws {
        let root=try AppTestDirectory.make();defer {try? FileManager.default.removeItem(at:root)}
        let path=root.appendingPathComponent("arguments.txt")
        XCTAssertNil(try AppArgumentEntry.read(path))
        try Data("--dry-run".utf8).write(to:path)
        XCTAssertEqual(try AppArgumentEntry.read(path),Data("--dry-run".utf8))
        let link=root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:path)
        XCTAssertThrowsError(try AppArgumentEntry.read(link))
        try Data(repeating:1,count:65537).write(to:path)
        XCTAssertThrowsError(try AppArgumentEntry.read(path))
        XCTAssertThrowsError(try AppArgumentEntry.read(root))
    }
}
