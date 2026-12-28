import XCTest
import CoreGraphics
import IOKit
import Network
import dnssd
@testable import ds_pad

private extension Handoff.Link {
    var peer:String? {peers.first?.name}
    var otherVersion:UInt8? {otherVersions[""]}
    func send(_ message:Handoff.Message) {for peer in peers {send(message,to:peer.connection)}}
}

/// Multi-Mac forwarding: the owner forwards input reports, the other
/// Mac runs its own stack on a `remote` controller, and what that stack writes comes back to the owner.
final class HandoffTests:XCTestCase {
    /// The right passphrase on another build: the link says so instead of searching forever.
    func testAPeerOnAnotherProtocolVersionIsReportedNotJoined() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_HANDOFF_NETWORK"]=="1","needs the local network; set DS_HANDOFF_NETWORK=1")
        // Same-host Bonjour peers need distinct listening ports. The production fixed port is per Mac.
        let phrase=UUID().uuidString
        let a=Handoff.Link(passphrase:phrase,name:"A",port:.any),b=Handoff.Link(passphrase:phrase,name:"B",version:Handoff.version-1,port:.any)
        a.start();b.start()
        defer {a.stop();b.stop()}
        let deadline=Date().addingTimeInterval(15)
        while (a.otherVersion==nil || b.otherVersion==nil),Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        XCTAssertEqual(a.otherVersion,Handoff.version-1);XCTAssertEqual(b.otherVersion,Handoff.version)
        XCTAssertNil(a.peer);XCTAssertNil(b.peer)
    }
    /// Two real links on this machine: discovery, the TLS-PSK handshake and framing, end to end.
    func testTwoLinksWithTheSamePassphraseFindEachOtherAndAStrangerCannotJoin() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_HANDOFF_NETWORK"]=="1","needs the local network; set DS_HANDOFF_NETWORK=1")
        let phrase=UUID().uuidString
        let a=Handoff.Link(passphrase:phrase,name:"A",port:.any),b=Handoff.Link(passphrase:phrase,name:"B",port:.any)
        let stranger=Handoff.Link(passphrase:"wrong passphrase!",name:"C",port:.any)
        var got:[Handoff.Message]=[]
        b.onMessage={message,_ in got.append(message)};a.onMessage={message,_ in got.append(message)}
        a.start();b.start();stranger.start()
        defer {a.stop();b.stop();stranger.stop()}
        let deadline=Date().addingTimeInterval(15)
        while (a.peer==nil || b.peer==nil),Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        XCTAssertEqual(a.peer,"B");XCTAssertEqual(b.peer,"A");XCTAssertNil(stranger.peer)
        a.send(.enter(transport:.usb,product:0x0CE6,at:0.5));b.send(.back(0.25))
        let later=Date().addingTimeInterval(5)
        while got.count<2,Date()<later {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        XCTAssertEqual(Set(got.map {"\($0)"}),["\(Handoff.Message.enter(transport:.usb,product:0x0CE6,at:0.5))","\(Handoff.Message.back(0.25))"])
        RunLoop.main.run(until:Date().addingTimeInterval(4));XCTAssertNil(stranger.peer)
    }
}

/// HOP-MANY: one computer linked with several at once, on this Mac.
final class HandoffManyTests:XCTestCase {
    func testThreeLinksWithTheSamePassphraseAllFindEachOther() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_HANDOFF_NETWORK"]=="1","needs the local network; set DS_HANDOFF_NETWORK=1")
        let phrase=UUID().uuidString,names=["A","B","C"]
        let links=names.map {Handoff.Link(passphrase:phrase,name:$0,port:.any)}
        links.forEach {$0.start()}
        defer {links.forEach {$0.stop()}}
        func all()->Bool {links.allSatisfy {$0.peers.count==2}}
        let deadline=Date().addingTimeInterval(20)
        while !all(),Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        XCTAssertEqual(links.map {$0.peers.map(\.name).sorted()},[["B","C"],["A","C"],["A","B"]])
        var got:[String]=[]
        for (name,link) in zip(names,links) {link.onMessage={message,_ in if message == .stopCoils {got.append(name)}}}
        links[0].send(.stopCoils,to:try XCTUnwrap(links[0].peers.first {$0.name=="C"}).connection)
        let later=Date().addingTimeInterval(1)
        while Date()<later {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        XCTAssertEqual(got,["C"],"only the one it was sent to")
    }
}

/// HANDOFF-RECONNECT: why two Macs do not link is told apart, a busy port is asked for again, and the page can start
/// the link again.
final class HandoffReconnectTests:XCTestCase {
    private final class Wire:Handoff.Transport {
        var peers:[Handoff.Peer]=[],problems:[String:Handoff.Problem]=[:],listening=true,stopped=false
        func send(_ message:Handoff.Message,to connection:Int) {}
        func stop() {stopped=true}
    }

    func testEachFailureNamesItsReason() {
        XCTAssertEqual(Handoff.Problem.of(.tls(-9846)),.passphrase, "the handshake fails: the passphrases differ")
        XCTAssertEqual(Handoff.Problem.of(.posix(.ECONNREFUSED)),.refused)
        for code in [POSIXErrorCode.ETIMEDOUT,.EHOSTUNREACH,.ENETUNREACH,.EHOSTDOWN] {XCTAssertEqual(Handoff.Problem.of(.posix(code)),.unreachable)}
        XCTAssertEqual(Handoff.Problem.of(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))),.denied)
        XCTAssertNil(Handoff.Problem.of(.posix(.EPERM)))
    }

    func testTheStatusCarriesTheReasonOnlyWhileThereIsNoLinkAndReconnectStartsAgain() {
        let runtime=Handoff.Runtime()
        var wires:[Wire]=[]
        runtime.makeLink={_,_ in let wire=Wire();wires.append(wire);return wire}
        XCTAssertFalse(runtime.reconnect(), "no passphrase: nothing to reconnect")
        XCTAssertTrue(runtime.configure(passphrase:"correct horse",edge:.right,host:"192.168.1.23"))
        wires[0].problems=["192.168.1.23":.passphrase];wires[0].listening=false
        XCTAssertEqual(runtime.status["problem"] as? String,"passphrase")
        XCTAssertEqual(runtime.status["listening"] as? Bool,false)
        wires[0].peers=[.init(connection:1,id:"b",name:"书房的 Mac")]
        XCTAssertTrue(runtime.status["problem"] is NSNull, "linked: no reason shown")
        XCTAssertTrue(runtime.reconnect())
        XCTAssertEqual(wires.count,2);XCTAssertTrue(wires[0].stopped);XCTAssertFalse(wires[1].stopped)
        XCTAssertEqual(runtime.host,"192.168.1.23", "the stored address is kept")
    }

    /// The failure seen on 2026-11-27: the restarted link asked for the port while it was still taken, failed with
    /// "Address already in use", and never listened again. Now the retry timer asks again until it gets it.
    func testABusyPortIsAskedForAgainUntilItIsFree() throws {
        // A plain socket holds the port, as the old listener did while it was letting go.
        let blocker=socket(AF_INET,SOCK_STREAM,0);XCTAssertGreaterThanOrEqual(blocker,0)
        var address=sockaddr_in();address.sin_family=sa_family_t(AF_INET);address.sin_len=UInt8(MemoryLayout<sockaddr_in>.size)
        let size=socklen_t(MemoryLayout<sockaddr_in>.size)
        XCTAssertEqual(withUnsafePointer(to:&address) {$0.withMemoryRebound(to:sockaddr.self,capacity:1) {Darwin.bind(blocker,$0,size)}},0)
        XCTAssertEqual(Darwin.listen(blocker,1),0)
        var length=size
        _=withUnsafeMutablePointer(to:&address) {$0.withMemoryRebound(to:sockaddr.self,capacity:1) {getsockname(blocker,$0,&length)}}
        let port=try XCTUnwrap(NWEndpoint.Port(rawValue:UInt16(bigEndian:address.sin_port)))
        let link=Handoff.Link(passphrase:"correct horse",name:"Test",port:port)
        link.retryEvery=0.1
        link.start();defer {link.stop()}
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        XCTAssertFalse(link.listening, "the port is taken")
        Darwin.close(blocker)
        let deadline=Date().addingTimeInterval(8)
        while !link.listening && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.1))}
        XCTAssertTrue(link.listening, "listening once the port is free")
    }
}
