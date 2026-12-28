import Foundation

enum AgentStatus {
    typealias Kind = AgentKind   // AC-CORE: the kinds (and their event names) are in the configuration library
    struct Message { let source: String; let seq: UInt64; let kind: Kind }
    struct Notice { let id: UUID; let kind: Kind; let receivedAt: Double }
    struct Context {
        var connected = true, enabled = true, busy = false, outputs = true
        var silent: Bool { !connected || !enabled || !outputs }
    }
    enum Event { case play(Notice), cancel(UUID), record(Message), diagnostic(String) }

    /// A flat JSON protocol, parsed without silently accepting duplicate keys or floating point seq.
    static func decode(_ data: Data) -> Message? {
        guard !data.isEmpty, data.count <= 1024, data.last == 10 else { return nil }
        var bytes = Array(data.dropLast())
        if bytes.last == 13 { bytes.removeLast() }
        guard !bytes.contains(10), !bytes.contains(13) else { return nil }
        var i = 0
        func space() { while i < bytes.count && (bytes[i] == 32 || bytes[i] == 9) { i += 1 } }
        func take(_ value: UInt8) -> Bool {
            space(); guard i < bytes.count, bytes[i] == value else { return false }; i += 1; return true
        }
        func string() -> String? {
            space(); let start = i
            guard i < bytes.count, bytes[i] == 34 else { return nil }; i += 1
            var escaped = false
            while i < bytes.count {
                let b = bytes[i]; i += 1
                if b == 34 && !escaped { return try? JSONDecoder().decode(String.self, from: Data(bytes[start..<i])) }
                if b == 92 && !escaped { escaped = true } else { escaped = false }
            }
            return nil
        }
        guard take(123) else { return nil }
        var seen = Set<String>(), source: String?, state: String?, seq: UInt64?
        for field in 0..<3 {
            if field > 0 && !take(44) { return nil }
            guard let key = string(), seen.insert(key).inserted, take(58) else { return nil }
            switch key {
            case "source": guard let value = string() else { return nil }; source = value
            case "state": guard let value = string() else { return nil }; state = value
            case "seq":
                space(); let start = i
                while i < bytes.count && (48...57).contains(bytes[i]) { i += 1 }
                guard i > start, bytes[start] != 48, i - start <= 16,
                      let value = UInt64(String(decoding: bytes[start..<i], as: UTF8.self)),
                      value <= 9_007_199_254_740_991 else { return nil }
                seq = value
            default: return nil
            }
        }
        guard take(125) else { return nil }; space()
        guard i == bytes.count, let source, let state, let seq, let kind = Kind(rawValue: state) else { return nil }
        let ascii = Array(source.utf8)
        func alnum(_ b: UInt8) -> Bool { (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) }
        guard (1...64).contains(ascii.count), alnum(ascii[0]),
              ascii.allSatisfy({ alnum($0) || $0 == 45 || $0 == 46 || $0 == 95 }) else { return nil }
        return Message(source: source, seq: seq, kind: kind)
    }

    /// Fixed 128-source lifetime ledger and at most one current / one pending notice.
    struct Engine {
        private var watermarks: [String: UInt64] = [:]
        private var pending: Notice?, current: Notice?
        private var lastTime: Double?
        func owns(_ id: UUID) -> Bool { current?.id == id }
        private mutating func time(_ now: Double) -> Bool {
            guard now.isFinite, now >= 0, lastTime.map({ now >= $0 }) ?? true else { return false }
            lastTime = now; return true
        }
        mutating func clear() -> [Event] {
            pending = nil
            guard let old = current else { return [] }; current = nil; return [.cancel(old.id)]
        }
        mutating func finish(_ id: UUID) -> [Event] {
            guard owns(id) else { return [] }; current = nil; return [.cancel(id)]
        }
        private mutating func context(_ c: Context, at now: Double, startPending: Bool) -> [Event] {
            if c.silent { return clear() }
            if let p = pending, now >= p.receivedAt + 10 { pending = nil }
            if c.busy {
                guard let old = current else { return [] }; current = nil; return [.cancel(old.id)]
            }
            if startPending, let p = pending {
                pending = nil; current = p; return [.play(p)]
            }
            return []
        }
        mutating func update(_ c: Context, at now: Double, startPending: Bool = true) -> [Event] {
            guard time(now) else { return clear() }
            return context(c, at: now, startPending: startPending)
        }
        mutating func receive(_ data: Data, context c: Context, at now: Double) -> [Event] {
            guard time(now) else { return clear() }
            var events = context(c, at: now, startPending: false)
            guard let m = AgentStatus.decode(data) else { return events }
            if let previous = watermarks[m.source] { guard m.seq > previous else { return events } }
            else if watermarks.count >= 128 { return events + [.diagnostic(L10n.t("app.agentStatus.sourcesFull.status"))] }
            watermarks[m.source] = m.seq
            events.append(.record(m))
            guard !c.silent else { return events }
            let next = Notice(id: UUID(), kind: m.kind, receivedAt: now)
            if c.busy { pending = next; return events }
            pending = nil
            if let old = current { events.append(.cancel(old.id)) }
            current = next; events.append(.play(next)); return events
        }
    }
}

/// Main-queue production binding shared by the executable and integration tests.
final class AgentStatusRuntime {
    private let connection: ConnectionRuntime, voice: Desktop.DictationInput, coordinator: Desktop.InputCoordinator
    private let scheduler: ConnectionScheduler, expiry: ConnectionTasks
    private let useLight: Bool, useHaptics: Bool
    private let lightBusy: () -> Bool, selfTesting: () -> Bool
    private let render: (AgentStatus.Kind?) -> Void, notice: (String) -> Void
    private var input: AgentStatusInput?, engine = AgentStatus.Engine(), running = false
    private var playing: (id: UUID, playback: HapticPlayback)?
    private var diagnostic: String?, diagnosticAt = -Double.infinity
    private(set) var kind: AgentStatus.Kind?

    init(connection: ConnectionRuntime, voice: Desktop.DictationInput, coordinator: Desktop.InputCoordinator,
         scheduler: ConnectionScheduler = .live, useLight: Bool = true, useHaptics: Bool = true,
         lightBusy: @escaping () -> Bool = { false }, selfTesting: @escaping () -> Bool = { false },
         render: @escaping (AgentStatus.Kind?) -> Void, notice: @escaping (String) -> Void = { print($0) }) {
        self.connection = connection; self.voice = voice; self.coordinator = coordinator; self.scheduler = scheduler
        self.useLight = useLight; self.useHaptics = useHaptics; self.lightBusy = lightBusy; self.selfTesting = selfTesting
        self.render = render; self.notice = notice; expiry = ConnectionTasks(scheduler)
    }
    func start(directory: String, io: AgentFileIO = .live) throws {
        guard !running else { return }
        let listener = try AgentStatusInput(directory: directory, scheduler: scheduler, io: io,
            notice: { [weak self] in self?.report($0) }, receive: { [weak self] data in self?.receive(data) },
            unavailable: { [weak self] in self?.clear() }, tick: { [weak self] in self?.refresh() })
        input = listener; running = true
        coordinator.onStatusContext = { [weak self] start in self?.refresh(startPending: start) }
        let others = connection.onStatusContext   // PadSession tells the app too
        connection.onStatusContext = { [weak self] in others(); self?.refresh() }
        listener.start(); notice(L10n.t("app.agentStatus.ready.status", ["directory": directory]))
    }
    private func context() -> AgentStatus.Context {
        .init(connected: connection.accepting, enabled: coordinator.session.state.enabled && connection.desktopEnabled,
              busy: coordinator.agentBusy || voice.busy || DualSenseHID.haptics.agentBusy || lightBusy() || selfTesting(),
              outputs: useLight || useHaptics)
    }
    func refresh(startPending: Bool = true) {
        guard running else { return }
        perform(engine.update(context(), at: scheduler.now(), startPending: startPending))
    }
    private func receive(_ data: Data) {
        guard running else { return }
        perform(engine.receive(data, context: context(), at: scheduler.now()))
    }
    private func report(_ text: String) {
        let now = scheduler.now()
        if text != diagnostic || now - diagnosticAt >= 5 {
            diagnostic = text; diagnosticAt = now; notice(text)
        }
    }
    private func ended(_ id: UUID, playback: HapticPlayback) {
        guard running, playing?.id == id, playing?.playback === playback else { return }
        perform(engine.finish(id))
    }
    private func clear() { perform(engine.clear()) }
    private func perform(_ events: [AgentStatus.Event]) {
        for event in events {
            switch event {
            case .record(let m): notice(L10n.t("app.agentStatus.received.status", ["source": m.source, "seq": m.seq, "kind": m.kind.rawValue]))
            case .diagnostic(let text): report(text)
            case .cancel(let id):
                guard playing?.id == id else { continue }
                let owner = playing!.playback
                playing = nil; kind = nil; expiry.cancel()
                owner.cancelAgent(id)
                if useLight, connection.accepting { render(nil) }
            case .play(let n):
                guard running, engine.owns(n.id), !context().silent, !context().busy else {
                    perform(engine.finish(n.id)); continue
                }
                let owner = DualSenseHID.haptics
                playing = (n.id, owner)
                owner.onAgentEnded = { [weak self, weak owner] id in
                    guard let owner else { return }; self?.ended(id, playback: owner)
                }
                let success = !useHaptics || ((try? owner.playAgent(named: n.kind.preset, token: n.id)) == true)
                guard success, running, engine.owns(n.id), playing?.id == n.id,
                      DualSenseHID.haptics === owner, !context().silent, !context().busy else {
                    perform(engine.finish(n.id)); continue
                }
                kind = n.kind
                if useLight { render(n.kind) }
                guard running, engine.owns(n.id), playing?.id == n.id, DualSenseHID.haptics === owner else { continue }
                guard let preset = try? HapticPresets.builtIn.preset(named: n.kind.preset),
                      let duration = preset.pulses.map({ $0.atMS + $0.durationMS }).max() else {
                    perform(engine.finish(n.id)); continue
                }
                expiry.cancel()
                expiry.add(max(duration / 1000, n.kind.lightSeconds ?? 0)) { [weak self, weak owner] in
                    guard let self, let owner else { return }; self.ended(n.id, playback: owner)
                }
            }
        }
    }
    func stop() {
        running = false; input?.stop(); input = nil; clear(); expiry.cancel()
    }
    deinit { stop() }
}
