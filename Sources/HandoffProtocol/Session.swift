// XP-115: the handoff session over a PeerLink: what Handoff.Link did on top of its connection, now shared by every
// system. A connection becomes a linked peer only after both sides said hello with the same protocol version; another
// version is reported (`otherVersions`) and the connection dropped; anything before the hello is ignored; a broken
// stream drops the connection. HOP-MANY: any number of peers, each a computer of its own: the hello carries the
// computer's id, so a computer reached twice (discovered and typed, or dialled from both ends) counts once.
import DSBase
import Foundation
import PAL

extension HandoffWire {
    /// A linked computer.
    package struct Peer: Equatable {
        /// The connection to it, for `send`.
        package var connection: PeerConnectionID
        package var id: String, name: String
        package init(connection: PeerConnectionID, id: String, name: String) { self.connection = connection; self.id = id; self.name = name }
    }

    package final class Session {
        private struct End {
            var framer = Framer(), address: String?, dialled: String?, peer: Peer? = nil, heard: Double
        }
        package let link: PeerLink
        private let name: String, version: UInt8, hosts: [String], now: () -> Double
        private var ends: [PeerConnectionID: End] = [:]
        /// Which computer answered at a typed address: while it is linked some other way the address needs no dialling.
        private var known: [String: String] = [:]
        /// The other side answered with another protocol version (the passphrase is right but the builds differ): by typed
        /// address, and under "" for the others, as `PeerLink.problems`.
        package private(set) var otherVersions: [String: UInt8] = [:]
        package var problems: [String: PeerProblem] { link.problems }
        package var listening: Bool { link.listening }
        package var onMessage: (Message, PeerConnectionID) -> Void = { _, _ in }
        package var onPeer: () -> Void = {}

        package init(link: PeerLink, name: String, hosts: [String] = [], version: UInt8 = HandoffWire.version, now: @escaping () -> Double = { Monotonic.seconds() }) {
            self.link = link; self.name = name; self.hosts = hosts; self.version = version; self.now = now
            link.onConnected = { [weak self] connection, address, dialled in
                guard let self else { return }
                self.ends[connection] = End(address: address, dialled: dialled, heard: self.now())
                self.link.send(Message.hello(version: self.version, id: self.link.id, name: self.name).frame, to: connection)
            }
            link.onBytes = { [weak self] in self?.receive($1, from: $0) }
            link.onDisconnected = { [weak self] connection in
                guard let self, let end = self.ends.removeValue(forKey: connection), end.peer != nil else { return }
                self.changed()
            }
            link.onState = { [weak self] in self?.onPeer() }
        }

        package func start() { link.start() }
        package func stop() { link.stop(); ends = [:] }
        package func send(_ message: Message, to connection: PeerConnectionID) { if ends[connection] != nil { link.send(message.frame, to: connection) } }

        /// Every linked computer once, over its newest connection; first linked, first.
        package var peers: [Peer] {
            var found: [Peer] = []
            for peer in ends.values.compactMap(\.peer).sorted(by: { $0.connection < $1.connection }) {
                if let at = found.firstIndex(where: { $0.id == peer.id }) { found[at] = peer } else { found.append(peer) }
            }
            return found
        }
        package func peer(on connection: PeerConnectionID) -> Peer? { ends[connection]?.peer }
        /// The linked computer at a typed address, whichever way it was reached.
        package func peer(at host: String) -> Peer? {
            peers.first { peer in known[host] == peer.id || ends.values.contains { $0.peer?.id == peer.id && ($0.dialled == host || $0.address == host) } }
        }

        private func changed() {
            // This computer's own id too: its own address, typed here, is not dialled for ever.
            link.linked = Set(peers.map(\.id) + [link.id] + hosts.filter { known[$0] == link.id || peer(at: $0) != nil })
            onPeer()
        }
        private func row(_ end: End) -> String { end.dialled.flatMap { hosts.contains($0) ? $0 : nil } ?? "" }

        private func receive(_ data: Data, from connection: PeerConnectionID) {
            guard var framer = ends[connection]?.framer else { return }
            let messages = framer.append(data)
            ends[connection]?.framer = framer; ends[connection]?.heard = now()
            for message in messages {
                guard let end = ends[connection] else { return }     // dropped by the message before
                if case .hello(let other, let id, let name) = message { hello(other, id, name, end, connection) }
                else if end.peer != nil { onMessage(message, connection) }
            }
            if framer.broken { link.disconnect(connection) }
        }

        private func hello(_ other: UInt8, _ id: String, _ name: String, _ end: End, _ connection: PeerConnectionID) {
            let row = row(end)
            guard other == version else {
                if otherVersions[row] != other { otherVersions[row] = other; onPeer() }
                link.disconnect(connection); return
            }
            otherVersions[row] = nil; link.problems[row] = nil
            if !row.isEmpty { known[row] = id }
            guard id != link.id else { changed(); link.disconnect(connection); return }
            let twins = ends.filter { $0.key != connection && $0.value.peer?.id == id }
            ends[connection]?.peer = Peer(connection: connection, id: id, name: name)
            // One connection for two computers. Only the one with the smaller id lets one go, or each could drop the other's
            // choice: the older when it has been quiet (the other computer lost it and dialled again), else the new one.
            if link.id < id {
                for (twin, old) in twins {
                    if now() - old.heard >= PeerPath.quiet { link.disconnect(twin) } else { link.disconnect(connection); return }
                }
            }
            changed()
        }
    }
}
