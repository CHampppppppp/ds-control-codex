// TSK-VIMIUM R8: DS Control's end of the browser channel. Each native messaging host (one per running Chrome)
// connects to this local channel (a Unix socket on macOS, a named pipe on Windows); requests go out with an id and
// their replies come back on the engine.
// The messages are in browser-extension/PROTOCOL.md; AGENT-WEB reuses `request` as its way in.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import WebWire

package final class WebLink {
    package static let hostName = "com.dscontrol.web_bridge"
    /// Fixed by the `key` in browser-extension/manifest.json.
    package static let extensionID = "linmkdmahhciadlmedajkpcmmaappehn"
    package static var browsers: [(bundle: String, folder: String)] { WebBrowsers.chromeFamily }
    package typealias Failure = WebLinkFailure
    package typealias RemoteReply = WebLinkRemoteReply
    package struct Peer: Equatable {
        package let id: Int
        /// The host's parent as it reported it, and the app that process belongs to.
        package var browserPid: ProcessID?
        package var appPid: ProcessID?
        /// Set once the extension said hello: only then are requests worth sending.
        package var extensionVersion: String?
        package init(id: Int, browserPid: ProcessID? = nil, appPid: ProcessID? = nil, extensionVersion: String? = nil) {
            self.id = id; self.browserPid = browserPid; self.appPid = appPid; self.extensionVersion = extensionVersion
        }
    }
    package typealias Reply = Result<[String: Any], Failure>

    package let path: String
    package var log: (String) -> Void = { print($0) }
    package var onEvent: ((_ peer: Int, _ event: String, _ data: [String: Any]) -> Void)?
    package var onPeersChanged: (() -> Void)?
    package private(set) var peers: [Int: Peer] = [:]

    private let timeout: Double
    /// The system's: the channel, and the app a browser process belongs to. Without a channel `start` throws.
    package var server: (any LocalSocketServer)?
    package var resolveApp: (ProcessID) -> ProcessID?
    private var listener: LocalListener?
    private var connections: [Int: Connection] = [:]
    private var nextPeer = 1, nextRequest = 1
    private var pending: [Int: (peer: Int, reply: (Reply) -> Void)] = [:]
    package struct NoChannel: Error {}

    /// One host. Its reader waits on a thread of its own; everything written, and the close, goes through `writer`, so
    /// a stuck host never holds the engine (the controller's input).
    private final class Connection {
        let channel: LocalConnection, writer = DispatchQueue(label: "ds-control.web-link")
        init(_ channel: LocalConnection) { self.channel = channel }
    }

    package init(path: String = WebWire.socketPath(), timeout: Double = 1.5, server: (any LocalSocketServer)?,
                 resolveApp: @escaping (ProcessID) -> ProcessID? = { _ in nil }) {
        self.path = path; self.timeout = timeout; self.server = server; self.resolveApp = resolveApp
    }
    deinit { stop() }

    package func start() throws {
        guard listener == nil else { return }
        guard let server else { throw NoChannel() }
        let listener = try server.listen(path, seconds: 0)
        self.listener = listener
        Thread.detachNewThread { [weak self] in
            while let channel = listener.accept() {
                let connection = Connection(channel)
                AppEngine.loop.post { self?.connected(connection) }
            }
        }
    }

    package func stop() {
        listener?.close(); listener = nil
        for connection in connections.values { connection.channel.close() }
        connections = [:]
    }

    /// The connection whose browser is the app with this pid, once its extension has said hello.
    package func peer(forApp pid: ProcessID) -> Int? {
        peers.values.filter { $0.appPid == pid && $0.extensionVersion != nil }.map(\.id).min()
    }

    /// Call on the engine. The reply always comes, on the engine: the result, the extension's error, or a timeout.
    package func request(_ peer: Int, _ command: String, _ args: [String: Any] = [:], reply: @escaping (Reply) -> Void) {
        guard peers[peer]?.extensionVersion != nil else { reply(.failure(.notConnected)); return }
        let id = nextRequest; nextRequest += 1
        pending[id] = (peer, reply)
        let message: [String: Any] = ["type": "request", "v": WebWire.version, "id": id, "command": command, "args": args]
        guard let frame = try? WebWire.frame(message), send(frame, to: peer) else {
            finish(id, .failure(.disconnected)); return
        }
        AppEngine.loop.schedule(after: timeout) { [weak self] in self?.finish(id, .failure(.timeout)) }
    }

    private func finish(_ id: Int, _ result: Reply) {
        guard let entry = pending.removeValue(forKey: id) else { return }
        entry.reply(result)
    }

    /// Written off the engine, in order. One that could not go out before its request ran out of time is left out, so a
    /// host that wakes up late is not sent old commands.
    private func send(_ frame: Data, to peer: Int) -> Bool {
        guard let connection = connections[peer] else { return false }
        let latest = AppEngine.clock.now + timeout
        connection.writer.async {
            guard AppEngine.clock.now < latest else { return }
            if !connection.channel.write(frame) { AppEngine.loop.post { [weak self] in self?.closed(peer) } }
        }
        return true
    }

    // MARK: connections

    private func connected(_ connection: Connection) {
        guard listener != nil else { connection.channel.close(); return }
        let id = nextPeer; nextPeer += 1
        connections[id] = connection
        peers[id] = Peer(id: id)
        onPeersChanged?()
        Thread.detachNewThread { [weak self] in
            var decoder = WebWire.Decoder()
            reading: while true {
                switch connection.channel.read(most: 65536) {
                case .timedOut: continue
                case .ended: break reading
                case .bytes(let bytes):
                    guard let payloads = try? decoder.append(bytes) else { break reading }
                    let objects = payloads.compactMap { try? WebWire.object($0) }
                    AppEngine.loop.post { for object in objects { self?.receive(object, from: id) } }
                }
            }
            connection.writer.async { connection.channel.close() }
            AppEngine.loop.post { self?.closed(id) }
        }
    }

    private func closed(_ id: Int) {
        connections[id] = nil
        guard peers.removeValue(forKey: id) != nil else { return }
        for (request, entry) in pending where entry.peer == id { finish(request, .failure(.disconnected)) }
        log("🌐 浏览器扩展断开")
        onPeersChanged?()
    }

    // MARK: messages

    private func receive(_ object: [String: Any], from id: Int) {
        guard peers[id] != nil else { return }
        switch object["type"] as? String {
        case "host.hello":
            guard let pid = (object["browserPid"] as? NSNumber)?.int32Value else { return }
            peers[id]?.browserPid = pid
            peers[id]?.appPid = resolveApp(pid)
            onPeersChanged?()
        case "hello":
            let version = object["extension"] as? String ?? "?"
            let first = peers[id]?.extensionVersion == nil
            peers[id]?.extensionVersion = version
            if first { log("🌐 浏览器扩展已连接（\(version)）") }
            onPeersChanged?()
        case "reply":
            guard let request = (object["id"] as? NSNumber)?.intValue, pending[request]?.peer == id else { return }
            if object["ok"] as? Bool == true {
                finish(request, .success(object["result"] as? [String: Any] ?? [:]))
            } else {
                finish(request, .failure(.remote(object["error"] as? String ?? "unknown", by: object["by"] as? String,
                                                 reply: RemoteReply(object))))
            }
        case "event":
            guard let name = object["event"] as? String else { return }
            onEvent?(id, name, object["data"] as? [String: Any] ?? [:])
        default:
            break   // unknown types are ignored, so a newer extension does not break an older app
        }
    }

    package static func manifest(hostPath: String) -> Data {
        let object: [String: Any] = ["name": hostName, "description": "DS Control web bridge (TSK-VIMIUM)", "path": hostPath,
                                     "type": "stdio", "allowed_origins": ["chrome-extension://\(extensionID)/"]]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}
