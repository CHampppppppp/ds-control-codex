// HelperState.swift — what the root helper ds-control-audiod decides, without XPC (ds5_shared.h has the protocol).
//
// Two kinds of peer, one active each (the latest to say hello): the HAL plug-in and the App. The plug-in's IO
// becomes leases for the App; the App's Bluetooth controller becomes presence for the plug-in; the App alone holds
// the link rhythm and the peer-to-peer radio pause (two Macs linked: AWDL off). Everything the App or the plug-in
// started ends when it goes away.

public struct HelperState: Equatable {
    public enum Effect: Equatable {
        case lease(app: Int, mic: Bool, speaker: Bool)
        case presence(plugin: Int, connected: Bool)
        case link(fast: Bool)
        /// HANDOFF-RADIO: hold AirDrop / Handoff's peer-to-peer radio (AWDL) down, or give it back.
        case quietRadio(Bool)
        case cancel(Int)
    }
    public enum Request: String { case micStart = "mic_start", micStop = "mic_stop", speakerStart = "speaker_start", speakerStop = "speaker_stop" }
    public static let ok = 0, noDevice = -1, io = -3

    public private(set) var plugin: Int?, app: Int?
    public private(set) var mic = false, speaker = false
    public private(set) var bluetooth = false, fast = false, quiet = false
    public init() {}

    /// The plug-in's devices exist only while the App holds a Bluetooth controller.
    public var connected: Bool { app != nil && bluetooth }

    public mutating func pluginHello(_ id: Int) -> [Effect] {
        var effects: [Effect] = []
        if let old = plugin, old != id { effects.append(.cancel(old)); effects += setLeases(mic: false, speaker: false) }
        plugin = id
        return effects
    }

    public mutating func appHello(_ id: Int) -> [Effect] {
        var effects: [Effect] = []
        if let old = app, old != id { effects.append(.cancel(old)); effects += appLeft() }
        app = id
        effects.append(.lease(app: id, mic: mic, speaker: speaker))
        return effects
    }

    /// A plug-in request: its status and what follows.
    public mutating func request(_ request: Request, from id: Int) -> (status: Int, effects: [Effect]) {
        guard id == plugin else { return (Self.io, []) }
        switch request {
        case .micStart, .speakerStart:
            guard connected else { return (Self.noDevice, []) }
            return (Self.ok, request == .micStart ? setLeases(mic: true, speaker: speaker) : setLeases(mic: mic, speaker: true))
        case .micStop: return (Self.ok, setLeases(mic: false, speaker: speaker))
        case .speakerStop: return (Self.ok, setLeases(mic: mic, speaker: false))
        }
    }

    public mutating func presence(_ bluetooth: Bool, from id: Int) -> [Effect] {
        guard id == app, bluetooth != self.bluetooth else { return [] }
        let before = connected
        self.bluetooth = bluetooth
        var effects: [Effect] = []
        if !bluetooth { effects += setLeases(mic: false, speaker: false) }
        if let plugin, connected != before { effects.append(.presence(plugin: plugin, connected: connected)) }
        return effects
    }

    public mutating func link(fast: Bool, from id: Int) -> [Effect] {
        guard id == app, fast != self.fast else { return [] }
        self.fast = fast
        return [.link(fast: fast)]
    }

    /// HANDOFF-RADIO: while the App drives the other Mac or is driven by it, AWDL's channel hops stall Wi-Fi for
    /// 100–600 ms every half second (measured 2026-11-26); the link only stays smooth with it down.
    public mutating func quietRadio(_ on: Bool, from id: Int) -> [Effect] {
        guard id == app, on != quiet else { return [] }
        quiet = on
        return [.quietRadio(on)]
    }

    /// A peer's connection ended.
    public mutating func gone(_ id: Int) -> [Effect] {
        if id == plugin { plugin = nil; return setLeases(mic: false, speaker: false) }
        if id == app { return appLeft() }
        return []
    }

    private mutating func appLeft() -> [Effect] {
        let before = connected
        app = nil; bluetooth = false
        var effects = setLeases(mic: false, speaker: false)
        if fast { fast = false; effects.append(.link(fast: false)) }
        if quiet { quiet = false; effects.append(.quietRadio(false)) }
        if let plugin, before { effects.append(.presence(plugin: plugin, connected: false)) }
        return effects
    }

    private mutating func setLeases(mic: Bool, speaker: Bool) -> [Effect] {
        guard mic != self.mic || speaker != self.speaker else { return [] }
        self.mic = mic; self.speaker = speaker
        return app.map { [.lease(app: $0, mic: mic, speaker: speaker)] } ?? []
    }
}
