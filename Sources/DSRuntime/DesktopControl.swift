// DesktopControl.swift — 手柄装到桌面控制上：第一帧作基线、每帧和每个节拍送进协调器、断开时收尾、把协调器算出的事做掉
//
// XP-108 第 d 步，从 ds-pad 的 Desktop.swift 搬来，次序和条件不变。发什么、怎么发由外面给（`DesktopHost`）。

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL

/// What the usage log is told (Sources/ds-pad/UsageLog.swift). Nothing here waits for it.
package protocol UsageRecording {
    func attach(_ controller: PadDevice)
    /// Every decoded frame.
    func frame(_ controller: PadDevice)
    func physical(_ controller: PadDevice, outputs: [DesktopInput.Output], initial: Bool)
    func cancel(_ controller: PadDevice, reason: String, remove: Bool)
}

package struct NoUsageLog: UsageRecording {
    package init() {}
    package func attach(_ controller: PadDevice) {}
    package func frame(_ controller: PadDevice) {}
    package func physical(_ controller: PadDevice, outputs: [DesktopInput.Output], initial: Bool) {}
    package func cancel(_ controller: PadDevice, reason: String, remove: Bool) {}
}

package struct DesktopHost {
    /// Scrolls by the stick's step, with whatever the app plays along with it.
    package var scroll: (Int32, Int32) -> Void
    /// Puts the safety wall on a trigger, or takes it off.
    package var wall: (DesktopInput.Side, Bool) -> Void
    /// The controller left this computer: control handed to another one comes home.
    package var home: () -> Void
    package var usage: any UsageRecording
    package init(scroll: @escaping (Int32, Int32) -> Void, wall: @escaping (DesktopInput.Side, Bool) -> Void,
                 home: @escaping () -> Void = {}, usage: any UsageRecording = NoUsageLog()) {
        self.scroll = scroll; self.wall = wall; self.home = home; self.usage = usage
    }
}

package final class DesktopControl {
    private let host: DesktopHost
    package var usage: any UsageRecording { host.usage }
    private let makeCoordinator: () -> InputCoordinator, makePointer: () -> PointerOutput
    /// Made when first asked for: each may ask for the other while it is being made.
    package lazy var coordinator: InputCoordinator = makeCoordinator()
    package lazy var pointer: PointerOutput = makePointer()
    package var dryRun: Bool {
        get { pointer.dryRun }
        set { pointer.dryRun = newValue }
    }
    package var session: DesktopSession {
        get { coordinator.session }
        set { coordinator.session = newValue }
    }
    package var enabled: Bool { session.state.enabled }
    package var mouseReady: Bool { pointer.ready }
    package func releaseMouseButtons() { pointer.releaseButtons() }
    package var installed = false
    package private(set) weak var controller: PadDevice?
    package var onFeedback: (([DesktopInput.Output]) -> Void)?
    private var tickTimer: Cancellation?
    /// The latest decoded frame of the installed device (`PadFrame`), or nil while it is not usable.
    private var input: () -> DesktopInput.Snapshot? = { nil }
    private var recoveryGate = ConnectionInputGate(initial: .init(), r3: false)
    package var requireCenteredRecovery = false
    private var now: () -> Double = { AppEngine.clock.now }
    package var touchConfiguration = Configuration.startup.configuration.parameters.touch
    private var leftWallHeld = false, rightWallHeld = false
    private var leftWallApplied = 0.0, rightWallApplied = 0.0

    package init(host: DesktopHost, coordinator: @escaping () -> InputCoordinator, pointer: @escaping () -> PointerOutput) {
        self.host = host; makeCoordinator = coordinator; makePointer = pointer
    }

    private func wall(_ side: DesktopInput.Side, on: Bool) {
        let now = self.now()
        if side == .left { leftWallHeld = on; leftWallApplied = now }
        else { rightWallHeld = on; rightWallApplied = now }
        host.wall(side, on)
    }

    package func execute(_ events: [DesktopInput.Output]) {
        let desk = DeskOutput(keys: coordinator.keyboard, pointer: pointer, configuration: { [coordinator] in coordinator.configuration })
        desk.notice = { print("⚠️ \($0)") }
        for event in events {
            switch event {
            case .configured, .mouse, .key, .move, .shortcut: desk.execute(event)
            case .optionsAction:break // Submitted only by InputCoordinator with identity/target checks.
            case .scroll(let x, let y): host.scroll(x, y)
            case .notice(let message): print("⚠️ \(message)")
            case .symbol,.switcher,.interaction,.endInteraction,.confirmReturn,.confirmationArmed: break // Coordinated or forwarded.
            case .wall(let side, let on): wall(side, on: on)
            case .state, .layer, .resetMotion: break
            }
        }
        onFeedback?(events)
    }

    package func tick() {
        guard controller != nil else { return }
        let now = self.now()
        guard let input=input() else {return}
        receiveSample(input,cause:.tick)
        if rightWallHeld, now - rightWallApplied > 0.5 { wall(.right, on: true) }
        if leftWallHeld, now - leftWallApplied > 0.5 { wall(.left, on: true) }
    }

    /// B9: `input.desktopAtLaunch` off: the session starts disabled, and says so to the page.
    package func startOff() {
        session=DesktopSession(configuration:coordinator.configuration,enabled:false,sticksEnabled:session.state.sticksEnabled)
    }
    package func shutdown(reason: String = "shutdown",cancelSwitch:Bool=true) {
        tickTimer?.cancel(); tickTimer=nil
        coordinator.end(at:now(),cancelSwitch:cancelSwitch)
        if let controller {
            usage.cancel(controller, reason: reason, remove: false)
        }
        controller = nil
        input={nil}
        leftWallHeld=false; rightWallHeld=false
        releaseMouseButtons()
        // The controller left this Mac (unplugged, or the dock switched it away): control comes home.
        if reason != "replacement" { host.home() }
    }

    package func disconnect(_ device: PadDevice) {
        guard controller === device else { return }
        shutdown(reason: "disconnect")
    }

    package func receiveSample(_ input:DesktopInput.Snapshot,cause:DesktopInput.Cause) {
        let (sample,next)=recoveryGate.filter(input,cause:cause)
        coordinator.receive(sample,cause:next,at:now())
    }

    /// Every sample arrives through `receiveSample` from the device's decoded frames; `input` reads the latest one
    /// for the timer tick and the Options deadline.
    package func install(on controller: PadDevice, dryRun: Bool,
                        onFeedback: @escaping ([DesktopInput.Output]) -> Void,
                        input:@escaping ()->DesktopInput.Snapshot?,
                        startTimer: Bool=true, now: @escaping () -> Double = { AppEngine.clock.now }) {
        if self.controller != nil { shutdown(reason: "replacement") }
        self.controller = controller
        self.input=input
        self.now=now
        self.dryRun = dryRun
        self.onFeedback = onFeedback
        coordinator.keyboard.dryRun=dryRun
        coordinator.observe={ [weak self] _,events,_ in
            guard let self,let device=self.controller else { return }
            self.usage.physical(device,outputs:events,initial:false)
        }
        // Preserve user choices on reinstallation; speeds and right threshold are fixed process options.
        // Session state survives disconnects, including before its first device installation.
        if !installed {
            let state=session.state
            session=DesktopSession(configuration:coordinator.configuration,rightThreshold:Float(Configuration.live.parameters.safeThreshold),
                            enabled:state.enabled,sticksEnabled:state.sticksEnabled,
                            touchConfiguration:coordinator.configuration == .builtIn ? touchConfiguration:nil)
        }
        let initial=input() ?? .init()
        recoveryGate=ConnectionInputGate(initial:initial,r3:initial.actualR3 ?? false,
                                        requireCenter:requireCenteredRecovery,configuration:coordinator.configuration)
        requireCenteredRecovery=false
        coordinator.begin(initial,at:now())
        usage.physical(controller, outputs: [], initial: true)
        let generation = session.generation
        coordinator.readOptions = { [weak self,weak controller] in
            guard let self,let controller,self.controller === controller,self.session.generation == generation else {return nil}
            return self.input()
        }
        coordinator.deliverOptions = { [weak self,weak controller] sample,id in
            guard let self,let controller,self.controller === controller,self.session.generation == generation else {return}
            receiveSample(sample,cause:.optionsDeadline(id))
        }
        installed=true
        if startTimer {tickTimer=AppEngine.loop.schedule(after:1/120,repeating:1/120) { [weak self] in self?.tick()}}
    }
}
