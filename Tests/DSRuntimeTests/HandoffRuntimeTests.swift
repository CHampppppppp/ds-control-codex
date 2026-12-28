import XCTest
import Foundation
import DSConfig
import DSProtocol
import HandoffProtocol
import PAL
@testable import DSRuntime

/// Multi-machine forwarding: the owner forwards input reports, the other
/// machine runs its own stack on a `remote` controller, and what that stack writes comes back to the owner.
/// XP-307: the runtime is shared, so these run on every system over an in-memory link (the real transports are
/// ds-padTests' HandoffTests on a Mac, WindowsPeerLinkTests on Windows).
private extension Handoff.Runtime {
    /// From the one computer these tests link.
    func receive(_ message:Handoff.Message) {receive(message,from:1)}
}

final class HandoffRuntimeTests:XCTestCase {
    private final class Wire:Handoff.Transport {
        /// One computer, over connection 1, unless a test gives several.
        var peer:String? {get {peers.first?.name} set {peers=newValue.map {[.init(connection:1,id:$0,name:$0)]} ?? []}}
        var peers:[Handoff.Peer]=[.init(connection:1,id:"Other Mac",name:"Other Mac")]
        var at:[String:String]=[:]
        var sent:[Handoff.Message]=[],to:[Int]=[]
        var stopped=false,problems:[String:Handoff.Problem]=[:]
        var deliver:((Handoff.Message)->Void)?
        func peer(at host:String)->Handoff.Peer? {peers.first {$0.id==at[host]}}
        /// HOP-WHEEL: the computers told, apart from what these tests follow.
        var told:[(list:[HandoffWire.Computer],entry:WheelSlot?,to:Int)]=[]
        func send(_ message:Handoff.Message,to connection:Int) {
            if case .computers(let list,let entry)=message {told.append((list,entry,connection));deliver?(message);return}
            sent.append(message);to.append(connection);deliver?(message)
        }
        func stop() {stopped=true}
    }
    private final class Box {
        var warps:[CGPoint]=[],switches:[Bool?]=[],forwarding:[Bool]=[],clock=10.0,released=0
        var written:[[UInt8]]=[],coils:[[Float]]=[],coilStops=0,microphone:[Bool]=[],speaker:[[Float]]=[],speakerStops=0
        var available=true,transport:ControllerTransport = .usb
        var soon:(@escaping ()->Void)->Void = {$0()}
        var waiting:[()->Void]=[]
    }
    private struct Rig {
        let runtime=Handoff.Runtime(),wire=Wire(),box=Box()
        init(edge:Handoff.Edge = .right) {
            let wire=wire,box=box
            runtime.makeLink={_,_ in wire}
            runtime.bounds={CGRect(x:0,y:0,width:1000,height:800)}
            runtime.warp={box.warps.append($0)}
            runtime.releaseLocal={box.released += 1};runtime.now={box.clock}
            runtime.soon={box.soon($0)}
            runtime.later={box.waiting.append($1)};runtime.entry={.downLeft}
            runtime.onSwitch={box.switches.append($0)}
            runtime.onForwarding={box.forwarding.append($0)}
            runtime.owner = .init(available:{box.available},transport:{box.transport},product:{0x0DF2},
                                  write:{box.written.append($0);return HIDCode.success},
                                  coils:{left,_ in box.coils.append(left);return true},stopCoils:{box.coilStops += 1},
                                  speaker:{box.speaker.append($0);return true},stopSpeaker:{box.speakerStops += 1},
                                  microphone:{box.microphone.append($0)})
            XCTAssertTrue(runtime.configure(passphrase:"correct horse",edge:edge))
        }
        /// Push the cursor against the right edge for long enough to be deliberate.
        func pushRight()->Bool {
            for _ in 0..<40 {box.clock += 0.01;if runtime.crossed(location:CGPoint(x:999,y:200),dx:12,dy:0) {return true}}
            return false
        }
    }

    /// The controller's report with Cross held, as it comes over USB (0x01) or Bluetooth (0x31, with its checksum).
    private static func crossReport(bluetooth:Bool)->HIDInputReport {
        var usb=[UInt8](repeating:0,count:64)
        usb[0]=1;usb[1]=128;usb[2]=128;usb[3]=128;usb[4]=128;usb[8]=8|0x20;usb[33]=0x80;usb[37]=0x80
        guard bluetooth else {return HIDInputReport(bytes:usb)}
        var packet=[UInt8](repeating:0,count:78)
        packet[0]=0x31;packet[1]=1
        packet.replaceSubrange(2..<65,with:usb[1..<64])
        let crc=CRC32.checksum(packet[..<74],continuing:CRC32.checksum([0xa1]))
        for index in 0..<4 {packet[74+index]=UInt8(truncatingIfNeeded:crc >> (index*8))}
        return HIDInputReport(reportID:0x31,bytes:packet,transport:.bluetooth)
    }

    func testOwnerForwardsInputAndWritesWhatTheOtherMacSendsBack() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        let report=HIDInputReport(bytes:[1]+[UInt8](repeating:128,count:63))
        XCTAssertFalse(runtime.forward(report)) // local: this Mac acts on it
        runtime.toggle()
        XCTAssertEqual(runtime.target,.remote);XCTAssertTrue(runtime.forwarding)
        XCTAssertEqual(rig.wire.sent,[.enter(transport:.usb,product:0x0DF2,at:nil)])
        XCTAssertEqual(box.switches,[true]);XCTAssertEqual(box.forwarding,[true]);XCTAssertEqual(box.released,1)
        XCTAssertTrue(runtime.forward(report))
        XCTAssertEqual(rig.wire.sent.last,.input(layout:.usb,reportID:1,bytes:report.bytes))
        // The other Mac's feedback is written here.
        runtime.receive(.output([2,0,4]));runtime.receive(.coils(left:[1],right:[0]));runtime.receive(.stopCoils)
        runtime.receive(.microphone(true))
        XCTAssertEqual(box.written,[[2,0,4]]);XCTAssertEqual(box.coils,[[1]]);XCTAssertEqual(box.coilStops,1);XCTAssertEqual(box.microphone,[true])
        XCTAssertTrue(runtime.forwardMicrophone(packet:[0x31,3]))
        runtime.forwardMicrophone(pcm:[0.5])
        XCTAssertEqual(rig.wire.sent.suffix(2),[.microphonePacket([0x31,3]),.microphonePCM([0.5])])
        // Input the other Mac sends is never acted on by the owner, and nothing it would only do as the owner.
        runtime.receive(.input(layout:.usb,reportID:1,bytes:[1]));runtime.receive(.enter(transport:.usb,product:0,at:nil))
        XCTAssertEqual(runtime.target,.controlled) // both asked at once: the newer request wins, and the owner lets go
        XCTAssertEqual(box.forwarding,[true,false]);XCTAssertEqual(box.microphone,[true,false])
    }
    /// The network stood still and hands over what it held: only the newest state goes to the controller, not each in turn.
    func testStateReportsThatCameTogetherAreWrittenAsTheNewest() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        var later:[()->Void]=[]
        box.soon={later.append($0)}
        func run() {let work=later;later=[];work.forEach {$0()}}
        func light(_ red:UInt8,flags:UInt8=0x0C)->[UInt8] {
            var report=[UInt8](repeating:0,count:63)
            report[0]=2;report[1]=flags;report[2]=4;report[45]=red
            return report
        }
        runtime.toggle()
        for red in 1...80 {runtime.receive(.output(light(UInt8(red))))}
        XCTAssertEqual(box.written,[]);run();XCTAssertEqual(box.written,[light(80)])
        runtime.receive(.output(light(1)));run()
        XCTAssertEqual(box.written.last,light(1))
        // One that sets something else does not stand for the one before it.
        box.written=[]
        runtime.receive(.output(light(2,flags:0xAC)));runtime.receive(.output(light(3)));run()
        XCTAssertEqual(box.written,[light(2,flags:0xAC),light(3)])
        // Control came home meanwhile: the controller is this computer's again.
        box.written=[]
        runtime.receive(.output(light(4)));runtime.home();run()
        XCTAssertEqual(box.written,[])
    }
    func testTheOtherMacGivesControlBackByActionOrEdgeAndTheOwnerStopsItsFeedback() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        runtime.toggle();runtime.receive(.microphone(true))
        runtime.receive(.back(nil))
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(rig.wire.sent.last,.leave)
        XCTAssertEqual(box.forwarding,[true,false]);XCTAssertEqual(box.microphone,[true,false]);XCTAssertGreaterThan(box.coilStops,0)
        XCTAssertEqual(box.switches,[true,false]);XCTAssertEqual(box.warps,[])
        XCTAssertFalse(runtime.forward(HIDInputReport(bytes:[1,2])))
        XCTAssertFalse(runtime.forwardMicrophone(packet:[0x31]))
        // After home, the other Mac's feedback is ignored.
        runtime.receive(.output([2]));XCTAssertEqual(box.written,[])

        XCTAssertTrue(rig.pushRight())
        XCTAssertEqual(rig.wire.sent.last,.enter(transport:.usb,product:0x0DF2,at:0.25))
        XCTAssertFalse(runtime.crossed(location:CGPoint(x:999,y:200),dx:999,dy:0)) // already away
        runtime.receive(.back(0.5)) // pushed back out over there: re-enters here at the same height
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(box.warps,[CGPoint(x:996,y:400)])
    }
    func testNothingIsSentWithoutAPeerOrAControllerAndControlComesHomeWhenEitherGoes() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        rig.wire.peer=nil
        runtime.toggle()
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(box.switches,[nil]);XCTAssertFalse(rig.pushRight())
        rig.wire.peer="Other Mac";box.available=false
        runtime.toggle();XCTAssertEqual(runtime.target,.local);XCTAssertEqual(box.switches,[nil,nil])
        XCTAssertEqual(rig.wire.sent,[])
        box.available=true;runtime.toggle();XCTAssertEqual(runtime.target,.remote)
        runtime.home() // what a controller disconnect calls
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(rig.wire.sent.last,.leave)
        runtime.home();XCTAssertEqual(rig.wire.sent.filter {$0 == .leave}.count,1)
        // Turning the feature off stops the link and refuses weak passphrases.
        XCTAssertFalse(runtime.configure(passphrase:"short",edge:.left));XCTAssertEqual(runtime.edge,.right)
        XCTAssertTrue(runtime.configure(passphrase:nil,edge:.left));XCTAssertFalse(rig.wire.stopped)
        XCTAssertTrue(runtime.configure(passphrase:"",edge:.left));XCTAssertTrue(rig.wire.stopped);XCTAssertEqual(runtime.status["enabled"] as? Bool,false)
    }
    /// The controlled side: the other Mac's controller is an HID endpoint of transport `remote`; its reports keep their
    /// layout; what is written to it goes back over the link; it disappears when control ends or the link drops.
    func testTheControlledMacSeesARemoteControllerThatComesAndGoesWithControl() {
        let rig=Rig(edge:.left),runtime=rig.runtime
        var matched:[HIDEndpoint]=[],removed:[UInt64]=[]
        XCTAssertEqual(runtime.pad.system.start({matched.append($0)},{removed.append($0)}),HIDCode.success)
        runtime.receive(.input(layout:.usb,reportID:1,bytes:[1])) // not entered: ignored, nothing to deliver to
        runtime.receive(.enter(transport:.bluetooth,product:0x0DF2,at:0.5))
        XCTAssertEqual(runtime.target,.controlled);XCTAssertEqual(rig.box.warps,[CGPoint(x:3,y:400)])
        guard let endpoint=matched.first else {return XCTFail("no remote controller")}
        XCTAssertTrue(endpoint.eligible);XCTAssertEqual(endpoint.link,.remote);XCTAssertEqual(endpoint.product,0x0DF2)
        XCTAssertEqual(runtime.pad.system.scan().map(\.id),[endpoint.id])
        XCTAssertEqual(runtime.status["controllerLink"] as? String,"bluetooth")
        var got:[HIDInputReport]=[]
        let cancel=endpoint.subscribeInput? {got.append($0)}
        runtime.receive(.input(layout:.bluetooth,reportID:0x31,bytes:[0x31,1,2]))
        XCTAssertEqual(got.map(\.bytes),[[0x31,1,2]]);XCTAssertEqual(got.first?.transport,.bluetooth);XCTAssertEqual(got.first?.reportID,0x31)
        XCTAssertEqual(endpoint.write([2,0,4]),HIDCode.success)
        XCTAssertEqual(endpoint.remote?.coils([1],[0]),true);endpoint.remote?.stopCoils()
        XCTAssertEqual(endpoint.remote?.microphone(true),HIDCode.success)
        XCTAssertEqual(rig.wire.sent,[.output([2,0,4]),.coils(left:[1],right:[0]),.stopCoils,.microphone(true)])
        // This Mac has no controller of its own to lend: the action asks the owner to take control back.
        runtime.toggle();XCTAssertEqual(rig.wire.sent.last,.back(nil));XCTAssertEqual(rig.box.switches,[])
        runtime.receive(.leave)
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(removed,[endpoint.id]);XCTAssertEqual(runtime.pad.system.scan().count,0)
        runtime.receive(.input(layout:.bluetooth,reportID:0x31,bytes:[0x31]));XCTAssertEqual(got.count,1)
        XCTAssertEqual(endpoint.write([2]),HIDCode.notReady)
        cancel?()
        // A dropped link ends control the same way.
        runtime.receive(.enter(transport:.usb,product:0x0CE6,at:nil));XCTAssertEqual(matched.count,2)
        rig.wire.peer=nil;(rig.wire as Handoff.Transport).stop()
        runtime.configure(passphrase:"",edge:.left)
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(removed.count,2)
    }
    /// HANDOFF-RADIO: AirDrop / Handoff's radio is held down exactly while one Mac drives the other, on both sides.
    func testThePeerToPeerRadioIsPausedOnlyWhileOneMacDrivesTheOther() {
        let rig=Rig(),runtime=rig.runtime
        var quiet:[Bool]=[]
        runtime.onQuietRadio={quiet.append($0)}
        runtime.toggle();XCTAssertEqual(runtime.target,.remote)
        runtime.receive(.back(nil));XCTAssertEqual(runtime.target,.local)
        XCTAssertEqual(quiet,[true,false])
        runtime.receive(.enter(transport:.bluetooth,product:0x0DF2,at:nil));XCTAssertEqual(runtime.target,.controlled)
        runtime.receive(.leave)
        XCTAssertEqual(quiet,[true,false,true,false]);XCTAssertFalse(runtime.quietRadio)
        rig.wire.peer=nil;runtime.toggle()   // no other Mac: nothing to drive, nothing paused
        XCTAssertEqual(quiet,[true,false,true,false])
    }
    // MARK: Several computers (HOP-MANY)

    private static func three(_ rig:Rig) {
        rig.wire.peers=[.init(connection:7,id:"found",name:"A found one"),.init(connection:5,id:"mini",name:"Mini"),.init(connection:6,id:"tower",name:"Tower")]
        rig.wire.at=["10.0.0.2":"tower","10.0.0.3":"mini"]
        XCTAssertTrue(rig.runtime.configure(passphrase:nil,edge:.right,host:"10.0.0.2,10.0.0.3,10.0.0.9"))
        rig.wire.sent=[];rig.wire.to=[]
    }
    /// The action goes round in the order of the addresses, then those only discovered, then home; an address nobody
    /// answers at is passed over. Each computer is told when it begins and ends, and only it is sent anything.
    func testTheActionGoesRoundEveryLinkedComputerAndHome() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        Self.three(rig)
        let enter=Handoff.Message.enter(transport:.usb,product:0x0DF2,at:nil)
        runtime.toggle();XCTAssertEqual(runtime.peer?.name,"Tower")
        runtime.receive(.microphone(true),from:6)
        runtime.receive(.back(nil),from:6) // Hop pressed again: over there, where the controller is
        XCTAssertEqual(runtime.peer?.name,"Mini");XCTAssertEqual(runtime.target,.remote);XCTAssertTrue(runtime.forwarding)
        XCTAssertEqual(box.microphone,[true,false],"the microphone the first one opened is closed")
        let report=HIDInputReport(bytes:[1]+[UInt8](repeating:128,count:63))
        XCTAssertTrue(runtime.forward(report))
        runtime.receive(.output([2]),from:6);XCTAssertEqual(box.written,[],"the one before writes to the controller no more")
        runtime.receive(.back(nil),from:6);XCTAssertEqual(runtime.peer?.name,"Mini","nor switches it")
        runtime.receive(.back(nil),from:5);XCTAssertEqual(runtime.peer?.name,"A found one")
        runtime.receive(.back(nil),from:7);XCTAssertEqual(runtime.target,.local);XCTAssertNil(runtime.peer)
        XCTAssertEqual(rig.wire.sent,[enter,.leave,enter,.input(layout:.usb,reportID:1,bytes:report.bytes),.leave,enter,.leave])
        XCTAssertEqual(rig.wire.to,[6,6,5,5,5,7,7])
        XCTAssertEqual(box.switches,[true,true,true,false]);XCTAssertEqual(box.forwarding,[true,false],"never this computer's in between")
    }
    func testTheEdgeGoesToTheFirstAndPushingBackComesHome() {
        let rig=Rig(),runtime=rig.runtime
        Self.three(rig)
        XCTAssertTrue(rig.pushRight());XCTAssertEqual(runtime.peer?.name,"Tower")
        runtime.receive(.back(0.5),from:6);XCTAssertEqual(runtime.target,.local)
    }
    func testAnotherComputerGoingAwayChangesNothingAndTheDrivenOneComesHome() {
        let rig=Rig(),runtime=rig.runtime
        Self.three(rig)
        runtime.toggle()
        rig.wire.peers.removeAll {$0.id == "mini"};runtime.linkChanged();XCTAssertTrue(runtime.forwarding)
        rig.wire.peers.removeAll {$0.id == "tower"};runtime.linkChanged();XCTAssertEqual(runtime.target,.local)
    }
    /// A third computer takes over the one that is driven, or the one that drives: whoever had it is told, and is not sent on
    /// to its next computer.
    func testTheNewestRequestTakesOverAndTheOneBeforeIsTold() {
        let rig=Rig(),runtime=rig.runtime
        Self.three(rig)
        let enter=Handoff.Message.enter(transport:.usb,product:0x0CE6,at:nil)
        runtime.receive(enter,from:5);runtime.receive(enter,from:6)
        XCTAssertEqual(runtime.target,.controlled);XCTAssertEqual(rig.wire.sent,[.leave]);XCTAssertEqual(rig.wire.to,[5])
        runtime.receive(.leave,from:5);XCTAssertEqual(runtime.target,.controlled,"the one before has no say")
        runtime.toggle();XCTAssertEqual(rig.wire.sent.last,.back(nil));XCTAssertEqual(rig.wire.to.last,6)
        runtime.receive(.leave,from:6);XCTAssertEqual(runtime.target,.local)
        runtime.toggle();XCTAssertEqual(runtime.peer?.name,"Tower")
        let sent=rig.wire.sent.count
        runtime.receive(.leave,from:6) // Tower was taken over by another computer
        XCTAssertEqual(runtime.target,.local);XCTAssertEqual(rig.wire.sent.count,sent);XCTAssertEqual(rig.box.switches,[true,false])
    }
    func testTheStatusTellsEveryAddressApartAndTheListIsChecked() {
        let rig=Rig(),runtime=rig.runtime
        Self.three(rig)
        rig.wire.problems=["10.0.0.9":.refused]
        let rows=runtime.status["hosts"] as? [[String:Any]] ?? []
        XCTAssertEqual(rows.map {$0["address"] as? String},["10.0.0.2","10.0.0.3","10.0.0.9"])
        XCTAssertEqual(rows.map {$0["peer"] as? String},["Tower","Mini",nil])
        XCTAssertEqual(rows.map {$0["problem"] as? String},[nil,nil,"refused"])
        XCTAssertTrue(runtime.status["problem"] is NSNull,"others are linked")
        XCTAssertEqual(runtime.status["peers"] as? [String],["Tower","Mini","A found one"])
        XCTAssertTrue(runtime.configure(passphrase:nil,edge:.right,host:"a,,b,a"));XCTAssertEqual(runtime.host,"a,b")
        XCTAssertFalse(runtime.configure(passphrase:nil,edge:.right,host:(0..<8).map {"h\($0)"}.joined(separator:",")))
        XCTAssertFalse(runtime.configure(passphrase:nil,edge:.right,host:"a, b"));XCTAssertEqual(runtime.host,"a,b")
    }
    // MARK: The wheel of computers (HOP-WHEEL)

    func testTheRoundIsClockwiseAndEveryComputerKeepsItsPlace() throws {
        let rig=Rig(),runtime=rig.runtime,store=LocalStore()
        runtime.restore(from:store);XCTAssertTrue(runtime.configure(passphrase:"correct horse",edge:.right))
        Self.three(rig);rig.wire.stopped=false;runtime.linkChanged()
        XCTAssertEqual(runtime.computers.map(\.computer.key),["","10.0.0.2","10.0.0.3","10.0.0.9","=A found one"])
        XCTAssertEqual(runtime.computers.map(\.computer.slot),[.up,.upRight,.downRight,.down,.downLeft])
        // Tower and Mini trade places: the round follows, the link is not dropped for it, and the addresses are stored that way.
        var all=runtime.computers.map(\.computer)
        all[1].slot = .downRight;all[2].slot = .upRight;all[2].name="书房";all[2].symbol="server"
        XCTAssertTrue(runtime.setComputers(all));XCTAssertFalse(rig.wire.stopped)
        XCTAssertEqual(runtime.host,"10.0.0.3,10.0.0.2,10.0.0.9");XCTAssertEqual(runtime.peers.map(\.id),["mini","tower","found"])
        let again=Handoff.Runtime();again.makeLink={_,_ in Wire()};again.restore(from:store)
        let mini=try XCTUnwrap(again.computers.map(\.computer).first {$0.key=="10.0.0.3"})
        XCTAssertEqual(mini,HopComputer(key:"10.0.0.3",name:"书房",symbol:"server",slot:.upRight,seen:"Mini"))
        // An IPv6 address stored by an older version is dropped; the computer keeps its name as one found on the network.
        store.set("fe80::1,10.0.0.2",forKey:"handoffHost");store.set(["fe80::1":["name":"书房","seen":"Mini"]],forKey:"handoffComputers")
        let four=Handoff.Runtime();four.makeLink={_,_ in let wire=Wire();wire.peers=[.init(connection:1,id:"mini",name:"Mini")];return wire}
        four.restore(from:store);XCTAssertTrue(four.configure(passphrase:"correct horse",edge:.right)) // this store keeps no passphrase
        XCTAssertEqual(four.host,"10.0.0.2");XCTAssertEqual(four.computers.first {$0.computer.isFound}?.computer.name,"书房")
        XCTAssertFalse(four.configure(passphrase:nil,edge:.right,host:"fe80::1"))
        // dsctl's list is the round it says; one more takes the next free place.
        XCTAssertTrue(runtime.configure(passphrase:nil,edge:.right,host:"10.0.0.2,10.0.0.3"))
        XCTAssertEqual(runtime.computers.map(\.computer.key).prefix(3),["","10.0.0.2","10.0.0.3"])
        // Not a list this can be: no own computer, one twice, a name too long, too many.
        let own=HopComputer(key:"")
        for bad in [[],[own,own],[own,.init(key:"a",name:String(repeating:"长",count:21))],[own,.init(key:"a,b")],[own]+(0..<8).map {.init(key:"h\($0)")}] {XCTAssertFalse(runtime.setComputers(bad))}
        XCTAssertEqual(HopComputer.arrange([own]+(0..<7).map {.init(key:"h\($0)")}).compactMap(\.slot),WheelSlot.allCases,"past six there are eight places")
    }
    func testGoingStraightToOneFromHereAndFromTheDrivenOne() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        Self.three(rig)
        runtime.go("");XCTAssertEqual(box.switches,[],"here already")
        runtime.go(nil);XCTAssertEqual(box.switches,[nil],"not linked");XCTAssertEqual(runtime.target,.local)
        runtime.go("mini");XCTAssertEqual(runtime.peer?.id,"mini")
        XCTAssertEqual(rig.wire.told.last?.to,5);XCTAssertEqual(rig.wire.told.last?.entry,.downLeft)
        XCTAssertEqual(rig.wire.told.last?.list.map(\.id),["","tower","mini",nil,"found"]);XCTAssertEqual(rig.wire.told.last?.list.map(\.here),[false,false,true,false,false])
        runtime.linkChanged();XCTAssertEqual(rig.wire.told.count,1,"nothing new to tell")
        runtime.receive(.go("tower"),from:5);XCTAssertEqual(runtime.peer?.id,"tower");XCTAssertTrue(runtime.forwarding)
        runtime.receive(.go("mini"),from:5);XCTAssertEqual(runtime.peer?.id,"tower","the one before has no say")
        runtime.receive(.go("gone"),from:6);XCTAssertEqual(runtime.peer?.id,"tower");XCTAssertEqual(box.switches.last,.some(nil))
        runtime.receive(.go(""),from:6);XCTAssertEqual(runtime.target,.local);XCTAssertEqual(box.switches.last,false)
    }
    func testTheDrivenComputerShowsTheDrivingOnesComputers() {
        let rig=Rig(),runtime=rig.runtime
        XCTAssertNil(runtime.wheel.lent);XCTAssertEqual(runtime.wheel.cells.count,2);XCTAssertNil(runtime.wheel.ids[.down])
        runtime.receive(.enter(transport:.usb,product:0x0DF2,at:nil))
        let list:[HandoffWire.Computer]=[.init(id:"",name:"MacBook",symbol:"house",slot:.up,here:false),.init(id:"me",name:"Mini",symbol:"laptop",slot:.upRight,here:true),
                                         .init(id:nil,name:"Tower",symbol:"server",slot:.down,here:false)]
        runtime.receive(.computers(list,entry:.downLeft))
        let wheel=runtime.wheel
        XCTAssertEqual(wheel.lent?.slot,.downLeft);XCTAssertEqual(wheel.ids,[.up:"",.upRight:"me"]);XCTAssertEqual(wheel.off,[.down]);XCTAssertEqual(wheel.cells[.down]?.symbol,"server")
        rig.wire.sent=[]
        runtime.go("me");XCTAssertEqual(rig.wire.sent,[],"here already")
        runtime.go("");XCTAssertEqual(rig.wire.sent,[.go("")])
        runtime.receive(.leave);XCTAssertNil(runtime.wheel.lent)
    }
    func testTheActionTwiceComesHomeAndOnceWaitsForIt() {
        let rig=Rig(),runtime=rig.runtime,box=rig.box
        runtime.press();XCTAssertEqual(runtime.target,.remote,"with one other computer it goes at once");runtime.home()
        Self.three(rig);box.switches=[]
        runtime.press();XCTAssertEqual(runtime.target,.local)
        runtime.letGo();XCTAssertEqual(runtime.peer?.id,"tower","L1 let go: nothing more is coming")
        box.waiting.forEach {$0()};XCTAssertEqual(runtime.peer?.id,"tower","and the wait that is over does nothing")
        runtime.press();box.waiting.last?();XCTAssertEqual(runtime.peer?.id,"mini")
        runtime.press();runtime.press();XCTAssertEqual(runtime.target,.local)
        runtime.press();runtime.press();XCTAssertEqual(box.switches,[true,true,false,nil],"home already")
        // Driven: the same, asked of the computer that drives this one.
        runtime.receive(.enter(transport:.usb,product:0x0DF2,at:nil),from:6)
        runtime.receive(.computers(["","a","b"].enumerated().map {.init(id:$1,name:$1,symbol:"laptop",slot:WheelSlot.allCases[$0],here:$1=="a")},entry:nil),from:6)
        rig.wire.sent=[]
        runtime.press();runtime.press();XCTAssertEqual(rig.wire.sent,[.go("")])
        runtime.press();runtime.letGo();XCTAssertEqual(rig.wire.sent,[.go(""),.back(nil)])
    }

    func testPushingBackOutOfTheControlledMacGivesControlBack() {
        let rig=Rig(edge:.left),runtime=rig.runtime
        runtime.receive(.enter(transport:.usb,product:0x0CE6,at:nil))
        var back=false
        for _ in 0..<40 where !back {rig.box.clock += 0.01;back=runtime.crossed(location:CGPoint(x:0,y:600),dx:-12,dy:0)}
        XCTAssertTrue(back);XCTAssertEqual(rig.wire.sent.last,.back(0.75))
        XCTAssertEqual(runtime.target,.controlled) // until the owner says leave
    }

    /// Two Macs end to end over an in-memory link, through the controlled Mac's real `HIDConnection`: USB and
    /// Bluetooth layouts, output reports and coils back to the owner, the microphone switch and its audio.
    func testTwoMacsForwardInputFeedbackAndMicrophoneForUSBAndBluetooth() {
        for transport in [ControllerTransport.usb,.bluetooth] {
            let owner=Rig(),other=Rig(edge:.left)
            owner.box.transport=transport
            let ownerRuntime=owner.runtime,otherRuntime=other.runtime
            owner.wire.deliver={[weak otherRuntime] in otherRuntime?.receive($0)}
            other.wire.deliver={[weak ownerRuntime] in ownerRuntime?.receive($0)}
            let connection=HIDConnection(system:other.runtime.pad.system)
            other.runtime.pad.connection={connection}
            var packets:[[UInt8]]=[],pcm:[[Float]]=[]
            connection.microphonePacket={packets.append($0)};connection.microphonePCM={pcm.append($0)}
            connection.start()
            owner.runtime.toggle()
            XCTAssertEqual(connection.devices,[Handoff.RemotePad.id],"\(transport)")
            XCTAssertTrue(connection.activate(Handoff.RemotePad.id));XCTAssertEqual(connection.transport,.remote)
            XCTAssertEqual(other.runtime.status["controllerLink"] as? String,transport.rawValue)
            var decoded:[PadFrame]=[]
            _=connection.subscribeInput {if let frame=PadFrame.decode($0,voiceButton:"touchpad") {decoded.append(frame)}}
            XCTAssertTrue(owner.runtime.forward(Self.crossReport(bluetooth:transport == .bluetooth)))
            XCTAssertEqual(decoded.last?.state.buttons.contains(.cross),true,"\(transport): the other Mac decodes the owner's report")
            // Output reports go back raw: the owner's sender adds the Bluetooth sequence and CRC.
            XCTAssertEqual(connection.send(PadOutput.blankReport()),HIDCode.success)
            XCTAssertEqual(owner.box.written,[PadOutput.blankReport()])
            XCTAssertTrue(connection.playCoils(left:[1,0],right:[0,1]) {_ in})
            XCTAssertEqual(owner.box.coils,[[1,0]])
            XCTAssertEqual(connection.beginCapture(),HIDCode.success);XCTAssertEqual(owner.box.microphone,[true])
            if transport == .bluetooth {XCTAssertTrue(owner.runtime.forwardMicrophone(packet:[0x31,3,7]))}
            else {owner.runtime.forwardMicrophone(pcm:[0,1])}
            XCTAssertEqual(packets,transport == .bluetooth ? [[0x31,3,7]]:[]);XCTAssertEqual(pcm,transport == .usb ? [[0,1]]:[])
            connection.endCapture();XCTAssertEqual(owner.box.microphone,[true,false])
            // TSK-REMIND-2: the controlled Mac owns the reminders; its voice plays on the owner's controller.
            XCTAssertTrue(other.runtime.speaker([1,-1]));XCTAssertEqual(owner.box.speaker,[[1,-1]])
            XCTAssertFalse(owner.runtime.speaker([1]),"only the controlled Mac sends a voice")
            other.runtime.stopSpeaker();XCTAssertEqual(owner.box.speakerStops,1)
            // Control back from the other Mac: the remote controller goes away there.
            other.runtime.toggle()
            XCTAssertEqual(owner.runtime.target,.local);XCTAssertEqual(other.runtime.target,.local)
            XCTAssertTrue(connection.devices.isEmpty);XCTAssertFalse(connection.ready)
            connection.stop()
        }
    }
    func testHandoffIsABindableMacroActionAndTheDefaultForL1Triangle() throws {
        XCTAssertEqual(Configuration.builtIn.macro["triangle"],.handoff)
        let data=try JSONSerialization.data(withJSONObject:["schemaVersion":1,"macro":["l3":"handoff"]])
        XCTAssertEqual(try Configuration.validated(data).macro["l3"],.handoff)
        // Design 11: one action list for every key, so a plain key can hand off too.
        let base=try JSONSerialization.data(withJSONObject:["schemaVersion":1,"base":["square":"handoff"]])
        XCTAssertEqual(try Configuration.validated(base).base["square"],.handoff)
        // HOP-WHEEL: the folder of computers is a droplet's, never a key's.
        func check(_ json:String) throws {_ = try Configuration.validated(Data(json.utf8))}
        XCTAssertThrowsError(try check(#"{"schemaVersion":1,"base":{"square":"computers"}}"#))
        XCTAssertNoThrow(try check(#"{"schemaVersion":1,"wheel":{"down":{"symbol":"monitor","name":"多机切换","action":"computers"}}}"#))
    }
}
