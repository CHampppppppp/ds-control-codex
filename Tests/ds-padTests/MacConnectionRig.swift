import CoreGraphics
import XCTest
@testable import DSTesting
@testable import ds_pad

/// `ConnectionRig` on this Mac's own desktop, whose events are CGEvents: for the tests of what only the Mac app has.
final class MacConnectionRig {
    let clock=ConnectionClock(), hardware=FakeHIDSystem()
    /// The pad whose controls tests press; its reports reach the endpoint last connected.
    let controller=FakePad()
    private(set) var plugged: (UInt64,String)?
    private var r3=false
    let originalCoordinator=Desktop.coordinator
    let originalTouchConfiguration=Desktop.touchConfiguration
    let originalHID=DualSenseHID.connection
    let originalPermit=Desktop.outputAllowed
    let originalPost=Desktop.postEvent
    let originalMouse=Desktop.createMouseEvent
    var events: [CGEvent] = [], fn: [Bool] = [], notices: [String] = []
    var keyFactory: ((CGKeyCode, Bool) -> CGEvent?)?
    var keyBoundary: ((CGEvent) throws -> Void)?
    var target: Desktop.InputCoordinator.Target? = .init(pid:1,launch:1)
    var sessionUsable = true
    var onFn:((Bool)->Void)?
    var failFnDown=false
    var failKey=false, failFn=false, failMouse=false, keyFaults=0, fnFaults=0, mouseFaults=0
    var suspended=0
    var runtime: ConnectionRuntime!
    var hid: HIDConnection!
    var voice: Desktop.DictationInput!
    init(voiceButtonName:String="touchpad",desktop:Bool=true,
         configuration:Configuration = .builtIn,autoSend:Bool=true,audio:BluetoothAudioRegion = .none) {
        enum Failure: Error { case injected }
        Desktop.shutdown(); Desktop.installed=false
        let keyboard=KeyboardOutput(configuration:configuration,create: { [unowned self] code,down in
            if let keyFactory { return keyFactory(code,down) }
            return CGEvent(keyboardEventSource:Desktop.source,virtualKey:code,keyDown:down)
        }, post: { [unowned self] e in
            try keyBoundary?(e)
            events.append(e)
            if failKey && KeyboardEventObservation.isRelease(e) { keyFaults += 1; throw Failure.injected }
        })
        Desktop.coordinator=Desktop.InputCoordinator(configuration:configuration,keyboard:keyboard,target:{ [unowned self] in target },sessionAvailable:{ [unowned self] in sessionUsable },notifications:false)
        Desktop.dryRun=false
        Desktop.outputAllowed={true}
        Desktop.postEvent={ [unowned self] e in events.append(e) }
        Desktop.createMouseEvent={ [unowned self] source,type,point,button in
            if failMouse && [.leftMouseUp,.rightMouseUp,.otherMouseUp].contains(type) { mouseFaults += 1; return nil }
            return CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:point,mouseButton:button)
        }
        let life=UsageInputLifecycle(schedule: { [unowned self] delay, action in
            _=clock.scheduler.schedule(Double(delay)/1000,nil,action)
        })
        voice=Desktop.DictationInput(coordinator:Desktop.coordinator,lifecycle:life,gap:10,sendDelay:20,postFn:{ [unowned self] down in
            fn.append(down)
            onFn?(down)
            if down && failFnDown {throw Failure.injected}
            if !down && failFn { fnFaults += 1; throw Failure.injected }
        })
        Desktop.coordinator.postDictation={ [unowned self] down in fn.append(down) }
        hid=HIDConnection(system:hardware.system)
        DualSenseHID.connection=hid
        runtime=ConnectionRuntime(hid:hid,scheduler:clock.scheduler,voice:voice,voiceButtonName:voiceButtonName,autoSend:autoSend,desktop:desktop,
            onFeedback:{ _ in },notice:{ [unowned self] in notices.append($0) },configuration:configuration,audio:audio)
        controller.deliver={ [unowned self] report in hardware.deliver(nil,report) }
        runtime.onSuspend={ [unowned self] in suspended += 1 }
        runtime.start()
    }
    /// Plugs the controller in; its first report is the baseline the runtime installs from.
    func connect(_ id:UInt64=1, transport:String="USB") {
        plugged=(id,transport); controller.bluetooth = transport == "Bluetooth"
        hardware.match?(hardware.endpoint(id,transport:transport))
        controller.send()
    }
    /// Removes every controller the system currently lists.
    func unplug() { for endpoint in hardware.system.scan() { hardware.remove?(endpoint.id) } }
    func reconnect() { unplug(); if let (id,transport)=plugged { connect(id,transport:transport) } }
    /// Sets every control from a snapshot and delivers one report; `.r3` changes the latched R3, `.tick` then ticks.
    func input(_ sample:DesktopInput.Snapshot,cause:DesktopInput.Cause = .input) {
        if case .r3(let down)=cause { r3=down }
        set(sample)
        if cause == .tick { Desktop.tick() }
    }
    private func set(_ sample:DesktopInput.Snapshot) { r3=sample.actualR3 ?? r3; controller.set(sample,r3:r3) }
    func close() {
        failKey=false; failFn=false; failMouse=false
        runtime.stop(); _=voice.shutdown(); Desktop.shutdown()
        Desktop.coordinator=originalCoordinator; DualSenseHID.connection=originalHID
        Desktop.touchConfiguration=originalTouchConfiguration
        Desktop.outputAllowed=originalPermit
        Desktop.postEvent=originalPost; Desktop.createMouseEvent=originalMouse
        Desktop.onFeedback=nil
    }
}
