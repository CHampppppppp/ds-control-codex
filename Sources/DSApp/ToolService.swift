// ToolService.swift — AC-CLI: the App's end of `dsctl` (design 1.4), over the system's local channel, which only this user
// can open. One request per connection; accepting, reading and writing are off the engine, with a time limit and a size
// cap, so a stuck or hostile client never holds the controller's input. Only the answer itself is made on the engine.
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore

package final class ToolService: @unchecked Sendable {
    package typealias Answer = (_ request: CLIRequest, _ onProgress: @escaping (String) -> Void, _ done: @escaping (CLIReply) -> Void) -> Void
    private let path: String, server: any LocalSocketServer, handle: Answer
    /// Where `calls.jsonl` goes (the history folder), nil to keep no record.
    private let history: URL?
    private let log: (String) -> Void
    private let listener = Lock(initialState: (any LocalListener)?.none)
    private let connections = DispatchQueue(label: "ds-control.tool-service.io", attributes: .concurrent)
    /// One writer for `calls.jsonl` (rotation included).
    private let records = DispatchQueue(label: "ds-control.tool-service.calls")

    package init(path: String = ToolWire.socketPath(), history: URL?, server: any LocalSocketServer, log: @escaping (String) -> Void, handle: @escaping Answer) {
        self.path = path; self.history = history; self.server = server; self.log = log; self.handle = handle
    }
    deinit { stop() }

    /// Throws when another program listens there already.
    package func start(seconds: Int = Int(ToolWire.readTimeout.rounded(.up))) throws {
        let open = try server.listen(path, seconds: seconds)
        open.refused = { [weak self] process in
            guard let self else { return }
            record(nil, CLIReply(code: "PEER_REFUSED", lines: []), since: AppEngine.clock.wallNow, process)
            log(L10n.t("app.tool.peerRefused.error"))
        }
        listener.withLock { $0 = open }
        // Waits for connections most of the time, so it is not a dispatch thread.
        let thread = Thread { [weak self] in while let connection = open.accept() { self?.serve(connection) } }
        thread.name = "ds-control.tool-service"
        thread.start()
    }
    /// Starts, and tries again every few seconds while it cannot: a program that had the channel for a moment must not
    /// leave `dsctl` without an answer until the next launch. The reason is logged once.
    package func startWhenFree(again wait: Double = 3, told: Bool = false) {
        do { try start() } catch {
            if !told { log(L10n.t("app.tool.socket.error", ["error": error is LocalAddressTaken ? L10n.t("app.tool.socket.taken.name") : "\(error)"])) }
            AppEngine.loop.schedule(after: wait) { [weak self] in self?.startWhenFree(again: wait, told: true) }
        }
    }
    package func stop() { listener.withLock { listener in listener?.close(); listener = nil } }
    /// Waits for the call records written so far (tests).
    package func flush() { records.sync {} }

    private func serve(_ connection: any LocalConnection) {
        let started = AppEngine.clock.wallNow, process = connection.peerProcess
        connections.async { [self] in
            ToolSession.serve(connection, handle: handle) { [self] in record($0, $1, since: started, process) }
        }
    }
    private func record(_ request: CLIRequest?, _ reply: CLIReply, since started: Date, _ process: Int32?) {
        guard let history else { return }
        let line = ToolCalls.line(source: "app", request: request, reply: reply, ms: Int(AppEngine.clock.wallNow.timeIntervalSince(started) * 1000), peerPid: process)
        records.async { ToolCalls.append(line, in: history) }
    }
}

/// What `dsctl` reads and changes of this computer besides the configuration.
package struct ToolParts {
    package let browsers: BrowserParts
    package let microphoneLock: MicrophoneLock
    package let screens: () -> [CGRect]
    package init(browsers: BrowserParts, microphoneLock: MicrophoneLock, screens: @escaping () -> [CGRect]) {
        self.browsers = browsers; self.microphoneLock = microphoneLock; self.screens = screens
    }

    /// At startup: `dsctl` is answered, and the Skill in this computer's Agents is brought up to this version.
    package func start(store: ConfigurationStore, runtime: ConnectionRuntime, log: @escaping (String) -> Void) -> ToolService {
        StoreToolHost.computer = self
        let handler = ToolCommandHandler(host: StoreToolHost(store: store, runtime: runtime))
        let service = ToolService(history: store.transaction.history?.directory, server: browsers.server, log: log) { handler.handle($0, onProgress: $1, done: $2) }
        service.startWhenFree()
        // Only a packaged program has a Skill to give.
        if AppBundle.version() != nil { DispatchQueue.global(qos: .utility).async { AgentSkill.shared.sync() } }
        return service
    }
}

/// AC-COVER B8: `dsctl handoff`, `microphones`, `set mic-fallback` and `web`. Lending the controller is changed the way its
/// page does (`configure(passphrase: nil, …)`), so the passphrase is kept as it is and never read here; the fallback
/// microphone goes through the microphone lock, which writes `local.json`.
extension StoreToolHost: CLIHandoffService, CLIMicrophoneService, CLIWebService {
    /// Set by `ToolParts.start`; without it this computer has no microphones, screens or browsers to tell of.
    nonisolated(unsafe) package static var computer: ToolParts?

    package var handoffState: CLIHandoffState {
        let s = Handoff.shared.status
        var state = CLIHandoffState(on: s["enabled"] as? Bool ?? false, edge: s["edge"] as? String ?? "none", host: s["host"] as? String ?? "",
                               addresses: s["addresses"] as? [String] ?? [], peer: s["peer"] as? String, peerVersion: s["peerVersion"] as? Int,
                               version: s["version"] as? Int ?? Int(Handoff.version), problem: s["problem"] as? String,
                               listening: s["listening"] as? Bool ?? true, target: s["target"] as? String ?? "local",
                               controllerLink: s["controllerLink"] as? String)
        state.peers = s["peers"] as? [String] ?? []
        state.hosts = (s["hosts"] as? [[String: Any]] ?? []).map {
            .init(address: $0["address"] as? String ?? "", peer: $0["peer"] as? String, problem: $0["problem"] as? String, peerVersion: $0["peerVersion"] as? Int)
        }
        let here = Handoff.shared.target == .remote ? Handoff.shared.peer?.id : nil
        state.computers = Handoff.shared.computers.map { computer, peer in
            .init(computer, shown: computer.isOwn ? computer.name ?? Handoff.system.name() : computer.called(peer?.name), linked: computer.isOwn || peer != nil,
                  here: computer.isOwn ? Handoff.shared.target == .local : peer != nil && peer?.id == here)
        }
        return state
    }
    package func setComputers(_ computers: [HopComputer]) -> Bool { Handoff.shared.setComputers(computers) }
    /// The edge push crosses at the edge of all displays together: only displays that reach it.
    package func displays(reaching edge: String) -> (reaching: Int, all: Int) {
        let rects = Self.computer?.screens() ?? []
        let all = rects.reduce(CGRect.null) { $0.union($1) }
        let reaching = rects.filter { r in
            switch edge {
            case "left": abs(r.minX - all.minX) < 1
            case "right": abs(r.maxX - all.maxX) < 1
            case "top": abs(r.minY - all.minY) < 1
            case "bottom": abs(r.maxY - all.maxY) < 1
            default: false
            }
        }.count
        return (reaching, rects.count)
    }
    package func setHandoff(edge: String?, host: String?) -> Bool {
        let runtime = Handoff.shared
        return runtime.configure(passphrase: nil, edge: edge.flatMap(Handoff.Edge.init(rawValue:)) ?? runtime.edge, host: host)
    }
    package func reconnectHandoff() -> Bool { Handoff.shared.reconnect() }

    package var microphones: CLIMicrophones {
        guard let lock = Self.computer?.microphoneLock else { return CLIMicrophones(devices: [], loaded: false) }
        let s = lock.status
        let devices = lock.devices.map { CLIMicrophone(uid: $0.uid, name: $0.name, controller: lock.isOwn($0) || $0.name.localizedCaseInsensitiveContains("DualSense")) }
        return CLIMicrophones(devices: devices, current: s["current"] as? String, fallback: lock.fallback, loaded: s["loaded"] as? Bool ?? false,
                              stuckSeconds: s["stuckSeconds"] as? Int)
    }
    package func setMicFallback(_ uid: String?) {
        guard let lock = Self.computer?.microphoneLock else { return }
        lock.configure(enabled: lock.enabled, fallback: uid)
    }
    package var webState: CLIWebState { Self.computer?.browsers.state ?? CLIWebState(connected: [], browsers: [], folder: nil) }
}
