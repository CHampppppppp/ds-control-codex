// XP-115: the handoff protocol, shared by every system (it was the first half of Sources/ds-pad/Handoff.swift, moved
// unchanged): the messages and their frames, the framer, the edge push, the key both Macs derive from the passphrase,
// and the session that turns a byte stream into a linked peer (Session.swift). The transport under it (discovery,
// listening, dialling, TLS-PSK) is the platform's PeerLink (PAL).
import DSBase
import DSConfig
import DSProtocol
import PAL
import Foundation

// The controller's real link, as the handoff protocol names it, is DSProtocol's `ControllerTransport` (PAL's
// `HIDLink`): one type for the link the system reports and the one that travels in a message.

package enum HandoffWire {
    package enum Edge:String,CaseIterable {case none,left,right,top,bottom}
    /// Both Macs must run the same protocol; older ones cannot even complete the handshake (the key differs).
    package static let version:UInt8=5 // 3: reminder voice (TSK-REMIND-2); 4: the computer's id in the hello, several computers (HOP-MANY); 5: straight to one of them (HOP-WHEEL)

    // The transport's fixed values: both systems use these (design.md §3.5, XP-010: TLS 1.2 PSK on both, D12).
    package static let service="_ds-control._tcp"
    /// Fixed so the other Mac can be dialled by address when Bonjour cannot see across the network.
    package static let port:UInt16=47800
    package static let pskIdentity=Data("ds-control".utf8)
    /// TLS_PSK_WITH_AES_128_GCM_SHA256.
    package static let cipherSuite:UInt16=0x00A8
    /// The pre-shared key: HMAC-SHA256 keyed by the passphrase over a fixed label (what the App computed with
    /// CryptoKit before; DSBase's HMAC gives the same bytes, a test pins them).
    package static func secret(passphrase:String)->Data {
        Data(HMACSHA256.code(key:Array(passphrase.utf8),message:Array("ds-control handoff v2".utf8)))
    }
    package static func settings(passphrase:String,hosts:[String],port:UInt16=port)->PeerLinkSettings {
        PeerLinkSettings(service:service,port:port,identity:pskIdentity,key:secret(passphrase:passphrase),cipherSuite:cipherSuite,
                         hosts:hosts)
    }

    /// HOP-WHEEL: one of the controller's computers, as the computer it drives shows it.
    package struct Computer:Equatable {
        /// What `go` takes: "" for the controller's own computer; nil: not linked now.
        package var id:String?
        package var name:String,symbol:String,slot:WheelSlot
        /// The computer this is said to.
        package var here:Bool
        package init(id:String?,name:String,symbol:String,slot:WheelSlot,here:Bool) {self.id=id;self.name=name;self.symbol=symbol;self.slot=slot;self.here=here}
        fileprivate var object:[String:Any] {
            var out:[String:Any]=["name":name,"symbol":symbol,"slot":slot.rawValue]
            if let id {out["id"]=id}
            if here {out["here"]=true}
            return out
        }
        fileprivate init?(_ object:Any) {
            guard let fields=object as? [String:Any],let name=fields["name"] as? String,let symbol=fields["symbol"] as? String,
                  WheelSymbols.names.contains(symbol),let slot=(fields["slot"] as? String).flatMap(WheelSlot.init(rawValue:)) else {return nil}
            self.init(id:fields["id"] as? String,name:String(name.prefix(128)),symbol:symbol,slot:slot,here:fields["here"] as? Bool ?? false)
        }
    }

    package enum Message:Equatable {
        case hello(version:UInt8,id:String,name:String)  // the version is first in every protocol; the rest is this one's
        /// "You are now controlled": the controller's real link and product, and where along the facing edge it crossed.
        case enter(transport:ControllerTransport,product:UInt16,at:Double?)
        /// Control ended: the controller is gone from that computer. From the controlled side: another computer took it over,
        /// so the sender's controller is its own again.
        case leave
        case back(Double?)                               // controlled side: give control back; where it crossed
        case input(layout:ControllerTransport,reportID:UInt8,bytes:[UInt8])
        case output([UInt8])                             // one complete output report
        case coils(left:[Float],right:[Float])           // 48 kHz voice-coil PCM
        case stopCoils
        case microphone(Bool)                            // controlled side: open / close the microphone
        case microphonePacket([UInt8])                   // a Bluetooth microphone report
        case microphonePCM([Float])                      // 48 kHz mono, from a USB controller
        case speaker([Float])                            // controlled side: a reminder's 48 kHz mono voice for the speaker
        case stopSpeaker
        /// The controller's computer: all of its computers, for the wheel of the one it drives; `entry`: where its own
        /// wheel has the way to them.
        case computers([Computer],entry:WheelSlot?)
        case go(String)                                  // controlled side: on to this one of them; "": to the controller's own

        private static func bytes(_ value:Double)->Data {withUnsafeBytes(of:value.bitPattern.bigEndian) {Data($0)}}
        private static func fraction(_ data:Data)->Double? {
            guard data.count==8 else {return nil}
            let value=Double(bitPattern:data.reduce(UInt64(0)) {$0<<8 | UInt64($1)})
            return value.isFinite && (0...1).contains(value) ? value:nil
        }
        private static func samples(_ pcm:[Float])->Data {
            var data=Data(capacity:pcm.count*2)
            for sample in pcm {
                let value=Int16(max(-1,min(1,sample))*32767)
                withUnsafeBytes(of:value.bigEndian) {data.append(contentsOf:$0)}
            }
            return data
        }
        private static func pcm(_ data:Data)->[Float]? {
            guard data.count%2==0 else {return nil}
            let bytes=[UInt8](data)
            return stride(from:0,to:bytes.count,by:2).map {Float(Int16(bitPattern:UInt16(bytes[$0])<<8 | UInt16(bytes[$0+1])))/32767}
        }
        private static let layouts:[ControllerTransport]=[.usb,.bluetooth]
        private static func code(_ link:ControllerTransport)->UInt8 {link == .bluetooth ? 1:0}
        private static func link(_ code:UInt8)->ControllerTransport? {Int(code)<layouts.count ? layouts[Int(code)]:nil}

        private var kind:UInt8 {
            switch self {
            case .hello:0;case .enter:1;case .leave:2;case .back:3;case .input:4;case .output:5;case .coils:6
            case .stopCoils:7;case .microphone:8;case .microphonePacket:9;case .microphonePCM:10;case .speaker:11;case .stopSpeaker:12;case .computers:13;case .go:14
            }
        }
        package var frame:Data {
            var body=Data()
            switch self {
            case .hello(let version,let id,let name):
                let id=Data(id.utf8.prefix(64))
                body=Data([version,UInt8(id.count)])+id+Data(name.utf8.prefix(128))
            case .enter(let transport,let product,let at):
                body=Data([Self.code(transport),UInt8(product>>8),UInt8(product&0xff)])+(at.map(Self.bytes) ?? Data())
            case .leave,.stopCoils,.stopSpeaker:break
            case .back(let at):body=at.map(Self.bytes) ?? Data()
            case .input(let layout,let id,let bytes):body=Data([Self.code(layout),id])+Data(bytes)
            case .output(let bytes),.microphonePacket(let bytes):body=Data(bytes)
            case .coils(let left,let right):
                let count=UInt32(min(left.count,right.count))
                body=withUnsafeBytes(of:count.bigEndian) {Data($0)}+Self.samples(Array(left.prefix(Int(count))))+Self.samples(Array(right.prefix(Int(count))))
            case .microphone(let on):body=Data([on ? 1:0])
            case .computers(let list,let entry):
                var object:[String:Any]=["computers":list.map(\.object)]
                if let entry {object["entry"]=entry.rawValue}
                body=(try? JSONSerialization.data(withJSONObject:object,options:.sortedKeys)) ?? Data()
            case .go(let id):body=Data(id.utf8.prefix(64))
            case .microphonePCM(let pcm),.speaker(let pcm):body=Self.samples(pcm)
            }
            return withUnsafeBytes(of:UInt32(body.count+1).bigEndian) {Data($0)}+[kind]+body
        }
        package init?(kind:UInt8,body:Data) {
            let bytes=[UInt8](body)
            switch kind {
            case 0:
                guard let version=bytes.first else {return nil}
                // Another version's hello is only read for its number.
                guard version==HandoffWire.version else {self = .hello(version:version,id:"",name:"");return}
                guard bytes.count>=2,bytes[1]>0,bytes.count>=2+Int(bytes[1]) else {return nil}
                let id=bytes[2..<2+Int(bytes[1])],name=bytes[(2+Int(bytes[1]))...].prefix(128)
                self = .hello(version:version,id:String(decoding:id,as:UTF8.self),name:String(decoding:name,as:UTF8.self))
            case 1:
                guard bytes.count==3 || bytes.count==11,let transport=Self.link(bytes[0]) else {return nil}
                var at:Double?
                if bytes.count==11 {guard let value=Self.fraction(Data(bytes[3...])) else {return nil};at=value}
                self = .enter(transport:transport,product:UInt16(bytes[1])<<8 | UInt16(bytes[2]),at:at)
            case 2:guard bytes.isEmpty else {return nil};self = .leave
            case 3:
                if bytes.isEmpty {self = .back(nil)} else if let at=Self.fraction(body) {self = .back(at)} else {return nil}
            case 4:guard bytes.count>2,let layout=Self.link(bytes[0]) else {return nil};self = .input(layout:layout,reportID:bytes[1],bytes:Array(bytes[2...]))
            case 5:guard !bytes.isEmpty else {return nil};self = .output(bytes)
            case 6:
                guard bytes.count>=4 else {return nil}
                let count=Int(bytes.prefix(4).reduce(UInt32(0)) {$0<<8 | UInt32($1)})
                guard bytes.count==4+count*4,let left=Self.pcm(Data(bytes[4..<4+count*2])),let right=Self.pcm(Data(bytes[(4+count*2)...])) else {return nil}
                self = .coils(left:left,right:right)
            case 7:guard bytes.isEmpty else {return nil};self = .stopCoils
            case 8:guard bytes.count==1 else {return nil};self = .microphone(bytes[0] != 0)
            case 9:guard !bytes.isEmpty else {return nil};self = .microphonePacket(bytes)
            case 10:guard let pcm=Self.pcm(body),!pcm.isEmpty else {return nil};self = .microphonePCM(pcm)
            case 11:guard let pcm=Self.pcm(body),!pcm.isEmpty else {return nil};self = .speaker(pcm)
            case 12:guard bytes.isEmpty else {return nil};self = .stopSpeaker
            case 13:
                guard let object=(try? JSONSerialization.jsonObject(with:body)) as? [String:Any],let list=object["computers"] as? [Any],
                      list.count<=HopComputer.most else {return nil}
                let computers=list.compactMap(Computer.init)
                guard computers.count==list.count,Set(computers.map(\.slot)).count==list.count else {return nil}
                self = .computers(computers,entry:(object["entry"] as? String).flatMap(WheelSlot.init(rawValue:)))
            case 14:guard bytes.count<=64 else {return nil};self = .go(String(decoding:bytes,as:UTF8.self))
            default:return nil
            }
        }
    }

    /// Length-prefixed frames out of a byte stream. Anything malformed poisons the stream for good.
    package struct Framer {
        package static let limit=2*1024*1024 // a voice-coil cue is 48 kHz PCM: a few seconds of it, two channels
        private var buffer=Data()
        package private(set) var broken=false
        package init() {}
        package mutating func append(_ data:Data)->[Message] {
            guard !broken else {return []}
            buffer.append(data)
            var messages:[Message]=[]
            while buffer.count>=4 {
                let length=Int(buffer.prefix(4).reduce(UInt32(0)) {$0<<8 | UInt32($1)})
                guard (1...Self.limit).contains(length) else {broken=true;buffer.removeAll();return messages}
                guard buffer.count>=4+length else {break}
                let frame=buffer.subdata(in:buffer.startIndex+4..<buffer.startIndex+4+length)
                buffer.removeSubrange(buffer.startIndex..<buffer.startIndex+4+length)
                guard let message=Message(kind:frame[frame.startIndex],body:frame.dropFirst()) else {broken=true;buffer.removeAll();return messages}
                messages.append(message)
            }
            return messages
        }
    }

    /// "Keep pushing against the edge" — a deliberate gesture, not a cursor merely flung into a corner.
    package struct EdgePush {
        /// CFG-CORE: `input.edgePush` (220 points, 0.25 s, 0.3 s by default).
        package static var distance:Double {Configuration.live.input.edgeDistance}
        package static var duration:Double {Configuration.live.input.edgeDuration}
        package static var pause:Double {Configuration.live.input.edgePause}
        private var pushed=0.0,since=0.0,last=0.0
        package init() {}
        package mutating func reset() {pushed=0}
        /// Feeds one cursor step taken at `location`; returns where along the edge (0…1) the push broke through.
        package mutating func feed(edge:Edge,location:CGPoint,dx:Double,dy:Double,bounds:CGRect,at now:Double)->Double? {
            let along:Double,touching:Bool
            switch edge {
            case .none:return nil
            case .left:along = -dx;touching=location.x<=bounds.minX+1
            case .right:along=dx;touching=location.x>=bounds.maxX-2
            case .top:along = -dy;touching=location.y<=bounds.minY+1
            case .bottom:along=dy;touching=location.y>=bounds.maxY-2
            }
            if now-last>Self.pause {pushed=0}
            last=now
            guard touching,along>0 else {pushed=0;return nil}
            if pushed==0 {since=now}
            pushed += along
            guard pushed>=Self.distance,now-since>=Self.duration else {return nil}
            pushed=0
            let vertical=edge == .left || edge == .right
            let span=vertical ? bounds.height:bounds.width
            let offset=vertical ? location.y-bounds.minY:location.x-bounds.minX
            return span>0 ? min(1,max(0,Double(offset/span))):0.5
        }
        /// The point just inside `edge` at `fraction` along it.
        package static func entry(edge:Edge,fraction:Double,bounds:CGRect)->CGPoint? {
            let x=bounds.minX+bounds.width*fraction,y=bounds.minY+bounds.height*fraction
            switch edge {
            case .none:return nil
            case .left:return CGPoint(x:bounds.minX+3,y:y)
            case .right:return CGPoint(x:bounds.maxX-4,y:y)
            case .top:return CGPoint(x:x,y:bounds.minY+3)
            case .bottom:return CGPoint(x:x,y:bounds.maxY-4)
            }
        }
    }

}
