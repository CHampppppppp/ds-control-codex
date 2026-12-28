// XP-312: the usage log, shared by every system (it was Sources/ds-pad/UsageLog.swift, moved with its behaviour kept):
// the events, the per-controller tracker, the runtime and the writer. What it needs of the system is the frontmost
// program (`UsageRuntime.system`, given by the app) and the desktop it observes (`UsageRuntime.control`); the file
// calls are DSBase's (`Files`, POSIX on macOS and the C runtime on Windows), the checksum DSBase's SHA256.
import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package struct UsageContext {
    package var layer: String
    package var app: String
    package var enabled: Bool
    package var sticksEnabled: Bool
    package var appSource: String
    package init(layer: String = "base", app: String = "", enabled: Bool = true,
         sticksEnabled: Bool = true, appSource: String = "notification_cache") {
        self.layer = layer; self.app = app; self.enabled = enabled
        self.sticksEnabled = sticksEnabled; self.appSource = appSource
    }
}

package struct UsageEvent: Codable {
    package var schema_version = 1
    package var ts: Int64
    package var event: String
    package var input: String
    package var layer: String
    package var action = ""
    package var hold_ms: Int?
    package var app: String
    package var enabled: Bool
    package var sticks_enabled: Bool
    package var session_id = ""
    package var device_id: String
    package var seq = 0
    package var pair_id: String
    package var kind: String
    package var phase: String
    package var cancelled = false
    package var reason = ""
    package var executed = false
    package var app_source: String
    package var command_id: String? = nil
    enum CodingKeys: String, CodingKey {
        case schema_version, ts, event, input, layer, action, hold_ms, app, enabled, sticks_enabled
        case session_id, device_id, seq, pair_id, kind, phase, cancelled, reason, executed, app_source, command_id
    }
    package func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schema_version, forKey: .schema_version); try c.encode(ts, forKey: .ts)
        try c.encode(event, forKey: .event); try c.encode(input, forKey: .input)
        try c.encode(layer, forKey: .layer); try c.encode(action, forKey: .action)
        if let hold_ms { try c.encode(hold_ms, forKey: .hold_ms) } else { try c.encodeNil(forKey: .hold_ms) }
        try c.encode(app, forKey: .app); try c.encode(enabled, forKey: .enabled)
        try c.encode(sticks_enabled, forKey: .sticks_enabled); try c.encode(session_id, forKey: .session_id)
        try c.encode(device_id, forKey: .device_id); try c.encode(seq, forKey: .seq)
        try c.encode(pair_id, forKey: .pair_id); try c.encode(kind, forKey: .kind)
        try c.encode(phase, forKey: .phase); try c.encode(cancelled, forKey: .cancelled)
        try c.encode(reason, forKey: .reason); try c.encode(executed, forKey: .executed)
        try c.encode(app_source, forKey: .app_source)
        try c.encodeIfPresent(command_id, forKey: .command_id)
    }
}

/// Pure, bounded per-device edge and gesture state. Repeated observations are idempotent.
package struct UsageTracker {
    package static let inputs = ["cross", "circle", "square", "triangle", "l1", "r1", "l2", "r2",
                         "l3", "r3", "up", "down", "left", "right", "options", "create", "touchpad"]
    private struct Pair {
        var id: String
        var input: String
        var kind = "physical"
        var since: Double?
        var action = ""
        var executed = false
        var commandID: String? = nil
    }
    private struct Device {
        var buttons: Set<String> = []
        var physical: [String: Pair] = [:]
        var recent: [String: Pair] = [:]
        var chords: [String: Pair] = [:]
        var context = UsageContext()
        var control = DesktopInput.State()
    }
    private var devices: [String: Device] = [:]
    private let namespace = UUID().uuidString
    private var serial = 0
    package init() {}

    private mutating func pair(_ input: String, kind: String = "physical", now: Double?) -> Pair {
        serial += 1
        return Pair(id: "\(namespace)-\(serial)", input: input, kind: kind, since: now,
                    action: kind == "chord" ? "none" : "")
    }
    private func event(_ p: Pair, device: String, context c: UsageContext, phase: String,
                       now: Double, ts: Int64, reason: String = "") -> UsageEvent {
        let cancelled = !reason.isEmpty || p.since == nil
        let duration = phase == "end" && !cancelled
            ? Int(min(Double(Int.max / 2), max(0, ((now - (p.since ?? now)) * 1000 + 0.000001).rounded(.down)))) : nil
        return UsageEvent(ts: ts, event: p.kind == "chord" ? "chord" : phase == "begin" ? "press" : "release",
                          input: p.input, layer: c.layer, action: p.action, hold_ms: duration,
                          app: c.app, enabled: c.enabled, sticks_enabled: c.sticksEnabled,
                          device_id: device, pair_id: p.id, kind: p.kind, phase: phase,
                          cancelled: cancelled, reason: p.since == nil ? "initial_held" : reason,
                          executed: p.executed, app_source: c.appSource, command_id:p.commandID)
    }
    package mutating func install(_ buttons: Set<String>, device: String = "1", context: UsageContext = .init(),
                          now: Double) -> [UsageEvent] {
        var d = Device(); d.buttons = buttons.intersection(Self.inputs); d.context = context
        for button in d.buttons { d.physical[button] = pair(button, now: nil) }
        devices[device] = d
        return []
    }
    package mutating func synchronizeControl(device: String, state: DesktopInput.State) {
        var d = devices[device] ?? Device(); d.control = state; devices[device] = d
    }
    package mutating func observe(_ raw: Set<String>, device: String = "1", context c: UsageContext = .init(),
                          now: Double, ts: Int64 = 0, outputs: [DesktopInput.Output] = [],
                          l2: Float = 0, r2: Float = 0) -> [UsageEvent] {
        var d = devices[device] ?? Device()
        let buttons = raw.intersection(Self.inputs)
        let pressed = buttons.subtracting(d.buttons)
        let released = d.buttons.subtracting(buttons)
        var result: [UsageEvent] = []
        // Natural member endings win over a simultaneous layer transition.
        for name in d.chords.keys.sorted() {
            guard let p = d.chords[name] else { continue }
            let members = Set(name.split(separator: "+").map(String.init))
            let safety = name == "r3+r2" || name == "l3+l2"
            let modifierReleased = safety && (name == "r3+r2" ? r2 < 0.2 : l2 < 0.2)
            let naturalRelease = safety ? released.contains(name == "r3+r2" ? "r3" : "l3")
                : !members.intersection(released).isEmpty
            if naturalRelease || modifierReleased {
                result.append(event(p, device: device, context: c, phase: "end", now: now, ts: ts))
                d.chords[name] = nil
            } else if !safety, c.layer != d.context.layer {
                result.append(event(p, device: device, context: c, phase: "end", now: now, ts: ts, reason: "layer_changed"))
                d.chords[name] = nil
            }
        }
        for button in released.sorted() {
            if let p = d.physical.removeValue(forKey: button) {
                result.append(event(p, device: device, context: c, phase: "end", now: now, ts: ts))
                d.recent[button] = p
            }
        }
        for button in pressed.sorted() {
            let p = pair(button, now: now)
            d.physical[button] = p; d.recent[button] = nil
            result.append(event(p, device: device, context: c, phase: "begin", now: now, ts: ts))
            let macroActions: Set<String> = ["cross", "circle", "square", "triangle", "up", "down", "left", "right", "r3", "create", "options", "r1", "r2", "l3"]
            if c.layer == "macro", d.context.layer == "macro", buttons.contains("l1"), macroActions.contains(button) {
                let name = "l1+\(button)"
                let chord = pair(name, kind: "chord", now: now)
                d.chords[name] = chord
                result.append(event(chord, device: device, context: c, phase: "begin", now: now, ts: ts))
            }
        }
        for output in outputs {
            if case .layer(let from, let to) = output {
                result.append(UsageEvent(ts: ts, event: "layer", input: "\(Self.layer(from))->\(Self.layer(to))",
                                         layer: c.layer, app: c.app, enabled: c.enabled, sticks_enabled: c.sticksEnabled,
                                         device_id: device, pair_id: "", kind: "state", phase: "", app_source: c.appSource))
            }
            if case .state(let state) = output {
                if state.layer != d.control.layer, !outputs.contains(where: { if case .layer = $0 { return true }; return false }) {
                    result.append(UsageEvent(ts: ts, event: "layer", input: "\(Self.layer(d.control.layer))->\(Self.layer(state.layer))",
                                             layer: c.layer, app: c.app, enabled: c.enabled, sticks_enabled: c.sticksEnabled,
                                             device_id: device, pair_id: "", kind: "state", phase: "", app_source: c.appSource))
                }
                for (changed, name, action) in [(state.enabled != d.control.enabled, "r3+r2", "desktop_toggle"),
                                               (state.sticksEnabled != d.control.sticksEnabled, "l3+l2", "sticks_toggle")] where changed {
                    var p = pair(name, kind: "chord", now: now)
                    p.action = action; p.executed = true
                    if let prior = d.chords.removeValue(forKey: name) {
                        result.append(event(prior, device: device, context: c, phase: "end", now: now, ts: ts))
                    }
                    d.chords[name] = p
                    result.append(event(p, device: device, context: c, phase: "begin", now: now, ts: ts))
                    var safety = event(p, device: device, context: c, phase: "begin", now: now, ts: ts)
                    safety.event = "safety"; safety.kind = "state"; safety.pair_id = ""
                    result.append(safety)
                }
                d.control = state
            }
            if let (button, action) = Self.action(output) {
                result += associate(button, action: action, device: device, context: c, now: now, ts: ts, data: &d)
            }
        }
        d.buttons = buttons; d.context = c; devices[device] = d
        return result
    }
    private func associate(_ button: String, action: String, device: String, context: UsageContext,
                           now: Double, ts: Int64, data d: inout Device) -> [UsageEvent] {
        guard var p = d.physical[button] ?? d.recent[button], !p.executed, p.since != nil else { return [] }
        p.executed = true; p.action = action
        if d.physical[button] != nil { d.physical[button] = p } else { d.recent[button] = p }
        var e = event(p, device: device, context: context, phase: "action", now: now, ts: ts)
        e.event = "action"
        return [e]
    }
    package mutating func associate(_ button: String, action: String, device: String = "1", context: UsageContext,
                            now: Double, ts: Int64) -> [UsageEvent] {
        guard var d = devices[device] else { return [] }
        let result = associate(button, action: action, device: device, context: context, now: now, ts: ts, data: &d)
        devices[device] = d
        return result
    }
    package static func validCommandID(_ id:String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    package func commandTicket(device:String = "1") -> String? {
        guard let p=devices[device]?.physical["cross"], p.since != nil, !p.executed else { return nil }
        return p.id
    }
    package mutating func commandInserted(_ id:String, device:String = "1", pairID:String? = nil,
                                  now:Double, ts:Int64) -> [UsageEvent] {
        guard Self.validCommandID(id), var d=devices[device], var p=d.physical["cross"],
              p.since != nil, !p.executed, pairID == nil || pairID == p.id else { return [] }
        p.executed=true; p.action="command_insert"; p.commandID=id; d.physical["cross"]=p
        devices[device]=d
        var e=event(p,device:device,context:d.context,phase:"action",now:now,ts:ts); e.event="action"
        return [e]
    }
    package mutating func cancel(device: String = "1", reason: String, now: Double, ts: Int64 = 0) -> [UsageEvent] {
        guard let d = devices.removeValue(forKey: device) else { return [] }
        return (Array(d.physical.values) + Array(d.chords.values)).filter { $0.since != nil }.sorted { $0.id < $1.id }.map {
            event($0, device: device, context: d.context, phase: "end", now: now, ts: ts, reason: reason)
        }
    }
    package static func layer(_ layer: DesktopInput.Layer) -> String {
        switch layer { case .base: return "base"; case .macro: return "macro"; case .disabled: return "disabled" }
    }
    private static func action(_ output: DesktopInput.Output) -> (String, String)? {
        switch output {
        case .optionsAction(_,let action):return action == .none ? nil:("options",action.logName)
        case .configured(let source,let action,let down):
            guard action != .none,down != false,!source.hasPrefix("rightStick") else {return nil}
            return (source,action.logName)
        case .confirmReturn:return ("r2","confirm_return")
        case .shortcut(let shortcut):
            switch shortcut {
            case .paste:return ("cross","macro_paste")
            case .copy:return ("square","macro_copy")
            case .undo:return ("triangle","macro_undo")
            case .selectAll:return ("create","macro_select_all")
            case .redo:return ("l3","macro_redo")
            case .cut:return ("circle","macro_cut")
            case .save:return ("options","macro_save")
            case .interrupt:return ("up","macro_interrupt")
            case .reset:return ("r3","macro_reset")
            case .zoomIn,.zoomOut,.screenshot_full,.screenshot_area:return nil // No invented physical stick samples; never from a fixed key.
            }
        case .symbol(let symbol):return symbol == .slash ? ("r1","symbol_slash"):("r2","symbol_at")
        case .switcher(let action):
            switch action {
            case .begin:return ("r1","app_switch_begin")
            case .left:return ("left","app_switch_left")
            case .right:return ("right","app_switch_right")
            case .cancel:return ("circle","app_switch_cancel")
            case .confirm:return nil
            }
        case .mouse(let button, true):
            switch button { case .left: return ("cross", "mouse_left"); case .right: return ("circle", "mouse_right"); case .center: return ("l3", "mouse_middle") }
        case .key(let key):
            switch key {
            case .lineBreak: return ("square", "shift_return"); case .enter: return ("square", "return"); case .backspace: return ("triangle", "backspace")
            case .window: return ("l1", "cmd_grave"); case .app: return ("r1", "cmd_tab")
            case .tab: return ("options", "tab"); case .backTab: return ("create", "shift_tab")
            case .escape:return ("options","escape");case .space:return ("touchpad","space")
            case .up: return ("up", "arrow_up"); case .down: return ("down", "arrow_down")
            case .left: return ("left", "arrow_left"); case .right: return ("right", "arrow_right")
            }
        default: return nil
        }
    }
}

/// Main-queue integration. Hardware actions never depend on log admission or completion.
package enum UsageRuntime {
    private struct Device {
        var id: String
        var last: UsageSnapshot
    }
    private static var devices: [ObjectIdentifier: Device] = [:]
    private static var tracker = UsageTracker()
    private static var writer: UsageWriter?
    private static var appCache: UsageAppCache?
    private static var stopped = false
    package static var available:Bool { !stopped && writer != nil }
    package private(set) static var ready = false
    private static var finishing = false
    private static var nextDevice = 0
    private static var now: Double { AppEngine.clock.now }
    private static var ts: Int64 { Int64(AppEngine.clock.wallNow.timeIntervalSince1970 * 1000) }

    package static func start(options: UsageOptions, budget: UsageWriter.Budget? = nil, completion: @escaping () -> Void) {
        appCache = UsageAppCache(enabled: !options.noApp, initial: options.noApp ? "" : system.frontApp(), watch: system.watchFrontApp)
        DispatchQueue.global(qos: .utility).async {
            let opened = try? UsageWriter.open(url: options.url, budget: budget)
            if opened == nil {
                FileHandle.standardError.write(Data(L10n.t("app.usageLog.init.error").utf8))
            }
            AppEngine.loop.post {
                writer = opened; stopped = opened == nil; ready = true; completion()
            }
        }
    }
    /// XP-312: what the log needs of this system. Each part does nothing until the app gives it.
    package struct System {
        /// The frontmost program's id (a bundle ID on macOS), "" when there is none.
        package var frontApp: () -> String = { "" }
        /// Calls back with each program that comes to the front, until the returned cancel is called.
        package var watchFrontApp: (@escaping (String?) -> Void) -> () -> Void = { _ in {} }
        package init() {}
    }
    package static var system = System()
    /// The desktop whose controller and layer the log records (the app's one `DesktopControl`).
    package static var control: () -> DesktopControl? = { nil }
    private static func context(_ controller: PadDevice) -> UsageContext {
        var c = appCache?.context() ?? UsageContext()
        if let desktop = control(), desktop.controller === controller {
            let state = desktop.session.state
            c.layer = UsageTracker.layer(state.layer); c.enabled = state.enabled; c.sticksEnabled = state.sticksEnabled
        } else { c.layer = "disabled"; c.enabled = false; c.sticksEnabled = false }
        return c
    }
    private static func submit(_ events: [UsageEvent]) {
        guard !stopped, let writer else { return }
        if !writer.submit(events) { stopped = true }
    }
    package static func attach(_ controller: PadDevice) {
        let identity = ObjectIdentifier(controller)
        guard devices[identity] == nil else { return }
        nextDevice += 1
        let id = String(nextDevice), sample = UsageSnapshot(controller.frame)
        devices[identity] = Device(id: id, last: sample)
        submit(tracker.install(sample.buttons, device: id, context: context(controller), now: now))
    }
    /// Every decoded frame; only a change of buttons or triggers is an observation.
    package static func frame(_ controller: PadDevice) {
        guard let device = devices[ObjectIdentifier(controller)], UsageSnapshot(controller.frame) != device.last else { return }
        physical(controller)
    }
    package static func physical(_ controller: PadDevice, outputs: [DesktopInput.Output] = [], initial: Bool = false) {
        let identity = ObjectIdentifier(controller)
        guard !finishing, !stopped, let device = devices[identity] else { return }
        if initial, let desktop = control() { tracker.synchronizeControl(device: device.id, state: desktop.session.state) }
        let sample = UsageSnapshot(controller.frame)
        devices[identity]?.last = sample
        submit(tracker.observe(sample.buttons, device: device.id, context: context(controller), now: now, ts: ts,
                               outputs: outputs, l2: sample.l2, r2: sample.r2))
    }
    package static func voice(_ controller: PadDevice, button: String) {
        physical(controller)
        guard !finishing, !stopped, let device = devices[ObjectIdentifier(controller)] else { return }
        let aliases = ["a": "cross", "b": "circle", "x": "square", "y": "triangle", "menu": "options", "options": "create"]
        submit(tracker.associate(aliases[button] ?? button, action: "dictation", device: device.id,
                                 context: context(controller), now: now, ts: ts))
    }
    package static func space(_ controller:PadDevice) {
        physical(controller)
        guard !finishing,!stopped,let device=devices[ObjectIdentifier(controller)] else {return}
        submit(tracker.associate("touchpad",action:"space",device:device.id,context:context(controller),now:now,ts:ts))
    }
    package static func touchpadAction(_ controller:PadDevice,_ action:Configuration.Action) {
        physical(controller)
        guard !finishing,!stopped,let device=devices[ObjectIdentifier(controller)] else {return}
        submit(tracker.associate("touchpad",action:action.logName,device:device.id,context:context(controller),now:now,ts:ts))
    }
    package static func commandTicket(_ controller:PadDevice) -> String? {
        guard !finishing, !stopped, let device=devices[ObjectIdentifier(controller)] else { return nil }
        return tracker.commandTicket(device:device.id)
    }
    package static func commandInserted(_ id:String, controller:PadDevice, ticket:String) {
        guard !finishing, !stopped, let device=devices[ObjectIdentifier(controller)] else { return }
        submit(tracker.commandInserted(id,device:device.id,pairID:ticket,now:now,ts:ts))
    }
    package static func cancel(_ controller: PadDevice, reason: String, remove: Bool = false) {
        let identity = ObjectIdentifier(controller)
        guard let device = devices[identity] else { return }
        submit(tracker.cancel(device: device.id, reason: reason, now: now, ts: ts))
        if remove { devices[identity] = nil }
        else { _ = tracker.install(UsageSnapshot(controller.frame).buttons, device: device.id, context: context(controller), now: now) }
    }
    package static func finish(_ completion: @escaping () -> Void) {
        guard !finishing else { return }
        for device in devices.values {
            submit(tracker.cancel(device: device.id, reason: "shutdown", now: now, ts: ts))
        }
        finishing = true
        guard let writer else { completion(); return }
        // A blocked disk may not hold controller cleanup or process exit indefinitely.
        var exited = false
        let exitOnce = { if !exited { exited = true; completion() } }
        writer.finish { _ in AppEngine.loop.post(exitOnce) }
        AppEngine.loop.schedule(after: 2, exitOnce)
    }
}

package final class UsageAppCache {
    private var bundleID: String
    private let enabled: Bool
    private var stopWatching: () -> Void = {}
    /// `watch` calls back with each program that comes to the front (on the main queue) until its cancel is called.
    package init(enabled: Bool, initial: String, watch: (@escaping (String?) -> Void) -> () -> Void) {
        self.enabled = enabled; bundleID = enabled ? initial : ""
        if enabled { stopWatching = watch { [weak self] in self?.observe(bundleID: $0) } }
    }
    deinit { stopWatching() }
    package func observe(bundleID: String?) { self.bundleID = enabled ? bundleID ?? "" : "" }
    package func context() -> UsageContext {
        .init(app: bundleID, appSource: !enabled ? "disabled" : bundleID.isEmpty ? "unavailable" : "notification_cache")
    }
}

package struct UsageSnapshot: Equatable {
    package var buttons: Set<String> = []
    package var l2: Float = 0
    package var r2: Float = 0
    package init(_ frame: PadFrame?) {
        guard let state = frame?.state else { return }
        // The log's names: "options" is the Options button, "create" the Create button.
        let named: [(String, Buttons)] = [
            ("cross", .cross), ("circle", .circle), ("square", .square), ("triangle", .triangle),
            ("l1", .l1), ("r1", .r1), ("l2", .l2), ("r2", .r2), ("l3", .l3), ("r3", .r3), ("options", .options),
            ("create", .create), ("up", .dpadUp), ("down", .dpadDown), ("left", .dpadLeft), ("right", .dpadRight),
            ("touchpad", .touchpad)
        ]
        buttons = Set(named.compactMap { state.buttons.contains($0.1) ? $0.0 : nil })
        l2 = Float(state.l2); r2 = Float(state.r2)
    }
}

package struct UsageFileIO {
    package var write: (Int32, UnsafeRawPointer, Int) -> Int
    package var sync: (Int32) -> Int32
    package var replace: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    package init(write: @escaping (Int32, UnsafeRawPointer, Int) -> Int, sync: @escaping (Int32) -> Int32) { self.write = write; self.sync = sync }
    package static var live: UsageFileIO { .init(write: { Files.systemWrite($0, $1, $2) }, sync: { Files.systemSync($0) }) }
}

package struct UsageManifest: Codable {
    package var schema_version = 1
    package var session_id: String
    package var status: String
    package var start: UInt64
    package var end: UInt64?
    package var count: Int = 0
    package var sha256: String?
}

/// Only submit touches the control thread; all encoding and disk work runs on queue.
package final class UsageWriter {
    /// Opt-in application storage limit. CLI callers keep the original unlimited policy.
    package struct Budget {
        package let dataBytes: UInt64, metadataBytes: UInt64
        package let metadataFiles: Int
        package init(dataBytes: UInt64, metadataBytes: UInt64 = 65536, metadataFiles: Int = 64) {
            self.dataBytes=dataBytes; self.metadataBytes=metadataBytes; self.metadataFiles=metadataFiles
        }
    }
    package let sessionID = UUID().uuidString
    private let url: URL
    private let capacity: Int
    private let io: UsageFileIO
    private let budget: Budget?
    private let queue = DispatchQueue(label: "ds-pad.usage-writer", qos: .utility)
    private let mutex = NSLock()
    private var pending: [[UsageEvent]] = []
    private var pendingCount = 0
    private var scheduled = false
    private var failed = false
    private var accepting = true
    private var producerStopped = false // Sole producer (main thread) owns this latch.
    /// Events submitted while the worker held the lock. Producer-owned like `producerStopped`: handed on, in order, with
    /// the next submit that gets the lock, or at finish. A busy lock under load used to stop the log for the session.
    private var carried: [[UsageEvent]] = [], carriedCount = 0
    private var finished = false
    private var fd: Int32 = -1
    private var lockFD: Int32 = -1
    private var count = 0
    private var bytes: UInt64 = 0
    private var hash = DSBase.SHA256()
    private var manifest: UsageManifest
    private let alert: (String) -> Void
    private static let diagnostics = DispatchQueue(label: "ds-pad.usage-diagnostics", qos: .utility)

    package static func metadataDirectory(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-sessions", isDirectory: true)
    }
    private var manifestURL: URL { Self.metadataDirectory(for: url).appendingPathComponent(sessionID + ".json") }
    private var openURL: URL { Self.metadataDirectory(for: url).appendingPathComponent(sessionID + ".open") }
    package static func open(url: URL, capacity: Int = 4096, io: UsageFileIO = .live, budget: Budget? = nil,
                     alert: @escaping (String) -> Void = { message in
                         FileHandle.standardError.write(Data((message + "\n").utf8))
                     }) throws -> UsageWriter {
        try UsageWriter(url: url, capacity: capacity, io: io, budget: budget, alert: alert)
    }
    private init(url: URL, capacity: Int, io: UsageFileIO, budget: Budget?, alert: @escaping (String) -> Void) throws {
        self.url = url; self.capacity = max(1, capacity); self.io = io; self.alert = alert
        self.budget=budget
        manifest = UsageManifest(session_id: "", status: "active", start: 0)
        var initialized = false
        defer {
            if !initialized {
                if fd >= 0 { Files.closeDescriptor(fd); fd = -1 }
                if lockFD >= 0 { Files.closeDescriptor(lockFD); lockFD = -1 }
            }
        }
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let directory = Self.metadataDirectory(for: url)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        lockFD = Files.lockExclusive(url.path + ".lock")
        guard lockFD >= 0 else { throw failure("writer lock unavailable") }
        fd = Files.openAppendDescriptor(url.path)
        guard fd >= 0 else { throw failure("log unavailable") }
        let offset = Files.endOffset(fd)
        guard offset >= 0 else { throw failure("log offset unavailable") }
        if let budget {
            guard UInt64(offset)<=budget.dataBytes else {throw failure("log budget exhausted")}
            // Reserve both final markers and an atomic-replacement temporary file.
            // A manifest is capped at 2 KiB, so two copies plus the guard fit 8 KiB.
            var total:UInt64=8192, files=3
            for item in try fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) {
                guard let info=try? Files.facts(item.path),info.kind == .file,info.size>=0,
                      UInt64(info.size)<=budget.metadataBytes,
                      total<=budget.metadataBytes-UInt64(info.size) else {throw failure("metadata budget exhausted")}
                total += UInt64(info.size); files += 1
                guard files<=budget.metadataFiles else {throw failure("metadata budget exhausted")}
            }
            guard total<=budget.metadataBytes,files<=budget.metadataFiles else {throw failure("metadata budget exhausted")}
        }
        manifest = UsageManifest(session_id: sessionID, status: "active", start: UInt64(offset))
        try saveManifest(manifest)
        // Immutable fail-closed guard: a partially synced completion cannot look sealed.
        try Data("active".utf8).write(to: openURL, options: .atomic)
        for path in [openURL, directory] {
            let handle = Files.openReadDescriptor(path.path)
            guard handle >= 0 else { throw failure("active guard unavailable") }
            let result = io.sync(handle); Files.closeDescriptor(handle)
            guard result == 0 else { throw failure("active guard sync failed") }
        }
        initialized = true
    }
    deinit { if fd >= 0 { Files.closeDescriptor(fd) }; if lockFD >= 0 { Files.closeDescriptor(lockFD) } }
    private func failure(_ message: String) -> NSError { NSError(domain: "UsageLog", code: Int(Files.lastErrorCode), userInfo: [NSLocalizedDescriptionKey: message]) }
    private func saveManifest(_ value: UsageManifest) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data=try encoder.encode(value)
        if budget != nil, data.count>2048 {throw failure("manifest budget exhausted")}
        try io.replace(data, manifestURL)
        for path in [manifestURL, Self.metadataDirectory(for: url), url.deletingLastPathComponent()] {
            let handle = Files.openReadDescriptor(path.path)
            guard handle >= 0 else { throw failure("integrity marker unavailable") }
            let result = io.sync(handle); Files.closeDescriptor(handle)
            guard result == 0 else { throw failure("integrity marker sync failed") }
        }
    }
    /// Tests: runs `body` while the worker's lock is held, as a drain in progress would.
    package func whileLocked(_ body: () -> Void) { mutex.lock(); body(); mutex.unlock() }
    private func warn() {
        let callback = alert
        Self.diagnostics.async { callback(L10n.t("app.usageLog.stopped.status")) }
    }
    @discardableResult package func submit(_ events: [UsageEvent]) -> Bool {
        // The main-thread producer owns producerStopped; worker state stays under mutex.
        guard !producerStopped else { return false }
        if events.isEmpty { return true }
        guard mutex.try() else {
            // Never wait on the input path: keep them until the lock is free, within the same capacity.
            guard carriedCount + events.count <= capacity else { producerStopped = true; warn(); return false }
            carried.append(events); carriedCount += events.count
            return true
        }
        guard accepting, !failed, !finished else { mutex.unlock(); return false }
        let incoming = carriedCount + events.count
        guard incoming <= capacity - pendingCount else {
            accepting = false; failed = true; producerStopped = true; mutex.unlock(); warn(); return false
        }
        pending.append(contentsOf: carried); pending.append(events); pendingCount += incoming
        carried = []; carriedCount = 0
        let start = !scheduled && !pending.isEmpty
        if start { scheduled = true }
        mutex.unlock()
        if start { queue.async { self.drain() } }
        return true
    }
    private func drain() {
        while true {
            mutex.lock()
            if pending.isEmpty { scheduled = false; mutex.unlock(); return }
            let batches = pending; pending = []; pendingCount = 0
            mutex.unlock()
            for batch in batches {
                for var event in batch {
                    event.session_id = sessionID; event.seq = count + 1
                    do {
                        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                        var data = try encoder.encode(event); data.append(10)
                        if let budget {
                            let used=manifest.start+bytes
                            guard used<=budget.dataBytes,UInt64(data.count)<=budget.dataBytes-used else {
                                throw failure("log budget exhausted")
                            }
                        }
                        try data.withUnsafeBytes { raw in
                            guard let base = raw.baseAddress else { return }
                            var offset = 0
                            while offset < raw.count {
                                let written = io.write(fd, base.advanced(by: offset), raw.count - offset)
                                if written < 0, Files.interrupted { continue }
                                guard written > 0, written <= raw.count - offset else { throw failure("log write failed") }
                                offset += written
                            }
                        }
                        hash.update(data); bytes += UInt64(data.count); count += 1
                    } catch {
                        mutex.lock(); let first = !failed; failed = true; accepting = false
                        pending = []; pendingCount = 0; mutex.unlock()
                        if first { warn() }
                        return
                    }
                }
            }
        }
    }
    package func finish(_ completion: @escaping (Bool) -> Void) {
        // Called outside the hot input path. Never wait for filesystem completion here.
        mutex.lock()
        var producerFailed = producerStopped
        if !carried.isEmpty, !producerFailed {
            if accepting, !failed, !finished, carriedCount <= capacity - pendingCount {
                pending.append(contentsOf: carried); pendingCount += carriedCount
            } else { producerFailed = true }
            carried = []; carriedCount = 0
        }
        accepting = false; mutex.unlock()
        queue.async {
            self.drain()
            self.mutex.lock()
            let bad = self.failed || self.finished || producerFailed
            self.finished = true
            self.mutex.unlock()
            var complete = false
            if !bad, self.io.sync(self.fd) == 0 {
                var value = self.manifest
                value.status = "complete"; value.end = value.start + self.bytes; value.count = self.count
                value.sha256 = DSBase.SHA256.hexadecimal(self.hash.finalize())
                do {
                    try self.saveManifest(value)
                    // Last commit step. No fallible persistence step follows this unlink.
                    // A crash resurrecting this unsynced deletion is conservatively incomplete.
                    guard Files.remove(self.openURL.path) else { throw self.failure("seal guard remains") }
                    complete = true
                }
                catch {
                    // Best effort restore; an active marker remains sufficient when writes fail.
                    try? self.saveManifest(self.manifest)
                }
            }
            if !complete, !bad { self.warn() }
            if self.fd >= 0 { Files.closeDescriptor(self.fd); self.fd = -1 }
            if self.lockFD >= 0 { Files.closeDescriptor(self.lockFD); self.lockFD = -1 }
            completion(complete)
        }
    }
}
