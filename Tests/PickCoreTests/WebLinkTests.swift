import DSConfig
import DSRuntime
import PAL
import PALTesting
import WebWire
import XCTest
@testable import PickCore
@testable import DSTesting

/// TSK-VIMIUM R8: the frames Chrome native messaging uses, both ways.
final class WebWireTests: XCTestCase {
    func testAFrameIsALittleEndianLengthThenJSON() throws {
        let frame = try WebWire.frame(["a": 1])
        XCTAssertEqual(Array(frame.prefix(4)), [7, 0, 0, 0])
        XCTAssertEqual(String(data: frame.dropFirst(4), encoding: .utf8), #"{"a":1}"#)
    }

    func testTheDecoderSplitsJoinsAndRejects() throws {
        var decoder = WebWire.Decoder()
        let two = try WebWire.frame(["x": "一"]) + WebWire.frame(["y": 2])
        XCTAssertEqual(try decoder.append(two.prefix(3)), [])
        let payloads = try decoder.append(two.dropFirst(3))
        XCTAssertEqual(try payloads.map { try WebWire.object($0) as NSDictionary }, [["x": "一"], ["y": 2]] as [NSDictionary])
        var big = WebWire.Decoder()
        XCTAssertThrowsError(try big.append(Data([0, 0, 0x20, 0])))   // 2 MB: past Chrome's 1 MB limit
        XCTAssertThrowsError(try WebWire.object(Data("[1]".utf8)))
    }
}

/// A stand-in for the native messaging host, on the other end of the app's channel.
private final class FakeHost {
    let channel: LocalConnection
    var decoder = WebWire.Decoder()
    init?(_ server: MemoryChannel) {
        guard let channel = server.connect("web", seconds: 0.1) else { return nil }
        self.channel = channel
    }
    func send(_ object: [String: Any]) { _ = channel.write(try! WebWire.frame(object)) }
    /// Blocks up to a second for the next message from the app.
    func next() -> [String: Any]? {
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            switch channel.read(most: 65536) {
            case .timedOut: continue
            case .ended: return nil
            case .bytes(let bytes):
                guard let payloads = try? decoder.append(bytes), let first = payloads.first else { return nil }
                return try? WebWire.object(first)
            }
        }
        return nil
    }
    func close() { channel.close() }
}

final class WebLinkTests: XCTestCase {
    private let server = MemoryChannel()
    private var link: WebLink!

    override func setUpWithError() throws {
        link = WebLink(path: "web", timeout: 0.3, server: server, resolveApp: { $0 == 4242 ? 777 : nil })
        link.log = { _ in }
        try link.start()
    }
    override func tearDown() { link.stop() }

    private func spin(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func connected() throws -> FakeHost {
        let host = try XCTUnwrap(FakeHost(server))
        host.send(["type": "host.hello", "v": 1, "browserPid": 4242])
        host.send(["type": "hello", "v": 1, "extension": "2.4.2.1"])
        spin { link.peer(forApp: 777) != nil }
        return host
    }

    func testAPeerCountsOnlyAfterTheExtensionSaysHelloAndIsFoundByItsBrowser() throws {
        let host = try XCTUnwrap(FakeHost(server))
        host.send(["type": "host.hello", "v": 1, "browserPid": 4242])
        spin { link.peers.values.first?.appPid == 777 }
        XCTAssertNil(link.peer(forApp: 777), "the host alone is not enough")
        host.send(["type": "hello", "v": 1, "extension": "2.4.2.1"])
        spin { link.peer(forApp: 777) != nil }
        XCTAssertNotNil(link.peer(forApp: 777)); XCTAssertNil(link.peer(forApp: 1))
        host.close()
    }

    func testARequestGetsItsReplyOrTheExtensionsError() throws {
        let host = try connected(), peer = try XCTUnwrap(link.peer(forApp: 777))
        var got: [WebLink.Reply] = []
        link.request(peer, "hints.move", ["direction": "up"]) { got.append($0) }
        let sent = try XCTUnwrap(host.next())
        XCTAssertEqual(sent["type"] as? String, "request"); XCTAssertEqual(sent["command"] as? String, "hints.move")
        XCTAssertEqual((sent["args"] as? [String: Any])?["direction"] as? String, "up")
        host.send(["type": "reply", "id": sent["id"]!, "ok": true, "result": ["moved": true]])
        spin { !got.isEmpty }
        XCTAssertEqual(try got.first?.get()["moved"] as? Bool, true)

        link.request(peer, "hints.open") { got.append($0) }
        let second = try XCTUnwrap(host.next())
        host.send(["type": "reply", "id": second["id"]!, "ok": false, "error": "no-tab"])
        spin { got.count == 2 }
        if case .failure(let f) = got[1] { XCTAssertEqual(f, .remote("no-tab")) } else { XCTFail("\(got[1])") }
        host.close()
    }

    func testSilenceTimesOutAndADisconnectFailsWhatIsPending() throws {
        let host = try connected(), peer = try XCTUnwrap(link.peer(forApp: 777))
        var got: [WebLink.Failure] = []
        link.request(peer, "a") { if case .failure(let f) = $0 { got.append(f) } }
        spin { got.count == 1 }
        XCTAssertEqual(got, [.timeout])
        link.request(peer, "b") { if case .failure(let f) = $0 { got.append(f) } }
        _ = host.next()
        host.close()
        spin { got.count == 2 }
        XCTAssertEqual(got, [.timeout, .disconnected]); XCTAssertNil(link.peers[peer])
        link.request(peer, "c") { if case .failure(let f) = $0 { got.append(f) } }
        XCTAssertEqual(got.last, .notConnected)
    }

    func testEventsAreDeliveredAndUnknownMessagesIgnored() throws {
        let host = try connected()
        var events: [String] = []
        link.onEvent = { _, name, _ in events.append(name) }
        host.send(["type": "something-newer"])
        host.send(["type": "event", "event": "hints.closed", "data": [:]])
        spin { !events.isEmpty }
        XCTAssertEqual(events, ["hints.closed"])
        host.close()
    }
}
