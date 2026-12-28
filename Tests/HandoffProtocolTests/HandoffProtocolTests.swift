import XCTest
import DSBase
import Foundation
import PAL
@testable import HandoffProtocol

/// XP-115 (roadmap §7.2): the handoff protocol on every system. The frames are pinned in a fixture, so a Mac and a
/// Windows build encode and decode the same bytes; the session is driven over a stand-in PeerLink.
final class HandoffProtocolTests: XCTestCase {
    typealias Message = HandoffWire.Message
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/frames.json")

    /// One of every message. PCM samples are −1, 0 and 1: the only ones 16-bit PCM scaled by 32767 gives back exactly.
    static let messages: [(String, Message)] = [
        ("hello", .hello(version: 5, id: "5E0F", name: "书房的 Mac")),
        ("enter", .enter(transport: .bluetooth, product: 0x0CE6, at: 0.5)),
        ("enterNoPlace", .enter(transport: .usb, product: 0x0DF2, at: nil)),
        ("leave", .leave),
        ("back", .back(0.25)),
        ("backNoPlace", .back(nil)),
        ("input", .input(layout: .bluetooth, reportID: 0x31, bytes: [0x31, 0x00, 0x80, 0x7F, 0xFF])),
        ("output", .output([0x02, 0xFF, 0xF7, 0x00])),
        ("coils", .coils(left: [0, 1, -1, 1], right: [-1, 0, 0, 1])),
        ("stopCoils", .stopCoils),
        ("microphoneOn", .microphone(true)),
        ("microphoneOff", .microphone(false)),
        ("microphonePacket", .microphonePacket([0x31, 0x02, 0x10, 0x20])),
        ("microphonePCM", .microphonePCM([1, -1, 0])),
        ("speaker", .speaker([1, -1])),
        ("stopSpeaker", .stopSpeaker),
        ("computers", .computers([.init(id: "", name: "MacBook", symbol: "house", slot: .up, here: false), .init(id: "5E0F", name: "书房", symbol: "laptop", slot: .upRight, here: true),
                                  .init(id: nil, name: "Tower", symbol: "server", slot: .down, here: false)], entry: .downLeft)),
        ("go", .go("5E0F")),
    ]

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    private func bytes(_ hex: String) -> Data {
        Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! })
    }

    func testFramesMatchTheFixtureBothWays() throws {
        if ProcessInfo.processInfo.environment["DS_WRITE_HANDOFF_FRAMES"] == "1" {
            let rows = Self.messages.map { ["name": $0.0, "frame": hex($0.1.frame)] }
            try JSONSerialization.data(withJSONObject: ["frames": rows], options: [.prettyPrinted, .sortedKeys]).write(to: Self.fixture)
        }
        let rows = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(contentsOf: Self.fixture)) as? [String: Any])?["frames"] as? [[String: String]])
        XCTAssertEqual(rows.map { $0["name"] }, Self.messages.map(\.0))
        for (row, (name, message)) in zip(rows, Self.messages) {
            XCTAssertEqual(hex(message.frame), row["frame"], name)
            var framer = HandoffWire.Framer()
            XCTAssertEqual(framer.append(bytes(row["frame"]!)), [message], name)
        }
    }

    func testFramesSurviveArbitrarySplitsAndGarbagePoisonsTheStream() {
        let stream = Self.messages.reduce(Data()) { $0 + $1.1.frame }
        for size in [1, 3, 7, 64] {
            var framer = HandoffWire.Framer(), seen: [Message] = []
            for start in stride(from: 0, to: stream.count, by: size) { seen += framer.append(stream.subdata(in: start..<min(start + size, stream.count))) }
            XCTAssertEqual(seen, Self.messages.map(\.1), "chunks of \(size)")
        }
        var framer = HandoffWire.Framer()
        XCTAssertEqual(framer.append(Data([0, 0, 0, 2, 99, 0])), [])   // an unknown kind
        XCTAssertTrue(framer.broken)
        XCTAssertEqual(framer.append(Message.leave.frame), [])          // poisoned for good
        var huge = HandoffWire.Framer()
        XCTAssertEqual(huge.append(Data([0x7F, 0xFF, 0xFF, 0xFF])), [])
        XCTAssertTrue(huge.broken)
        // Empty length, oversize, a bad edge fraction, a non-empty leave, a short coil body, computers that are no list.
        for bad in [Data([0, 0, 0, 0]), Data([0xff, 0xff, 0xff, 0xff]), Data([0, 0, 0, 9, 3]) + Data(repeating: 0xff, count: 8),
                    Data([0, 0, 0, 2, 2, 1]), Data([0, 0, 0, 5, 6, 0, 0, 0, 9]), Data([0, 0, 0, 3, 13, 0x7b, 0x7d])] {
            var framer = HandoffWire.Framer()
            XCTAssertEqual(framer.append(bad), []); XCTAssertTrue(framer.broken)
        }
    }

    /// The pre-shared key: HMAC-SHA256 keyed by the passphrase (what CryptoKit gave on the Mac; pinned).
    func testThePreSharedKeyIsPinned() {
        XCTAssertEqual(hex(HandoffWire.secret(passphrase: "correct horse battery")),
                       "92dc10f9f3a8f742534fc56c3692e63b3d82b0c784ef883a10fda9078d2a4dc0")
        let settings = HandoffWire.settings(passphrase: "correct horse battery", hosts: ["10.0.0.2"])
        XCTAssertEqual(settings.hosts, ["10.0.0.2"])
        XCTAssertEqual(settings.port, 47800)
        XCTAssertEqual(settings.cipherSuite, 0x00A8)
        XCTAssertEqual(settings.identity, Data("ds-control".utf8))
    }

    func testTheEdgePushNeedsADeliberatePush() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        var push = HandoffWire.EdgePush(), clock = 10.0, crossed: Double?
        for _ in 0..<40 where crossed == nil {
            clock += 0.01
            crossed = push.feed(edge: .right, location: CGPoint(x: 999, y: 200), dx: 12, dy: 0, bounds: bounds, at: clock)
        }
        XCTAssertEqual(crossed, 0.25)
        XCTAssertNil(push.feed(edge: .left, location: CGPoint(x: 999, y: 200), dx: 12, dy: 0, bounds: bounds, at: clock + 0.01))
        XCTAssertEqual(HandoffWire.EdgePush.entry(edge: .left, fraction: 0.25, bounds: bounds), CGPoint(x: 3, y: 200))
        XCTAssertNil(HandoffWire.EdgePush.entry(edge: .none, fraction: 0.5, bounds: bounds))
        XCTAssertEqual(HandoffWire.EdgePush.entry(edge: .bottom, fraction: 0.5, bounds: bounds), CGPoint(x: 500, y: 796))
        // Flung into the edge: far enough, but not for long enough.
        var fling = HandoffWire.EdgePush()
        XCTAssertNil(fling.feed(edge: .right, location: CGPoint(x: 999, y: 200), dx: 400, dy: 0, bounds: bounds, at: 1))
        // Sliding along the edge, moving away, or being elsewhere never counts.
        var other = HandoffWire.EdgePush()
        for step in 0..<100 {
            let now = 2 + Double(step) * 0.01
            XCTAssertNil(other.feed(edge: .right, location: CGPoint(x: 999, y: 200), dx: 0, dy: 30, bounds: bounds, at: now))
            XCTAssertNil(other.feed(edge: .right, location: CGPoint(x: 999, y: 200), dx: -30, dy: 0, bounds: bounds, at: now))
            XCTAssertNil(other.feed(edge: .right, location: CGPoint(x: 500, y: 200), dx: 30, dy: 0, bounds: bounds, at: now))
            XCTAssertNil(other.feed(edge: .none, location: CGPoint(x: 999, y: 200), dx: 30, dy: 0, bounds: bounds, at: now))
        }
        // A pause starts the gesture over.
        var paused = HandoffWire.EdgePush(), crossing: Double?
        for step in 0..<20 where crossing == nil { crossing = paused.feed(edge: .right, location: CGPoint(x: 999, y: 200), dx: 10, dy: 0, bounds: bounds, at: 10 + Double(step) * 0.01) }
        XCTAssertNil(crossing)
        for step in 0..<40 where crossing == nil { crossing = paused.feed(edge: .right, location: CGPoint(x: 999, y: 200), dx: 10, dy: 0, bounds: bounds, at: 20 + Double(step) * 0.01) }
        XCTAssertEqual(crossing, 0.25)
    }

    // MARK: the session

    /// Connections by number, as the transport gives them.
    final class Wire: PeerLink {
        let id: String
        var onConnected: (Int, String?, String?) -> Void = { _, _, _ in }, onBytes: (Int, Data) -> Void = { _, _ in }
        var onDisconnected: (Int) -> Void = { _ in }, onState: () -> Void = {}
        var listening = true, problems: [String: PeerProblem] = [:], linked: Set<String> = []
        var open: Set<Int> = [], sent: [Data] = [], started = false, stopped = false, disconnects: [Int] = []
        init(id: String = "a") { self.id = id }
        func start() { started = true }
        func send(_ bytes: Data, to connection: Int) { sent.append(bytes) }
        func disconnect(_ connection: Int) { guard open.remove(connection) != nil else { return }; disconnects.append(connection); onDisconnected(connection) }
        func stop() { stopped = true }
        func connect(_ connection: Int = 1, address: String? = nil, dialled: String? = nil) { open.insert(connection); onConnected(connection, address, dialled) }
        func receive(_ message: Message, _ connection: Int = 1) { onBytes(connection, message.frame) }
        func hello(_ connection: Int = 1, id: String = "b", name: String = "B", version: UInt8 = HandoffWire.version) { receive(.hello(version: version, id: id, name: name), connection) }
    }

    func testAPeerIsLinkedOnlyAfterHelloWithTheSameVersion() {
        let wire = Wire(), session = HandoffWire.Session(link: wire, name: "A")
        var got: [Message] = [], changes = 0
        session.onMessage = { message, _ in got.append(message) }; session.onPeer = { changes += 1 }
        session.start()
        XCTAssertTrue(wire.started)
        session.send(.leave, to: 1)
        XCTAssertEqual(wire.sent, [], "nothing goes out without a connection")
        wire.problems = ["": .passphrase]
        wire.connect()
        XCTAssertEqual(wire.sent, [Message.hello(version: HandoffWire.version, id: "a", name: "A").frame])
        wire.receive(.leave)
        XCTAssertEqual(got, [], "nothing counts before the hello")
        wire.hello()
        XCTAssertEqual(session.peers, [.init(connection: 1, id: "b", name: "B")])
        XCTAssertEqual(session.problems, [:], "a linked peer clears the reason")
        wire.onBytes(1, Message.back(0.5).frame + Message.leave.frame)
        XCTAssertEqual(got, [.back(0.5), .leave])
        wire.disconnect(1)
        XCTAssertEqual(session.peers, [])
        XCTAssertEqual(changes, 2)
    }

    func testAnotherVersionIsReportedAndDropped() {
        let wire = Wire(), session = HandoffWire.Session(link: wire, name: "A", hosts: ["10.0.0.2"])
        wire.connect(dialled: "10.0.0.2")
        wire.onBytes(1, Data([0, 0, 0, 3, 0, HandoffWire.version - 1, 66]))      // an older hello: the version, then the name
        XCTAssertEqual(session.otherVersions, ["10.0.0.2": HandoffWire.version - 1])
        XCTAssertEqual(session.peers, [])
        XCTAssertEqual(wire.disconnects, [1])
        // The next connection with the right version clears it.
        wire.connect(2, dialled: "10.0.0.2"); wire.hello(2)
        XCTAssertEqual(session.otherVersions, [:])
        XCTAssertEqual(session.peer(at: "10.0.0.2")?.name, "B")
    }

    func testGarbageDropsTheConnectionAndAFreshOneStartsClean() {
        let wire = Wire(), session = HandoffWire.Session(link: wire, name: "A")
        wire.connect(); wire.hello()
        wire.onBytes(1, Data([0, 0, 0, 1, 200]))
        XCTAssertEqual(wire.disconnects, [1])
        XCTAssertEqual(session.peers, [])
        var got: [Message] = []
        session.onMessage = { message, _ in got.append(message) }
        wire.connect(2); wire.hello(2); wire.receive(.stopCoils, 2)
        XCTAssertEqual(got, [.stopCoils], "a new connection gets a new framer")
    }

    // MARK: several computers (HOP-MANY)

    /// Each is a peer of its own; one that breaks takes no other with it; what is linked is not dialled again, whichever
    /// way it was reached.
    func testSeveralComputersAreLinkedSideBySide() {
        let wire = Wire(), session = HandoffWire.Session(link: wire, name: "A", hosts: ["10.0.0.2", "10.0.0.3", "10.0.0.4"])
        wire.connect(1, dialled: "10.0.0.2"); wire.hello(1, id: "b", name: "B")
        wire.connect(2, address: "10.0.0.3"); wire.hello(2, id: "c", name: "C")
        XCTAssertEqual(session.peers.map(\.name), ["B", "C"])
        XCTAssertEqual(session.peer(at: "10.0.0.3")?.name, "C", "it dialled here from the typed address")
        XCTAssertNil(session.peer(at: "10.0.0.4"))
        XCTAssertEqual(wire.linked, ["a", "b", "c", "10.0.0.2", "10.0.0.3"])
        var from: [Int] = []
        session.onMessage = { from.append($1) }
        wire.receive(.leave, 2); wire.receive(.leave, 1)
        XCTAssertEqual(from, [2, 1])
        wire.onBytes(1, Data([0, 0, 0, 1, 200]))
        XCTAssertEqual(session.peers.map(\.name), ["C"])
        XCTAssertEqual(wire.linked, ["a", "c", "10.0.0.3"])
        // The same computer comes back by discovery: its typed address is known to be it.
        wire.connect(3); wire.hello(3, id: "b", name: "B")
        XCTAssertEqual(session.peer(at: "10.0.0.2")?.name, "B")
    }

    /// Two connections with one computer (discovered and typed, or dialled from both ends): one of the two sides lets one
    /// go, the new one, or the old one once it has been quiet, as when the other computer lost it and dialled again.
    func testAComputerReachedTwiceCountsOnce() {
        for (own, quiet, dropped) in [("a", 1.0, [2]), ("a", 3.0, [1]), ("z", 1.0, []), ("z", 3.0, [])] as [(String, Double, [Int])] {
            var clock = 10.0
            let wire = Wire(id: own), session = HandoffWire.Session(link: wire, name: "A", now: { clock })
            var least = 1
            wire.connect(1); wire.hello(1)
            session.onPeer = { least = min(least, session.peers.count) }
            clock += quiet
            wire.connect(2); wire.hello(2)
            XCTAssertEqual(wire.disconnects, dropped, "\(own) \(quiet)")
            XCTAssertEqual(session.peers.count, 1); XCTAssertEqual(least, 1, "never without it in between")
            XCTAssertEqual(session.peers.first?.connection, dropped == [2] ? 1 : 2)
        }
    }

    func testThisComputersOwnAddressIsNotAnotherComputer() {
        let wire = Wire(), session = HandoffWire.Session(link: wire, name: "A", hosts: ["10.0.0.1"])
        wire.connect(1, dialled: "10.0.0.1"); wire.hello(1, id: "a", name: "A")
        XCTAssertEqual(session.peers, []); XCTAssertEqual(wire.disconnects, [1])
        XCTAssertTrue(wire.linked.contains("10.0.0.1"), "not dialled again")
    }

    /// One that is switched off never keeps the others waiting, and with many of them each gets its turn.
    func testEveryComputerIsDialledByItself() {
        var dials = PeerDials()
        XCTAssertEqual(dials.next(["x", "y", "y"], linked: []).map(\.name), ["x", "y"])
        dials.end("y")
        let again = dials.next(["x", "y"], linked: [])
        XCTAssertEqual(again.map(\.name), ["y"], "x is still being tried"); XCTAssertEqual(again.first?.turn, 1)
        dials.end("x"); dials.end("y")
        XCTAssertEqual(dials.next(["x", "y"], linked: ["y"]).map(\.name), ["x"])
        var many = PeerDials()
        let names = (0..<12).map { "h\($0)" }
        let first = many.next(names, linked: []).map(\.name)
        XCTAssertEqual(first, Array(names.prefix(PeerDials.atOnce)))
        XCTAssertTrue(many.next(names, linked: []).isEmpty)
        first.forEach { many.end($0) }
        XCTAssertEqual(many.next(names, linked: []).map(\.name).prefix(4), ["h8", "h9", "h10", "h11"])
    }
}
