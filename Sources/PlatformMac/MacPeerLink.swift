// The macOS PeerLink (XP-115): Bonjour discovery plus TLS-PSK connections over Network.framework. This is the
// transport half of what Sources/ds-pad/Handoff.swift's Link did, moved here with its behaviour kept: the listener is
// asked for again while its port is taken, both sides advertise and browse and only the one with the smaller id dials,
// every candidate has tries of its own (a stranger with another passphrase never keeps the real peer out), typed addresses
// are tried as well, and a candidate becomes a link only once its handshake proved the passphrase.
//
// Merged with XP-106 (p1-integrate-1): the retry timer is the engine loop's and the time the engine clock's, as they
// were in Handoff.swift on that line.
//
import Foundation
import Network
import PAL
import dnssd

public final class MacPeerLink: PeerLink {
    public var onConnected: (PeerConnectionID, String?, String?) -> Void = { _, _, _ in }
    public var onBytes: (PeerConnectionID, Data) -> Void = { _, _ in }
    public var onDisconnected: (PeerConnectionID) -> Void = { _ in }
    public var onState: () -> Void = {}
    public private(set) var listening = false
    public var problems: [String: PeerProblem] = [:]
    public var linked: Set<String> = []
    /// How often a dropped link redials and a taken port is asked for again (test-slim: tests ask sooner).
    public var retryEvery: TimeInterval = 2

    public let id = UUID().uuidString
    private let settings: PeerLinkSettings, port: NWEndpoint.Port
    private var listener: NWListener?, browser: NWBrowser?, retry: Cancellation?
    /// Those whose handshake passed, and what each was dialled as.
    private var connections: [PeerConnectionID: (connection: NWConnection, dialled: String?)] = [:], last = 0
    private var pending: [ObjectIdentifier: (connection: NWConnection, since: Double, dialled: String?)] = [:]
    private var dials = PeerDials()
    private static let handshake = 4.0, incoming = 8
    /// The kinds of real interface, and those this computer has no connection over: discovery's dials wait on them
    /// instead of failing.
    private static let real: [NWInterface.InterfaceType] = [.wifi, .wiredEthernet]
    private var paths: [NWPathMonitor] = [], missing: Set<NWInterface.InterfaceType> = []

    public init(_ settings: PeerLinkSettings) {
        self.settings = settings
        port = NWEndpoint.Port(rawValue: settings.port) ?? 47800
    }

    /// Why a connection failed, for the page (HANDOFF-RECONNECT).
    public static func problem(of error: NWError) -> PeerProblem? {
        switch error {
        case .tls: return .passphrase
        case .posix(let code):
            switch code {
            case .ECONNREFUSED: return .refused
            case .ETIMEDOUT, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN, .ENETDOWN: return .unreachable
            default: return nil
            }
        case .dns(let code): return code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) ? .denied : nil
        default: return nil
        }
    }

    /// `through`: only this kind of interface, so not a VPN's or a proxy's virtual one (utun). Ruling the virtual ones
    /// out instead (`prohibitedInterfaceTypes`) fails with "Network is down" while one of them owns the route.
    private func parameters(through: NWInterface.InterfaceType? = nil) -> NWParameters {
        let tls = NWProtocolTLS.Options(), tcp = NWProtocolTCP.Options()
        let key = settings.key.withUnsafeBytes { DispatchData(bytes: $0) }, identity = settings.identity.withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, key as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: settings.cipherSuite)!)
        // A resumed session does not prove the passphrase again.
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        tcp.noDelay = true; tcp.enableKeepalive = true; tcp.keepaliveIdle = 2; tcp.keepaliveInterval = 1; tcp.keepaliveCount = 3
        tcp.connectionDropTime = PeerPath.dropAfter
        let made = NWParameters(tls: tls, tcp: tcp)
        // IPv4 only, listening and dialling: the hop stays on the local network, and proxy tools break IPv6 there.
        (made.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        if let through { made.requiredInterfaceType = through }
        return made
    }

    public func start() {
        listen()
        paths = Self.real.map { kind in
            let path = NWPathMonitor(requiredInterfaceType: kind)
            path.pathUpdateHandler = { [weak self] now in
                if now.status == .satisfied { self?.missing.remove(kind) } else { self?.missing.insert(kind) }
            }
            path.start(queue: .main)
            return path
        }
        browser = NWBrowser(for: .bonjour(type: settings.service, domain: nil), using: NWParameters())
        browser?.browseResultsChangedHandler = { [weak self] _, _ in self?.dial() }
        browser?.start(queue: .main)
        // A dropped link is redialled; discovery alone only reports changes.
        retry = MacEngineLoop.shared.schedule(after: retryEvery, repeating: retryEvery) { [weak self] in
            if self?.listener == nil { self?.listen() }
            self?.dial()
        }
    }

    /// HANDOFF-RECONNECT: a restarted link asks for the port while the old listener is still letting it go
    /// ("Address already in use"); a failed listener is dropped and the retry timer asks again.
    private func listen() {
        let next = (try? NWListener(using: parameters(), on: port)) ?? (try? NWListener(using: parameters()))
        next?.service = .init(name: id, type: settings.service)
        next?.newConnectionHandler = { [weak self] in self?.attempt($0) }
        next?.stateUpdateHandler = { [weak self, weak next] state in
            guard let self, let next, self.listener === next else { return }
            switch state {
            case .ready: if !self.listening { self.listening = true; self.onState() }
            case .failed:
                next.cancel(); self.listener = nil
                if self.listening { self.listening = false; self.onState() }
            default: break
            }
        }
        listener = next
        next?.start(queue: .main)
    }

    public func stop() {
        retry?.cancel(); retry = nil; listener?.cancel(); listener = nil; listening = false; browser?.cancel(); browser = nil
        for path in paths { path.cancel() }; paths = []; missing = []
        for (_, entry) in pending { entry.connection.cancel() }; pending = [:]; dials = PeerDials()
        let old = connections; connections = [:]
        for (_, entry) in old { entry.connection.cancel() }
    }

    /// Both sides advertise and browse; only the one with the smaller id dials, so there is one link between two of them.
    private func dial() {
        let now = MacEngineClock.shared.now
        for (key, entry) in pending where now - entry.since > Self.handshake { entry.connection.cancel(); forget(key) }
        var found: [String: NWEndpoint] = [:]
        for result in browser?.browseResults ?? [] {
            if case .service(let other, _, _, _) = result.endpoint, other > id { found[other] = result.endpoint }
        }
        // Bonjour does not cross subnets or some Wi-Fi/VPN setups; a typed address always can be tried.
        let linked = linked.union(connections.values.compactMap(\.dialled))
        for (name, turn) in dials.next(settings.hosts + found.keys.sorted(), linked: linked) {
            let endpoint = found[name] ?? .hostPort(host: NWEndpoint.Host(name), port: port)
            // Over the real interfaces first (what discovery found is on the local network), any way only after some rounds.
            let near = found[name] != nil || PeerPath.isLocal(name)
            // With none there (the Wi-Fi is away) those tries fail, which is right: a virtual one would answer all the same.
            let there = Self.real.filter { !missing.contains($0) }, ways = there.isEmpty ? Self.real : there
            let tries: [NWInterface.InterfaceType?] = (near ? (0..<PeerPath.directRounds).flatMap { _ in ways.map { $0 } } : []) + [nil]
            let through = tries[turn % tries.count]
            attempt(NWConnection(to: endpoint, using: parameters(through: through)), dialled: name, typed: found[name] == nil,
                    proxied: through == nil && near)
        }
    }
    private func forget(_ key: ObjectIdentifier) {
        guard let entry = pending.removeValue(forKey: key) else { return }
        if let name = entry.dialled { dials.end(name) }
    }

    /// The address at the other end, without the interface it is reached through.
    private static func host(_ connection: NWConnection) -> String? {
        for endpoint in [connection.currentPath?.remoteEndpoint, connection.endpoint] {
            if case .hostPort(let host, _)? = endpoint { return "\(host)".split(separator: "%").first.map(String.init) }
        }
        return nil
    }

    /// A connection only becomes a link once its handshake proved the passphrase. `proxied`: the way after the real
    /// interfaces gave nothing. There a proxy accepts for a computer that is not there, and its failed handshake looks
    /// like a wrong passphrase; what a real interface told stays.
    private func attempt(_ candidate: NWConnection, dialled: String? = nil, typed: Bool = false, proxied: Bool = false) {
        guard dialled != nil || pending.values.filter({ $0.dialled == nil }).count < Self.incoming else { candidate.cancel(); return }
        let key = ObjectIdentifier(candidate), row = typed ? dialled ?? "" : ""
        pending[key] = (candidate, MacEngineClock.shared.now, dialled)
        var number: PeerConnectionID?
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate else { return }
            switch state {
            case .ready:
                guard self.pending[key] != nil else { return }
                self.forget(key)
                self.last += 1
                let made = self.last
                number = made
                self.connections[made] = (candidate, dialled)
                self.onConnected(made, Self.host(candidate), dialled); self.read(candidate, made)
            case .failed(let error), .waiting(let error): // a wrong passphrase ends here
                let told = Self.problem(of: error)
                if let problem = proxied && told == .passphrase ? self.problems[row] ?? PeerProblem.unreachable : told, self.pending[key] != nil, problem != self.problems[row] {
                    self.problems[row] = problem; self.onState()
                }
                fallthrough
            case .cancelled:
                if self.pending[key] != nil { self.forget(key); candidate.cancel() }
                else if let number { self.disconnect(number) }
            default: break
            }
        }
        candidate.start(queue: .main)
    }

    public func disconnect(_ connection: PeerConnectionID) {
        guard let old = connections.removeValue(forKey: connection) else { return }
        dials.restart(); old.connection.cancel()
        onDisconnected(connection)
    }

    private func read(_ source: NWConnection, _ number: PeerConnectionID) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak source] data, _, finished, error in
            guard let self, let source, self.connections[number] != nil else { return }
            if let data { self.onBytes(number, data) }
            // The session may have dropped it while reading (another version, garbage).
            guard self.connections[number] != nil else { return }
            if finished || error != nil { self.disconnect(number) } else { self.read(source, number) }
        }
    }

    public func send(_ bytes: Data, to connection: PeerConnectionID) {
        connections[connection]?.connection.send(content: bytes, completion: .contentProcessed { _ in })
    }
}
