// A controller connected to a desktop, with nothing of a system behind it: what is pressed goes in as reports, and the keys,
// clicks and moves that would be sent come out in order. Any of them can be made to fail.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PALTesting

/// The one desktop and the one controller under test, as the app has one of each. A `ConnectionRig` puts itself here and puts
/// back what it found.
enum Desk {
    static let parts = DeskParts(open: { _ in false }, media: { _ in }, lockScreen: { $0.send(key: DSConfig.Key(macCode: 12)!, modifiers: [.primary, .control]) },
                                 switchWindow: .absent(because: "a test of the rules"), dictationAllowed: .absent(because: "a test of the rules"),
                                 scrollBar: { _, _, answer in answer(nil) })
    static var connection = HIDConnection(system: FakeHIDSystem().system)
    static let output = PadOutput.app(connection: { connection })
    static let control: DesktopControl = DesktopControl(
        host: .app(parts, output: output, scroll: { control.pointer.scroll(dx: $0, dy: $1) }, location: { CGPoint(x: 5, y: 5) }),
        coordinator: { coordinator() }, pointer: {
            let pointer = PointerOutput(injector: SentInjector { event in
                if refuseMouse(event.type) { throw InjectionRefusal.failed("refused by the test") }
                try post(event)
            }, clock: AppEngine.clock, bounds: { CGRect(x: 0, y: 0, width: 1920, height: 1080) })
            pointer.location = { CGPoint(x: 5, y: 5) }
            return pointer
        })
    static let host = InputHost.app(parts, output: output, desk: { control })
    /// Where the pointer's events go.
    static var post: (SentEvent) throws -> Void = { _ in }
    /// The system cannot make this event: it goes nowhere.
    static var refuseMouse: (SentEvent.Kind) -> Bool = { _ in false }

    static var session: DesktopSession { get { control.session } set { control.session = newValue } }
    static var dryRun: Bool { get { control.dryRun } set { control.dryRun = newValue } }

    /// A Mac's keyboard on every system: the shortcuts, the switcher and the numbers of the keys. `create` is asked for every
    /// event of a transaction before the first is posted.
    static func keyboard(configuration: Configuration = .builtIn, create: @escaping (Int64, Bool) -> Bool = { _, _ in true },
                         post: @escaping (SentEvent) throws -> Void) -> KeyOutput {
        let keyboard = KeyOutput(configuration: configuration, injector: SentInjector(post: post),
                                 resolve: { key in key.macCode.map { InputKey(name: key.name, code: UInt16($0)) } }, makeable: { create(Int64($0.code), $1) })
        keyboard.system = .mac; keyboard.switcher = .primary
        return keyboard
    }
    /// The input rules on that keyboard and this pointer; what the system says of itself only when it is told.
    static func coordinator(configuration: Configuration = .builtIn, keyboard: KeyOutput? = nil,
                            target: @escaping () -> InputCoordinator.Target? = { .init(pid: 1, launch: 1) }, sessionAvailable: @escaping () -> Bool = { true },
                            optionsScheduler: ConnectionScheduler = .live, readOptions: (() -> DesktopInput.Snapshot?)? = nil) -> InputCoordinator {
        InputCoordinator(configuration: configuration, keyboard: keyboard ?? Self.keyboard(configuration: configuration, post: { try post($0) }), host: host,
                         surroundings: nil, target: target, sessionAvailable: sessionAvailable, optionsScheduler: optionsScheduler, readOptions: readOptions)
    }
    static func runtime(hid: HIDConnection, scheduler: ConnectionScheduler, voice: DictationInput, voiceButtonName: String, autoSend: Bool,
                        desktop: Bool = true, foreground: any ForegroundApp = FakeDesktopApps(), onFeedback: @escaping ([DesktopInput.Output]) -> Void = { _ in },
                        notice: @escaping (String) -> Void = { _ in }, configuration: Configuration = .builtIn, audio: BluetoothAudioRegion = .none) -> ConnectionRuntime {
        ConnectionRuntime(host: .init(desk: control, feedback: output, foreground: foreground, decoder: { PadMicDecoder() }, encoder: { PadSpeakerEncoder() }),
                          hid: hid, scheduler: scheduler, voice: voice, voiceButtonName: voiceButtonName, autoSend: autoSend, desktop: desktop,
                          onFeedback: onFeedback, notice: notice, configuration: configuration, audio: audio)
    }
}

final class ConnectionRig {
    let clock = ConnectionClock(), hardware = FakeHIDSystem()
    /// The pad whose controls tests press; its reports reach the endpoint last connected.
    let controller = FakePad()
    private(set) var plugged: (UInt64, String)?
    private var r3 = false
    private let found = (coordinator: Desk.control.coordinator, touch: Desk.control.touchConfiguration, hid: Desk.connection, post: Desk.post, refuse: Desk.refuseMouse)
    var events: [SentEvent] = [], fn: [Bool] = [], notices: [String] = []
    /// Whether the system can make a key's event.
    var keyFactory: ((Int64, Bool) -> Bool)?
    var keyBoundary: ((SentEvent) throws -> Void)?
    var target: InputCoordinator.Target? = .init(pid: 1, launch: 1)
    var sessionUsable = true
    var onFn: ((Bool) -> Void)?
    var failFnDown = false
    var failKey = false, failFn = false, failMouse = false, keyFaults = 0, fnFaults = 0, mouseFaults = 0
    var suspended = 0
    private(set) var runtime: ConnectionRuntime!, hid: HIDConnection!, voice: DictationInput!

    init(voiceButtonName: String = "touchpad", desktop: Bool = true, configuration: Configuration = .builtIn, autoSend: Bool = true,
         audio: BluetoothAudioRegion = .none) {
        enum Failure: Error { case injected }
        let control = Desk.control
        control.shutdown(); control.installed = false
        control.coordinator = Desk.coordinator(configuration: configuration, keyboard: Desk.keyboard(configuration: configuration, create: { [unowned self] code, down in
            keyFactory?(code, down) ?? true
        }, post: { [unowned self] event in
            try keyBoundary?(event)
            events.append(event)
            if failKey && KeyboardEventObservation.isRelease(event) { keyFaults += 1; throw Failure.injected }
        }), target: { [unowned self] in target }, sessionAvailable: { [unowned self] in sessionUsable })
        control.dryRun = false
        Desk.post = { [unowned self] in events.append($0) }
        Desk.refuseMouse = { [unowned self] type in
            guard failMouse, [.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(type) else { return false }
            mouseFaults += 1; return true
        }
        let life = UsageInputLifecycle(schedule: { [unowned self] delay, action in
            _ = clock.scheduler.schedule(Double(delay) / 1000, nil, action)
        })
        voice = DictationInput(coordinator: control.coordinator, lifecycle: life, gap: 10, sendDelay: 20, postFn: { [unowned self] down in
            fn.append(down)
            onFn?(down)
            if down && failFnDown { throw Failure.injected }
            if !down && failFn { fnFaults += 1; throw Failure.injected }
        })
        control.coordinator.postDictation = { [unowned self] down in fn.append(down) }
        hid = HIDConnection(system: hardware.system)
        Desk.connection = hid
        runtime = Desk.runtime(hid: hid, scheduler: clock.scheduler, voice: voice, voiceButtonName: voiceButtonName, autoSend: autoSend, desktop: desktop,
                               notice: { [unowned self] in notices.append($0) }, configuration: configuration, audio: audio)
        controller.deliver = { [unowned self] report in hardware.deliver(nil, report) }
        runtime.onSuspend = { [unowned self] in suspended += 1 }
        runtime.start()
    }
    /// Plugs the controller in; its first report is the baseline the runtime installs from.
    func connect(_ id: UInt64 = 1, transport: String = "USB") {
        plugged = (id, transport); controller.bluetooth = transport == "Bluetooth"
        hardware.match?(hardware.endpoint(id, transport: transport))
        controller.send()
    }
    /// Removes every controller the system currently lists.
    func unplug() { for endpoint in hardware.system.scan() { hardware.remove?(endpoint.id) } }
    func reconnect() { unplug(); if let (id, transport) = plugged { connect(id, transport: transport) } }
    /// Sets every control from a snapshot and delivers one report; `.r3` changes the latched R3, `.tick` then ticks.
    func input(_ sample: DesktopInput.Snapshot, cause: DesktopInput.Cause = .input) {
        if case .r3(let down) = cause { r3 = down }
        r3 = sample.actualR3 ?? r3
        controller.set(sample, r3: r3)
        if cause == .tick { Desk.control.tick() }
    }
    func close() {
        failKey = false; failFn = false; failMouse = false
        runtime.stop(); _ = voice.shutdown(); Desk.control.shutdown()
        Desk.control.coordinator = found.coordinator; Desk.control.touchConfiguration = found.touch
        Desk.connection = found.hid; Desk.post = found.post; Desk.refuseMouse = found.refuse
        Desk.control.onFeedback = nil
    }
}

/// A Bluetooth controller: the pad's state goes out as a 0x31 report every 10 ms while `available`, as the
/// controller streams it, so a link that goes quiet is seen as stale.
final class BluetoothFixture {
    let rig: ConnectionRig
    var available = true
    var pad: FakePad { rig.controller }
    let transport: String
    init(configuration: Configuration = .builtIn, audio: BluetoothAudioRegion = .none, transport: String = "Bluetooth") {
        rig = ConnectionRig(configuration: configuration, audio: audio); self.transport = transport
    }
    func connect() {
        rig.connect(1, transport: transport); pad.bluetooth = true
        _ = rig.clock.scheduler.schedule(0.01, 0.01) { [weak self] in if let self, available { pad.send() } }
        rig.clock.advance(0.04)
    }
}

/// The input rules alone, with a clock and deadlines that a test fires itself.
final class OptionsCoordinatorFixture {
    var time=0.0, sample=DesktopInput.Snapshot(), readable=true, available=true
    var app:InputCoordinator.Target? = .init(pid:1,launch:1)
    var events:[SentEvent]=[],jobs:[()->Void]=[],cancelled:Set<Int>=[]
    var failCreate=false,failPost=false
    var tracker=UsageTracker(),log:[UsageEvent]=[]
    lazy var coordinator:InputCoordinator = {
        let keyboard=Desk.keyboard(create:{[unowned self] code,down in
            !failCreate
        },post:{[unowned self] event in
            if failPost {throw NSError(domain:"injected",code:1)}
            events.append(event)
        })
        let scheduler=ConnectionScheduler(now:{[unowned self] in time},schedule:{[unowned self] _,_,job in
            let index=jobs.count;jobs.append(job)
            return {[weak self] in _=self?.cancelled.insert(index)}
        })
        let c=Desk.coordinator(keyboard:keyboard,target:{[unowned self] in app},
            sessionAvailable:{[unowned self] in available},
            optionsScheduler:scheduler,readOptions:{[unowned self] in readable ? sample:nil})
        c.observe={[unowned self] sample,out,now in
            log += tracker.observe(Set(sample.buttons.map(DesktopInput.Engine.slot)),now:now,outputs:out)
        }
        return c
    }()
    init() {coordinator.begin(.init(),at:0)}
    func receive(_ sample:DesktopInput.Snapshot,at time:Double,cause:DesktopInput.Cause = .input) {
        self.sample=sample;self.time=time;coordinator.receive(sample,cause:cause,at:time)
    }
    func fire(_ index:Int,at time:Double) {self.time=time;jobs[index]()}
    var codes:[Int64] {events.map{KeyboardEventObservation.code($0)}}
}
