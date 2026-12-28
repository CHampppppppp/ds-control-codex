import Darwin
import XCTest
import WebWire
@testable import ds_pad

/// TSK-VIMIUM R8: the frames Chrome native messaging uses, both ways.
final class WebWireTests: XCTestCase {
    func testTheSocketPathCanBeMovedForTests() {
        XCTAssertEqual(WebWire.socketPath(environment: ["DS_CONTROL_WEB_SOCKET": "/tmp/x.sock"]), "/tmp/x.sock")
        XCTAssertTrue(WebWire.socketPath(environment: [:]).hasSuffix("/Library/Application Support/DS Control/web-bridge.sock"))
    }
}

/// What the link does with a browser is in PickCoreTests; here, what this Mac gives it: the socket, the folders, the processes.
final class WebLinkTests: XCTestCase {
    private var dir: String!
    private var link: WebLink!

    override func setUpWithError() throws {
        dir = "/tmp/dsweb-\(getpid())-\(Int.random(in: 0..<1_000_000))"   // short: sun_path holds 104 bytes
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        link = WebLink(path: dir + "/s.sock", timeout: 0.3, resolveApp: { $0 == 4242 ? 777 : nil })
        link.log = { _ in }
        try link.start()
    }
    override func tearDown() { link.stop(); try? FileManager.default.removeItem(atPath: dir) }

    func testTheSocketIsPrivate() throws {
        var info = stat()
        XCTAssertEqual(stat(dir + "/s.sock", &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
    }

    func testManifestsGoOnlyWhereABrowserIsInstalledAndAreNotRewritten() throws {
        let support = dir + "/support"
        try FileManager.default.createDirectory(atPath: support + "/Google/Chrome", withIntermediateDirectories: true)
        let written = try WebLink.installManifests(hostPath: "/Applications/DS Control.app/Contents/MacOS/ds-control-web-host", support: support)
        XCTAssertEqual(written, [support + "/Google/Chrome/NativeMessagingHosts/com.dscontrol.web_bridge.json"])
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: written[0]))) as? [String: Any]
        XCTAssertEqual(object?["type"] as? String, "stdio")
        XCTAssertEqual(object?["allowed_origins"] as? [String], ["chrome-extension://linmkdmahhciadlmedajkpcmmaappehn/"])
        XCTAssertEqual(try WebLink.installManifests(hostPath: "/Applications/DS Control.app/Contents/MacOS/ds-control-web-host", support: support), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: support + "/Chromium"))
    }

    func testTheOwningAppOfThisProcessIsFound() {
        XCTAssertEqual(WebLink.parent(of: getpid()), getppid())
    }
}
