// XP-307: the handoff on a Mac. The runtime is DSRuntime's (Handoff.swift there); here is what it needs of this
// Mac: the transport (PlatformMac's MacPeerLink), the cursor and screens, this Mac's name and addresses, the
// controller it lends, and the names the App and its tests use for the link.
import Foundation
import CoreGraphics
import Network
import PAL
import PlatformMac
@_exported import HandoffProtocol

/// One controller, two Macs: see DSRuntime's Handoff.swift.
extension Handoff {
    /// Bonjour discovery plus one TLS connection keyed by the shared passphrase (TLS-PSK), so only a
    /// Mac that was given the same passphrase can connect, and nothing travels in the clear.
    typealias Link=SessionLink

    /// What the handoff needs of this Mac.
    static let thisMac:PeerParts=PeerParts(link:{MacPeerLink($0)},name:{Host.current().localizedName ?? "Mac"},bounds:{Desktop.screenBounds()},
                                 warp:{LiveEvents.warp($0)},releaseMouseButtons:{Desktop.releaseMouseButtons()},addresses:{macAddresses()})

    /// This Mac's own IPv4 addresses on real network interfaces, for typing into the other Mac.
    static func macAddresses()->[String] {
        var list:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list)==0 else {return []}
        defer {freeifaddrs(list)}
        var found:[String]=[]
        var next=list
        while let entry=next {
            defer {next=entry.pointee.ifa_next}
            guard let address=entry.pointee.ifa_addr,address.pointee.sa_family==UInt8(AF_INET),String(cString:entry.pointee.ifa_name).hasPrefix("en"),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0 else {continue}
            var text=[CChar](repeating:0,count:Int(NI_MAXHOST))
            if getnameinfo(address,socklen_t(address.pointee.sa_len),&text,socklen_t(text.count),nil,0,NI_NUMERICHOST)==0 {found.append(String(cString:text))}
        }
        return found.filter {!$0.hasPrefix("169.254.")}
    }
}

extension Handoff.SessionLink {
    static let service=HandoffWire.service
    /// Fixed so the other Mac can be dialled by address when Bonjour cannot see across the network.
    static let port:NWEndpoint.Port=NWEndpoint.Port(rawValue:HandoffWire.port)!
    /// A link over this Mac's transport (tests; the runtime makes its own through `Handoff.system`).
    convenience init(passphrase:String,name:String,host:String?=nil,version:UInt8=Handoff.version,port:NWEndpoint.Port=Handoff.Link.port) {
        let hosts=host.map {[$0]} ?? []
        self.init(link:MacPeerLink(HandoffWire.settings(passphrase:passphrase,hosts:hosts,port:port.rawValue)),name:name,hosts:hosts,version:version)
    }
    /// How often a dropped link redials and a taken port is asked for again (test-slim: tests ask sooner).
    var retryEvery:TimeInterval {
        get {(session.link as? MacPeerLink)?.retryEvery ?? 2}
        set {(session.link as? MacPeerLink)?.retryEvery=newValue}
    }
}

extension PeerProblem {
    /// HANDOFF-RECONNECT: why a connection failed (`Handoff.Problem.of`, as the App and its tests ask it).
    static func of(_ error:NWError)->PeerProblem? {MacPeerLink.problem(of:error)}
}
