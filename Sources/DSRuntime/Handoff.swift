// XP-307: the handoff runtime, shared by every system (it was Sources/ds-pad/Handoff.swift, moved with its behaviour
// kept): who the controller drives, the remote controller the other side sees, what the owner does for it. What it
// needs of the system (the transport, the cursor, the screens, this machine's name and addresses, the controller) is
// `Handoff.system`, given by the app (ds-pad's Handoff+Mac.swift on a Mac).
import DSBase
import DSConfig
import DSProtocol
import Foundation
import HandoffProtocol
import PAL

/// One controller, two or more computers.
///
/// The Mac the controller is connected to (the owner) stays its only HID writer. While the *other* Mac is the
/// target, the owner sends every input report as it came; the other Mac sees a controller of transport `remote`
/// (`RemotePad`) and runs its own whole stack on it, with its own settings. What that stack writes back — complete
/// output reports, voice-coil PCM, the microphone switch — goes to the owner, which writes it to the controller.
/// Microphone audio goes the other way: Bluetooth microphone reports as they came, or 48 kHz PCM from USB.
///
/// Two gestures drive the switch: a bindable controller action, and pushing the cursor through the screen edge
/// that faces the other Mac. On the controlled Mac the same gestures, from its own settings, send control back.
///
/// With several computers the action goes round: here, each linked one in the order of the page's addresses, here again.
/// The edge goes to the first of them, and pushing back always comes home.
///
/// HOP-WHEEL: each computer has a place on a wheel, and the round is clockwise on it. From
/// the skill wheel the controller goes straight to one of them (`go`), also while another one is driven: that one is told the
/// computers (`.computers`) and asks for the one chosen (`.go`). The action pressed twice comes straight home.
package enum Handoff {
    package typealias Edge=HandoffWire.Edge
    /// Both Macs must run the same protocol; older ones cannot even complete the handshake (the key differs).
    package static let version:UInt8=HandoffWire.version

    // XP-115: the protocol is HandoffProtocol's (shared by every system), under the names the App and its tests use.
    package typealias Message=HandoffWire.Message
    package typealias Framer=HandoffWire.Framer
    package typealias EdgePush=HandoffWire.EdgePush

    package typealias Peer=HandoffWire.Peer
    /// The wire. Tests substitute it; the runtime only needs these.
    package protocol Transport:AnyObject {
        /// The linked computers.
        var peers:[Peer] {get}
        func peer(at host:String)->Peer?
        /// The one at the other end of a connection.
        func peer(on connection:PeerConnectionID)->Peer?
        func send(_ message:Message,to connection:PeerConnectionID)
        func stop()
        /// By typed address, "" for the others: the other Mac answers with another protocol version.
        var otherVersions:[String:UInt8] {get}
        /// HANDOFF-RECONNECT: by the same names, why the last try did not link (`Problem`).
        var problems:[String:Problem] {get}
        /// The other Mac can dial this one: the listener holds its port.
        var listening:Bool {get}
    }
    /// HANDOFF-RECONNECT: what the page tells the person when the two Macs do not link (PAL's, XP-115).
    package typealias Problem=PeerProblem

    /// The controlled Mac's view of the controller on the other Mac: an HID system with at most one endpoint, of
    /// transport `remote`. `HIDConnection` and everything above it treat it as any other controller.
    package final class RemotePad {
        package static let id:UInt64=0x5244_5350_4144 // never an IORegistry entry ID
        private var matched:((HIDEndpoint)->Void)?,removed:((UInt64)->Void)?
        package private(set) var endpoint:HIDEndpoint?
        /// The controller's real link on the other Mac, for display.
        package private(set) var link:ControllerTransport?
        private var receivers:[Int:(HIDInputReport)->Void]=[:],next=0
        package var send:(Message)->Void = {_ in}
        /// This system's connection, which plays the other side's microphone audio.
        package var connection:()->HIDConnection? = {Handoff.system.connection()}

        package var system:HIDSystem {
            HIDSystem(start:{[weak self] matched,removed in self?.matched=matched;self?.removed=removed;return HIDCode.success},
                      scan:{[weak self] in self?.endpoint.map {[$0]} ?? []},
                      stop:{[weak self] in self?.matched=nil;self?.removed=nil})
        }
        package func attach(transport:ControllerTransport,product:UInt16) {
            detach()
            let endpoint=HIDEndpoint(id:Self.id,vendor:0x054C,product:Int(product),transport:ControllerTransport.remote.rawValue,usagePage:1,usage:5) {[weak self] report in
                guard let self,self.endpoint != nil else {return HIDCode.notReady}
                self.send(.output(report));return HIDCode.success
            }
            endpoint.subscribeInput={[weak self] receive in
                guard let self else {return {}}
                self.next += 1;let key=self.next;self.receivers[key]=receive
                return {[weak self] in self?.receivers[key]=nil}
            }
            endpoint.remote = .init(coils:{[weak self] left,right in self?.send(.coils(left:left,right:right));return self != nil},
                                    stopCoils:{[weak self] in self?.send(.stopCoils)},
                                    microphone:{[weak self] on in self?.send(.microphone(on));return HIDCode.success})
            self.endpoint=endpoint;link=transport
            matched?(endpoint)
        }
        package func detach() {
            guard endpoint != nil else {return}
            endpoint=nil;link=nil;receivers=[:]
            removed?(Self.id)
        }
        package func deliver(layout:ControllerTransport,reportID:UInt8,bytes:[UInt8]) {
            guard endpoint != nil else {return}
            let report=HIDInputReport(reportID:UInt32(reportID),bytes:bytes,transport:layout)
            for receive in receivers.values {receive(report)}
        }
        package func microphone(packet:[UInt8]) {if endpoint != nil {connection()?.remoteMicrophone(packet:packet)}}
        package func microphone(pcm:[Float]) {if endpoint != nil {connection()?.remoteMicrophone(pcm:pcm)}}
    }

    /// What the owner does for the other Mac. Each part does nothing until this system's wiring gives it
    /// (`Handoff.system.owner`); tests replace them.
    package struct Owner {
        /// A controller is connected here and this machine can lend it.
        package var available:()->Bool
        package var transport:()->ControllerTransport?
        package var product:()->UInt16
        package var write:([UInt8])->HIDResult
        package var coils:([Float],[Float])->Bool
        package var stopCoils:()->Void
        /// The other machine's reminder voice, on this machine's controller speaker (TSK-REMIND-2).
        package var speaker:([Float])->Bool
        package var stopSpeaker:()->Void
        package var microphone:(Bool)->Void
        package init(available:@escaping ()->Bool = {false},transport:@escaping ()->ControllerTransport? = {nil},product:@escaping ()->UInt16 = {0x0CE6},
                     write:@escaping ([UInt8])->HIDResult = {_ in HIDCode.notReady},coils:@escaping ([Float],[Float])->Bool = {_,_ in false},
                     stopCoils:@escaping ()->Void = {},speaker:@escaping ([Float])->Bool = {_ in false},stopSpeaker:@escaping ()->Void = {},
                     microphone:@escaping (Bool)->Void = {_ in}) {
            self.available=available;self.transport=transport;self.product=product;self.write=write;self.coils=coils
            self.stopCoils=stopCoils;self.speaker=speaker;self.stopSpeaker=stopSpeaker;self.microphone=microphone
        }
    }

    /// XP-307: what the handoff needs of this system. Each part does nothing until the app gives it (on a Mac,
    /// `Handoff.thisMac`); a runtime reads it when it needs it, so the order of startup does not matter.
    package struct System {
        /// The transport for these settings (MacPeerLink, WindowsPeerLink); nil: no link on this system.
        package var peerLink:(PeerLinkSettings)->PeerLink? = {_ in nil}
        /// This machine's name, as the other one shows it.
        package var name:()->String = {"DS Control"}
        /// The screens' union, in the coordinates the cursor moves in.
        package var bounds:()->CGRect = {.zero}
        package var warp:(CGPoint)->Void = {_ in}
        package var releaseMouseButtons:()->Void = {}
        /// This machine's own IPv4 addresses on real network interfaces, for typing into the other one.
        package var addresses:()->[String] = {[]}
        private var ownOwner:Owner?
        /// This system's owner (`Handoff.system.owner`) until one is set here.
        package var owner:Owner {get {ownOwner ?? Handoff.system.owner} set {ownOwner=newValue}}
        /// The connection that plays the other side's microphone audio here.
        package var connection:()->HIDConnection? = {nil}
        package init() {}
    }
    package static var system=System()

    /// The session over this system's PeerLink: what the runtime links through.
    package final class SessionLink:Transport {
        package let session:HandoffWire.Session
        package var peers:[Peer] {session.peers}
        package func peer(at host:String)->Peer? {session.peer(at:host)}
        package func peer(on connection:PeerConnectionID)->Peer? {session.peer(on:connection)}
        package var otherVersions:[String:UInt8] {session.otherVersions}
        package var problems:[String:Problem] {session.problems}
        package var listening:Bool {session.listening}
        package var onMessage:(Message,PeerConnectionID)->Void {get {session.onMessage} set {session.onMessage=newValue}}
        package var onPeer:()->Void {get {session.onPeer} set {session.onPeer=newValue}}
        package init(link:PeerLink,name:String,hosts:[String]=[],version:UInt8=Handoff.version) {session=HandoffWire.Session(link:link,name:name,hosts:hosts,version:version)}
        package func start() {session.start()}
        package func stop() {session.stop()}
        package func send(_ message:Message,to connection:PeerConnectionID) {session.send(message,to:connection)}
    }
    /// No transport on this system: never linked, never listening.
    private final class NoLink:Transport {
        var peers:[Peer] {[]}
        var listening:Bool {false}
        func send(_ message:Message,to connection:PeerConnectionID) {}
        func stop() {}
    }

    /// Main-queue state: who the controller is driving, and whether the peer is driving this Mac.
    package final class Runtime {
        package enum Target:String {case local,remote,controlled}
        package private(set) var target=Target.local {didSet {waiting=nil;drawn=nil;radioChanged()}}
        package private(set) var edge=Edge.none
        package private(set) var enabled=false
        private var link:Transport?
        /// The connection to the computer this one drives, or is driven by; nil while the controller is here.
        private var active:PeerConnectionID?
        private var push=EdgePush()
        private var defaults: SettingsDefaults?
        private var microphoneOn=false
        package let pad=RemotePad()
        private var ownOwner:Owner?
        /// This system's owner (`Handoff.system.owner`) until one is set here.
        package var owner:Owner {get {ownOwner ?? Handoff.system.owner} set {ownOwner=newValue}}
        // Operating-system boundaries; tests replace them.
        /// The other computers' addresses as they are stored: joined by commas, in the order the action goes round.
        package private(set) var host="" {didSet {drawn=nil}}
        package var hosts:[String] {Self.hosts(host)}
        package static let mostHosts=HopComputer.most-1
        /// HOP-WHEEL: name, symbol and place of each computer, by `HopComputer.key`, as stored.
        private var records:[String:HopComputer]=[:] {didSet {drawn=nil}}
        package static func hosts(_ text:String)->[String] {
            text.split(separator:",").map(String.init).reduce(into:[]) {if !$0.contains($1) {$0.append($1)}}
        }
        package var makeLink:(String,Runtime)->Transport = {passphrase,runtime in
            guard let transport=Handoff.system.peerLink(HandoffWire.settings(passphrase:passphrase,hosts:runtime.hosts)) else {return NoLink()}
            let link=SessionLink(link:transport,name:Handoff.system.name(),hosts:runtime.hosts)
            link.onMessage={[weak runtime] in runtime?.receive($0,from:$1)}
            link.onPeer={[weak runtime] in runtime?.linkChanged()}
            link.start();return link
        }
        package var bounds:()->CGRect = {Handoff.system.bounds()}
        package var warp:(CGPoint)->Void = {Handoff.system.warp($0)}
        package var releaseLocal:()->Void = {Handoff.system.releaseMouseButtons()}
        package var now:()->Double = {AppEngine.clock.now}
        /// Runs soon on the engine, after what has already arrived.
        package var soon:(@escaping ()->Void)->Void = {AppEngine.loop.post($0)}
        /// `true` when control moved to the other Mac, `false` when it came home, `nil` when a switch was refused.
        package var onSwitch:(Bool?)->Void = {_ in}
        /// The owner's connection runtime stops or resumes acting on the controller (`ConnectionRuntime.forwardingChanged`).
        package var onForwarding:(Bool)->Void = {_ in}
        /// HANDOFF-RADIO: `true` while this Mac drives the other one or is driven by it — AirDrop / Handoff's
        /// peer-to-peer radio must stay down then (`AudioHelper.quietRadio`); `false` when control is home.
        package var onQuietRadio:(Bool)->Void = {_ in}
        package private(set) var quietRadio=false
        private func radioChanged() {
            let quiet=target != .local && peer != nil
            guard quiet != quietRadio else {return}
            quietRadio=quiet;onQuietRadio(quiet)
        }

        package init() {pad.send={[weak self] in self?.tell($0)}}

        /// The linked computers in the order the action goes round: as their addresses are listed, then those only discovered.
        package var peers:[Peer] {
            guard let link else {return []}
            let round=computers.compactMap {$0.peer?.id}
            func place(_ peer:Peer)->Int {round.firstIndex(of:peer.id) ?? round.count}
            return link.peers.sorted {(place($0),$0.name,$0.id)<(place($1),$1.name,$1.id)}
        }
        /// HOP-WHEEL: every computer of the round on its place, this one first and then clockwise, with its link: those with an
        /// address, then those only found on the network, by name.
        package var computers:[(computer:HopComputer,peer:Peer?)] {
            var all=[records[HopComputer.own] ?? HopComputer(key:HopComputer.own)]
            var peers:[String:Peer]=[:]
            for host in hosts {
                all.append(records[host] ?? HopComputer(key:host));peers[host]=link?.peer(at:host)
            }
            let listed=Set(peers.values.map(\.id))
            for peer in (link?.peers ?? []).filter({!listed.contains($0.id)}).sorted(by:{($0.name,$0.id)<($1.name,$1.id)}) {
                var key="="+peer.name
                while peers[key] != nil {key += "'"}
                all.append(records[key] ?? HopComputer(key:key));peers[key]=peer
            }
            return HopComputer.arrange(all).map {($0,peers[$0.key])}
        }
        /// The page's and dsctl's change: all of them, this one included, in any order. What they are called, their symbols and
        /// places are kept, and the addresses are stored in the order they go round. `false`: not a list this can be.
        @discardableResult package func setComputers(_ all:[HopComputer])->Bool {
            let addresses=all.filter {!$0.isOwn && !$0.isFound}.map(\.key)
            guard all.filter(\.isOwn).count==1,all.count<=HopComputer.most,Set(all.map(\.key)).count==all.count,
                  all.allSatisfy({c in c.name.map(HopComputer.validName) ?? true && c.symbol.map(WheelSymbols.names.contains) ?? true}),
                  !addresses.contains(where:{$0.contains(",")}),Self.valid(host:addresses.joined(separator:",")),!addresses.contains(where:Self.addresses().contains) else {return false}
            let placed=HopComputer.arrange(all)
            records=Dictionary(uniqueKeysWithValues:placed.map {c in var c=c;c.seen=c.seen ?? records[c.key]?.seen;return (c.key,c)})
            store(hosts:placed.filter {!$0.isOwn && !$0.isFound}.map(\.key))
            tellComputers()
            return true
        }
        /// Keeps the records, and dials again when the addresses are others (not when only their order is).
        private func store(hosts:[String]) {
            keepRecords()
            let host=hosts.joined(separator:","),others=Set(hosts) != Set(self.hosts)
            guard host != self.host else {return}
            self.host=host;defaults?.set(host,forKey:"handoffHost")
            if others,enabled {connect(phrase)}
        }
        private func keepRecords() {
            let stored=records.compactMapValues(\.stored)
            defaults?.set(stored.isEmpty ? nil:stored,forKey:"handoffComputers")
        }
        private static func valid(host:String)->Bool {
            host.utf8.count<=253 && HopComputer.validAddress(host) && hosts(host).count<=mostHosts
        }
        /// What each linked computer calls itself, for while it is off.
        private func remember() {
            var changed=false
            for (computer,peer) in computers {
                guard let said=peer?.name.unicodeScalars.filter({$0.value>=0x20 && $0.value != 0x7f}),!computer.isFound else {continue}
                let name=String(String.UnicodeScalarView(said))
                if computer.seen != name {records[computer.key,default:computer].seen=name;changed=true}
            }
            if changed {keepRecords()}
        }
        /// The computer this one drives or is driven by.
        package var peer:Peer? {active.flatMap {link?.peer(on:$0)}}
        private func tell(_ message:Message) {if let active {link?.send(message,to:active)}}
        /// The owner is sending the controller's input to the other Mac.
        package var forwarding:Bool {target == .remote && !moving && peer != nil}
        /// Between two other computers: for that moment the controller is this one's, for the cue.
        private var moving=false
        package var status:[String:Any] {
            let peers=peers,hosts=hosts,versions=link?.otherVersions ?? [:],problems=link?.problems ?? [:]
            // Without any link: why, of the first listed computer that tells, else of those discovered.
            let rows=peers.isEmpty ? hosts+[""]:[]
            return ["enabled":enabled,"edge":edge.rawValue,"peer":(peer ?? peers.first)?.name as Any? ?? NSNull(),"peers":peers.map(\.name),
             "target":target.rawValue,"host":host,"addresses":Self.addresses(),
             "computers":computers.map {c,peer in
                ["key":c.key,"name":c.isOwn ? c.name ?? Handoff.system.name():c.called(peer?.name),"named":c.name != nil,"symbol":c.icon,"slot":c.slot?.rawValue ?? "",
                 "own":c.isOwn,"online":c.isOwn || peer != nil,"here":c.isOwn ? target == .local:peer != nil && peer?.id == self.peer?.id && target == .remote,
                 "problem":(peer == nil ? problems[c.key]?.rawValue:nil) as Any? ?? NSNull(),
                 "peerVersion":(peer == nil && !c.isOwn ? versions[c.key].map {Int($0)}:nil) as Any? ?? NSNull()] as [String:Any]
             },
             "hosts":hosts.map {at in
                let linked=link?.peer(at:at)?.name
                return ["address":at,"peer":linked as Any? ?? NSNull(),"problem":(linked == nil ? problems[at]?.rawValue:nil) as Any? ?? NSNull(),
                        "peerVersion":(linked == nil ? versions[at].map {Int($0)}:nil) as Any? ?? NSNull()] as [String:Any]
             },
             "peerVersion":rows.lazy.compactMap {versions[$0]}.first.map {Int($0)} as Any? ?? NSNull(),"version":Int(Handoff.version),
             "problem":rows.lazy.compactMap {problems[$0]}.first?.rawValue as Any? ?? NSNull(),"listening":link?.listening ?? false,
             "controllerLink":(target == .controlled ? pad.link:target == .remote ? owner.transport():nil)?.rawValue as Any? ?? NSNull()]
        }
        /// This machine's own addresses, for typing into the other one.
        package static func addresses()->[String] {Handoff.system.addresses()}
        package static let minimumPassphrase=8

        package func restore(from defaults: SettingsDefaults) {
            self.defaults=defaults
            edge=Edge(rawValue:defaults.string(forKey:"handoffEdge") ?? "") ?? .none
            // An IPv6 address stored before 0.6.5 is dialled no more; that computer is found on the network by its name.
            let stored=Self.hosts(defaults.string(forKey:"handoffHost") ?? "")
            host=stored.filter(HopComputer.validAddress).prefix(Self.mostHosts).joined(separator:",")
            records=[:]
            for (key,value) in defaults.object(forKey:"handoffComputers") as? [String:Any] ?? [:] {
                if let fields=value as? [String:Any] {records[key]=HopComputer(key:key,stored:fields)}
            }
            for old in stored where !HopComputer.validAddress(old) {
                guard var gone=records.removeValue(forKey:old),let seen=gone.seen,records["="+seen] == nil else {continue}
                gone.key="="+seen;records[gone.key]=gone
            }
            connect(defaults.string(forKey:"handoffPassphrase") ?? "")
        }
        /// `nil` keeps the stored value. An empty passphrase turns the feature off; `host`: addresses joined by commas, empty
        /// means "discover only".
        @discardableResult package func configure(passphrase:String?,edge:Edge,host:String?=nil)->Bool {
            if let passphrase,!passphrase.isEmpty,passphrase.utf8.count<Self.minimumPassphrase || passphrase.utf8.count>128 {return false}
            if let host,!Self.valid(host:host) {return false}
            self.edge=edge;defaults?.set(edge.rawValue,forKey:"handoffEdge");push.reset()
            let host=host.map {Self.hosts($0).joined(separator:",")},rehost=host != nil && host != self.host
            if let host {
                self.host=host;defaults?.set(host,forKey:"handoffHost")
                // HOP-WHEEL: the order they were given in is the round, so places that go another way are given anew.
                for c in HopComputer.seat([records[HopComputer.own] ?? HopComputer(key:HopComputer.own)]+hosts.map {records[$0] ?? HopComputer(key:$0)}) {records[c.key]=c}
                keepRecords()
            }
            if let passphrase {defaults?.set(passphrase,forKey:"handoffPassphrase");phrase=passphrase;connect(passphrase)}
            else if rehost,enabled {connect(phrase)}
            return true
        }
        /// The stored passphrase. In no status: only the page's copy button asks for it.
        package private(set) var phrase=""
        /// HANDOFF-RECONNECT: the page's 「重新连接」: drops the link and starts again (listener, discovery, dialling),
        /// with what is stored. `false` when there is no passphrase, so nothing to connect.
        @discardableResult package func reconnect()->Bool {
            guard enabled else {return false}
            connect(phrase);return true
        }
        private func connect(_ passphrase:String) {
            phrase=passphrase
            home();endControl()
            link?.stop();link=nil
            enabled = !passphrase.isEmpty
            if enabled {link=makeLink(passphrase,self)}
        }

        // MARK: The Mac that owns the controller

        /// Every input report while forwarding. `true` means it went to the other Mac and this Mac must not act on it.
        package func forward(_ report:HIDInputReport)->Bool {
            guard forwarding,let link,let id=UInt8(exactly:report.reportID),report.result==HIDCode.success,!report.bytes.isEmpty else {return forwarding}
            if let active {link.send(.input(layout:report.transport,reportID:id,bytes:report.bytes),to:active)}
            return true
        }
        /// Microphone audio while the other Mac holds the microphone open. `true` means it went there.
        package func forwardMicrophone(packet:[UInt8])->Bool {
            guard forwarding,microphoneOn else {return false}
            tell(.microphonePacket(packet));return true
        }
        package func forwardMicrophone(pcm:[Float]) {if forwarding,microphoneOn {tell(.microphonePCM(pcm))}}
        // MARK: The controlled Mac

        /// A reminder's voice for the controller, which is on the other Mac (TSK-REMIND-2). `false` when not controlled.
        package func speaker(_ pcm:[Float])->Bool {
            guard target == .controlled,peer != nil,!pcm.isEmpty else {return false}
            tell(.speaker(pcm));return true
        }
        package func stopSpeaker() {if target == .controlled {tell(.stopSpeaker)}}
        /// Called for every cursor step this app is about to make locally. `true` means the step crossed over.
        package func crossed(location:CGPoint,dx:Double,dy:Double)->Bool {
            guard target != .remote,let first=peers.first,
                  let at=push.feed(edge:edge,location:location,dx:dx,dy:dy,bounds:bounds(),at:now()) else {return false}
            if target == .controlled {tell(.back(at))} else {away(to:first,at:at)}
            return true
        }
        /// The bindable controller action.
        package func toggle() {
            switch target {
            case .remote:next()
            case .local:if let first=peers.first,owner.available() {away(to:first,at:nil)} else {onSwitch(nil)}
            case .controlled:tell(.back(nil)) // the controller is on the other Mac: it takes control back, or goes on
            }
        }
        /// The action, pressed on a key. With one other computer it switches at once. With more, a second press comes straight home,
        /// so the first waits for it: until L1 is let go (`letGo`) or the time of a double press is over.
        package func press() {
            if waiting != nil {waiting=nil;go(HopComputer.own,again:true);return}
            guard others>1 else {toggle();return}
            let mine=(waited+1);waited=mine;waiting=mine
            later(doubleWindow()) {[weak self] in if self?.waiting == mine {self?.letGo()}}
        }
        package func letGo() {if waiting != nil {waiting=nil;toggle()}}
        private var waiting:Int?,waited=0
        /// The computers this one could go to: the driving one's list knows them while this one is driven.
        private var others:Int {
            guard target == .controlled else {return peers.count}
            return lentComputers.map {$0.list.filter {$0.id != nil}.count-1} ?? 1
        }
        package var doubleWindow:()->Double = {Configuration.live.parameters.comboDoubleWindow}
        package var later:(Double,@escaping ()->Void)->Void = {AppEngine.loop.schedule(after:$0,$1)}

        /// HOP-WHEEL: straight to one computer: `""` the controller's own, else a linked one's id; nil: one that is not linked.
        /// `again`: the action was pressed twice; at home already, that is refused. From the wheel it is no more than staying.
        package func go(_ id:String?,again:Bool=false) {
            guard let id else {refuse();return}
            switch target {
            case .controlled:
                if lentComputers?.list.first(where:\.here)?.id != id {tell(.go(id))}
            case .local:
                guard id != HopComputer.own else {if again {refuse()};return}
                guard let peer=link?.peers.first(where:{$0.id==id}),owner.available() else {refuse();return}
                away(to:peer,at:nil)
            case .remote:
                guard id != HopComputer.own else {home();return}
                guard id != self.peer?.id else {return}
                guard let peer=link?.peers.first(where:{$0.id==id}) else {refuse();return}
                onward(to:peer)
            }
        }
        /// The cue plays on the controller, which for that moment is this computer's.
        private func refuse() {let was=moving;moving=true;onSwitch(nil);moving=was}

        /// What the driving computer said of its computers; nil while the controller is this one's own.
        private var lentComputers:(list:[HandoffWire.Computer],entry:WheelSlot?)? {didSet {drawn=nil}}
        /// Where the way to the computers is on the wheel L2 + R2 opens here, for a driven computer without one.
        package var entry:()->WheelSlot? = {
            let wheels=Configuration.live.wheels
            return wheels.cells(wheels.opener ?? Configuration.Wheels.main).first {$0.value.content == .action(.computers)}?.key
        }
        private func tellComputers() {
            guard target == .remote,let peer=self.peer else {return}
            let list=computers.map {c,linked in
                HandoffWire.Computer(id:c.isOwn ? HopComputer.own:linked?.id,name:c.isOwn ? c.name ?? Handoff.system.name():c.called(linked?.name),symbol:c.icon,
                                     slot:c.slot ?? .up,here:linked?.id == peer.id)
            }
            let message=Message.computers(list,entry:entry())
            if message != told {told=message;tell(message)}
        }
        /// The computers for the skill wheel (`InputHost.computers`).
        package var wheel:HopWheel {
            // Asked for with every report of the controller.
            if let drawn,drawn.language==L10n.appLanguage {return drawn.wheel}
            let wheel=draw();drawn=(wheel,L10n.appLanguage)
            return wheel
        }
        private var drawn:(wheel:HopWheel,language:String)?
        private func draw()->HopWheel {
            var out=HopWheel()
            let list=target == .controlled ? lentComputers?.list ?? []:computers.map {c,linked in
                HandoffWire.Computer(id:c.isOwn ? HopComputer.own:linked?.id,name:c.isOwn ? c.name ?? Handoff.system.name():c.called(linked?.name),symbol:c.icon,
                                     slot:c.slot ?? .up,here:c.isOwn)
            }
            out.slots=HopComputer.places(list.count)
            for c in list {
                let name=c.here ? L10n.t("app.handoff.wheel.here.label",["name":c.name]):c.id == nil ? L10n.t("app.handoff.wheel.off.label",["name":c.name])
                    :c.id == HopComputer.own ? L10n.t("app.handoff.wheel.home.label",["name":c.name]):c.name
                out.cells[c.slot]=WheelCell(symbol:c.symbol,name:name,content:.action(.none))
                if let id=c.id {out.ids[c.slot]=id} else {out.off.insert(c.slot)}
            }
            if target == .controlled,!list.isEmpty {
                out.lent=(lentComputers?.entry ?? .down,WheelCell(symbol:"monitor",name:L10n.t("app.config.catalog.handoff.name"),content:.action(.computers)))
            }
            return out
        }
        private func away(to peer:Peer,at:Double?) {
            guard let transport=owner.transport(),transport != .remote else {onSwitch(nil);return}
            onSwitch(true) // the cue plays here, before this Mac stops writing its own feedback
            releaseLocal()
            active=peer.connection;target = .remote;push.reset();onForwarding(true)
            tell(.enter(transport:transport,product:owner.product(),at:at))
            told=nil;tellComputers()
        }
        /// HOP-MANY: the action while another computer is driven: on to the next one, or home after the last.
        private func next() {
            let peers=peers
            guard let at=peers.firstIndex(where:{$0.id==peer?.id}),at+1<peers.count else {home();return}
            onward(to:peers[at+1])
        }
        private func onward(to peer:Peer) {
            guard let transport=owner.transport(),transport != .remote else {home();return}
            stopRemoteFeedback();unwritten=nil
            tell(.leave)
            moving=true;onSwitch(true);moving=false
            active=peer.connection
            tell(.enter(transport:transport,product:owner.product(),at:nil))
            told=nil;tellComputers()
        }
        /// Control returns to this Mac: on request, when the controller leaves, or when the link drops.
        package func home(at:Double?=nil) {
            guard target == .remote else {return}
            tell(.leave)
            takeBack()
            if let at,let point=EdgePush.entry(edge:edge,fraction:at,bounds:bounds()) {warp(point)}
            onSwitch(false)
        }
        /// The controller is this computer's again; the other one knows, or is gone.
        private func takeBack() {
            stopRemoteFeedback()
            active=nil;target = .local;push.reset();onForwarding(false)
        }
        private func stopRemoteFeedback() {
            if microphoneOn {microphoneOn=false;owner.microphone(false)}
            owner.stopCoils();owner.stopSpeaker()
        }

        // MARK: Both sides

        package func receive(_ message:Message,from connection:PeerConnectionID) {
            // Only the computer that drives this one, or is driven by it, has a say; any linked one may ask for control.
            if case .enter=message {} else if connection != active {return}
            switch message {
            case .hello:break
            case .enter(let transport,let product,let at):
                // Both asked at once, or a third computer takes over: the newer request wins, and the one before is told.
                if active != connection {tell(.leave)}
                if target == .remote {takeBack();onSwitch(false)}
                active=connection;target = .controlled;push.reset();lentComputers=nil
                if let at,let point=EdgePush.entry(edge:edge,fraction:at,bounds:bounds()) {warp(point)}
                pad.attach(transport:transport,product:product)
            case .leave:if target == .remote {takeBack();onSwitch(false)} else {endControl()}
            case .back(let at):if at == nil {if target == .remote {next()}} else {home(at:at)}
            case .computers(let list,let entry):if target == .controlled {lentComputers=(list,entry)}
            case .go(let id):if target == .remote {go(id)}
            case .input(let layout,let id,let bytes):if target == .controlled {pad.deliver(layout:layout,reportID:id,bytes:bytes)}
            case .microphonePacket(let bytes):if target == .controlled {pad.microphone(packet:bytes)}
            case .microphonePCM(let pcm):if target == .controlled {pad.microphone(pcm:pcm)}
            case .output(let report):if target == .remote {write(report)}
            case .coils(let left,let right):if target == .remote {_=owner.coils(left,right)}
            case .stopCoils:if target == .remote {owner.stopCoils()}
            case .speaker(let pcm):if target == .remote {_=owner.speaker(pcm)}
            case .stopSpeaker:if target == .remote {owner.stopSpeaker()}
            case .microphone(let on):
                guard target == .remote else {break}
                microphoneOn=on;owner.microphone(on)
            }
        }
        /// The other computer's newest state report, not written yet.
        private var unwritten:[UInt8]?
        /// A report is the controller's whole state, and the light alone sends forty a second. After the network stood still
        /// they come all at once; written one by one they fill the controller's link with states that are over, and its
        /// input and microphone wait behind them. So of those that wait only the newest is written. One that sets other
        /// parts (`OutputReport`'s flags: the unlock, the speaker's route) does not stand for the one before it.
        private func write(_ report:[UInt8]) {
            if let waiting=unwritten {
                if !Self.replaces(report,waiting) {_=owner.write(waiting)}
                unwritten=report;return
            }
            unwritten=report
            soon {[weak self] in
                guard let self,let report=self.unwritten else {return}
                self.unwritten=nil
                if self.target == .remote {_=self.owner.write(report)}
            }
        }
        package static func replaces(_ next:[UInt8],_ last:[UInt8])->Bool {
            next.count==last.count && next.count>39 && [0,1,2,39].allSatisfy {next[$0]==last[$0]}
        }
        private var linked=0
        private var told:Message?
        /// A computer was linked or lost, or what a try said changed.
        package func linkChanged() {
            drawn=nil
            let now=link?.peers.count ?? 0
            if linked != now {
                print((now>linked ? AppLogEvent.hopLinked:.hopLost).rawValue)
                linked=now
            }
            if peer == nil {
                if target == .remote {takeBack();onSwitch(false)}
                endControl()
            }
            radioChanged()
            remember();tellComputers()
        }
        /// The controlled side lets go: the remote controller disappears, and with it everything it held here.
        private func endControl() {
            guard target == .controlled else {return}
            active=nil;target = .local;push.reset();lentComputers=nil
            pad.detach()
        }
    }
    package static let shared=Runtime()
}

extension Handoff.Transport {
    package func peer(at host:String)->Handoff.Peer? {nil}
    package func peer(on connection:PeerConnectionID)->Handoff.Peer? {peers.first {$0.connection==connection}}
    package var otherVersions:[String:UInt8] {[:]}
    package var problems:[String:Handoff.Problem] {[:]}
    package var listening:Bool {true}
}
