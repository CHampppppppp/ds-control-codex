// HIDConnection.swift — one controller, chosen and held: which endpoint is the controller, its input subscription,
// the seize and the lend to the system's idle timer, the Bluetooth report stream (sequence, checksum, voice coils,
// speaker, microphone session) and the writes.
//
// Moved as it was from the App's DualSenseHID.swift (XP-107). What changed: results are `HIDResult` and `HIDCode`
// (on macOS the same numbers as IOKit's), and the write timings go to `writeTimed` instead of the App's HIDStats.
// Everything here runs on the engine, except `microphone(_:at:)`, which the system's reading thread calls.

import Foundation
import PAL
import DSProtocol

package final class HIDConnection {
    /// How long each write took and whether it succeeded, for whoever keeps statistics (`--hid-stats`); nil: not timed.
    package static var writeTimed: ((_ seconds: Double, _ ok: Bool) -> Void)?
    private let system: HIDSystem
    private var endpoints: [UInt64:HIDEndpoint] = [:]
    private var selected: HIDEndpoint?
    private var outputSequence: UInt8 = 0
    private var composer=BluetoothComposer()
    private var streamClock: ConnectionTasks?
    /// When the stream clock's next report is due. The controller plays from what it was sent, at most `mostOwed` reports
    /// ahead, so a report left out is a gap in what is heard; one that comes late is not.
    private var streamDue=0.0
    private static let mostOwed=6
    private var streamFailed: ((HIDResult) -> Void)?
    /// The Bluetooth speaker's pull for one report's two Opus frames (`BluetoothSpeaker`), while it plays.
    private var voice: (() -> [UInt8]?)?
    /// Mirrored under `microphoneLock` as `captureOpen` for the HID thread (BT-CAPTURE D1).
    private var capturing=false { didSet { microphoneLock.withLock { captureOpen=capturing } } }
    private let microphoneLock=NSLock()
    private var captureOpen=false, heardAt = -Double.infinity   // under `microphoneLock`
    /// When the latest microphone frame came, on whatever thread it came.
    private var lastMicrophone: Double {
        get { microphoneLock.withLock { heardAt } }
        set { microphoneLock.withLock { heardAt=newValue } }
    }
    /// The App seizes the controller while it holds it (design 4.2): macOS never acts on its input, so no system
    /// shortcut (Create double press records the screen, PS opens Launchpad) and no microphone frame read as buttons
    /// (hardware 2026-11-19). GameController's gesture opt-out only covers the front app, so it cannot do this.
    /// The seize goes when the App gives the controller up (hand-back to a game, removal, quit), once no microphone
    /// frame has come for `releaseQuiet`.
    /// A seize also hides the input from macOS's idle timer, which would drop the controller every 15 minutes (V6a).
    /// So while the user moves a stick, trigger or the touchpad with nothing held, at most once per `lendEvery`, the
    /// controller is lent back for `lendFor`: macOS sees that movement and restarts its timer. A button pressed in
    /// that window keeps it lent until released, so macOS never sees half a press.
    private var seized: HIDEndpoint?
    private lazy var releaseTasks=ConnectionTasks(tasks.scheduler)
    private lazy var closeTasks=ConnectionTasks(tasks.scheduler)
    private lazy var lendTasks=ConnectionTasks(tasks.scheduler)
    private var lending=false, held=false, lentAt = -Double.infinity
    package static let releaseQuiet=1.0, closeRetry=0.25, lendEvery=60.0, lendFor=0.05
    /// The receipt of the latest seize (HIDCode.success while held); another process's seize shows here.
    package private(set) var seizeResult: HIDResult?
    package var transport: ControllerTransport? { selected?.link }
    package var product: Int? { selected?.product }
    private var blocked: Set<UInt64> = []
    private var started=false, generation=0
    private var inputGeneration=0
    private var cancelInput: (() -> Void)?
    package private(set) var ready=false
    package private(set) var openError: HIDResult?
    /// Bluetooth microphone frames while a capture is open (design 4.2), before they reach the input subscriber.
    package var microphonePacket: (([UInt8]) -> Void)?
    /// 48 kHz microphone PCM from a USB controller on another Mac.
    package var microphonePCM: (([Float]) -> Void)?
    package var devices: Set<UInt64> { Set(endpoints.keys) }
    package var tasks=ConnectionTasks(.live)
    package var onChange: () -> Void = {}
    /// Each lend to macOS's idle timer (at most once a minute), for the runtime log.
    package var onLend: () -> Void = {}
    package init(system: HIDSystem) { self.system=system }
    package func start() {
        guard !started else { return }; started=true; generation += 1
        let token=generation
        let result=system.start({ [weak self] endpoint in
            guard let self,self.started,self.generation==token,endpoint.eligible,self.endpoints[endpoint.id]==nil else { return }
            self.endpoints[endpoint.id]=endpoint; self.onChange()
        },{ [weak self] id in
            guard let self,self.started,self.generation==token else { return }
            guard self.endpoints.removeValue(forKey:id) != nil else { return }
            self.blocked.remove(id)
            if self.selected?.id==id { self.deactivate() }
            if self.seized?.id==id { self.releaseSeize() }
            self.onChange()
        })
        guard result==HIDCode.success else {
            openError=result; started=false; generation += 1; system.stop(); endpoints.removeAll(); onChange(); return
        }
        openError=nil
        // Callback delivery and initial enumeration use the same identity set.
        for endpoint in system.scan() where endpoint.eligible && endpoints[endpoint.id]==nil { endpoints[endpoint.id]=endpoint }
        onChange()
    }
    /// Forgets endpoints the system no longer lists. A missed removal must not read as a second device.
    @discardableResult package func prune() -> Bool {
        guard started,endpoints.count>1 else { return false }
        let present=Set(system.scan().filter(\.eligible).map(\.id))
        let stale=endpoints.keys.filter { !present.contains($0) }
        for id in stale {
            endpoints.removeValue(forKey:id); blocked.remove(id)
            if selected?.id==id { deactivate() }
        }
        return !stale.isEmpty
    }
    package func quarantined(_ id: UInt64) -> Bool { blocked.contains(id) }
    @discardableResult package func activate(_ id: UInt64) -> Bool {
        guard let endpoint=endpoints[id],!blocked.contains(id),endpoints.count==1 else { return false }
        cancelSubscription(); endCapture(); resetStreams(); composer.reset(); selected=endpoint; outputSequence=0; ready=true
        held=false; lentAt=tasks.scheduler.now()
        hold(endpoint)   // Another process's seize shows in `seizeResult`; input still arrives shared.
        return true
    }
    private func cancelSubscription() {
        inputGeneration += 1
        let cancel=cancelInput; cancelInput=nil; cancel?()
    }
    package func subscribeInput(_ receive: @escaping (HIDInputReport) -> Void) -> () -> Void {
        cancelSubscription()
        guard started,ready,let endpoint=selected,let transport=endpoint.link else { return {} }
        let token=inputGeneration, scheduler=tasks.scheduler
        let reports=endpoint.subscribeInput? { [weak self] report in
            guard let self,self.started,self.ready,self.selected === endpoint,self.inputGeneration==token else { return }
            var input=report
            if transport != .remote { input.transport=transport }  // a remote report keeps its own layout
            if transport == .bluetooth, BluetoothReport.isMicrophone(input.bytes) {
                // Never control state: the capture gets it, nobody else does.
                self.microphone(input.bytes,at:scheduler.now()); return
            }
            receive(input)
            // PICK-GUARD: a read-only copy, after the usual receiver, so its order and the seize are as they were.
            if !self.rawObservers.isEmpty {
                let raw=RawReport(report:input,transport:transport,host:scheduler.now())
                for observe in self.rawObservers.values { observe(raw) }
            }
        }
        // This Mac's controllers hand their microphone reports over on the HID thread, never through the main thread.
        if transport == .bluetooth, let install=endpoint.microphoneReports {
            install { [weak self] bytes in self?.microphone(bytes,at:scheduler.now()) }
        }
        let cancel: () -> Void = { reports?(); if transport == .bluetooth { endpoint.microphoneReports?(nil) } }
        if inputGeneration==token,ready { cancelInput=cancel } else { cancel() }
        return { [weak self] in
            guard let self,self.inputGeneration==token else { return }
            self.cancelSubscription()
        }
    }
    /// PICK-GUARD: one input report of the selected controller as it came from its endpoint (microphone frames never),
    /// with that endpoint's own link (`remote` for the other Mac's controller, whatever layout its reports carry) and
    /// when it arrived. Read-only: observers cannot change, hold back or reorder anything.
    package struct RawReport {
        package let report: HIDInputReport
        package let transport: ControllerTransport
        package let host: Double
        package init(report: HIDInputReport, transport: ControllerTransport, host: Double) {
            self.report=report; self.transport=transport; self.host=host
        }
    }
    private var rawObservers: [Int:(RawReport) -> Void] = [:]
    private var rawNext=0
    /// Every input report the selected controller sends from now on, on the main thread, after the usual receiver.
    /// Returns the cancel. Nothing is delivered while no input subscription is open (no controller, or handed back).
    package func observeRawReports(_ observe: @escaping (RawReport) -> Void) -> () -> Void {
        rawNext += 1; let key=rawNext
        rawObservers[key]=observe
        return { [weak self] in self?.rawObservers[key]=nil }
    }
    /// A Bluetooth microphone report, on any thread: it counts as the microphone's latest frame, and reaches the
    /// capture while one is open.
    private func microphone(_ bytes: [UInt8], at now: Double) {
        let open: Bool = microphoneLock.withLock { heardAt=now; return captureOpen }
        if open { microphonePacket?(bytes) }
    }
    /// Gives the controller up. A seize is released at once only if the microphone is quiet; otherwise when it is.
    package func deactivate() {
        endCapture(); closeTasks.cancel(); endLend(); releaseWhenQuiet()
        ready=false; selected=nil; composer.reset(); resetStreams(); cancelSubscription(); tasks.cancel()
    }
    /// No capture is open and no microphone frame has come for `releaseQuiet`: giving the controller back to macOS
    /// cannot leak microphone frames as buttons.
    package var microphoneQuiet: Bool { !capturing && tasks.scheduler.now()-lastMicrophone >= Self.releaseQuiet }
    @discardableResult private func hold(_ endpoint: HIDEndpoint) -> HIDResult {
        releaseTasks.cancel(); endLend()
        if seized === endpoint { return HIDCode.success }
        releaseSeize()
        let result=endpoint.exclusive(true); seizeResult=result
        if result == HIDCode.success { seized=endpoint }
        return result
    }
    private func releaseWhenQuiet() {
        guard seized != nil else { return }
        releaseTasks.cancel()
        if microphoneQuiet { releaseSeize(); return }
        releaseTasks.add(0.05,repeating:0.05) { [weak self] in
            guard let self,self.microphoneQuiet else { return }
            self.releaseSeize()
        }
    }
    /// Each decoded frame: `moving` when a stick, trigger or the touchpad changed, `held` when any button is down.
    package func observeInput(moving: Bool, held: Bool) {
        self.held=held
        let now=tasks.scheduler.now()
        guard moving,!held,!lending,ready,let endpoint=selected,seized === endpoint,microphoneQuiet,
              now-lentAt >= Self.lendEvery else { return }
        lentAt=now; lending=true
        seized=nil; _=endpoint.exclusive(false); onLend()
        lendTasks.add(Self.lendFor,repeating:Self.lendFor) { [weak self] in
            guard let self,!self.held else { return }
            self.endLend()
            if self.ready,let endpoint=self.selected { self.hold(endpoint) }
        }
    }
    package var lent: Bool { lending }
    private func endLend() { lendTasks.cancel(); lending=false }
    private func releaseSeize() {
        releaseTasks.cancel()
        guard let endpoint=seized else { return }
        seized=nil; _=endpoint.exclusive(false)
    }

    package func stopCoils() { selected?.remote?.stopCoils(); composer.stopCoil(); settleStreams() }
    /// Microphone audio of a controller on another Mac: Bluetooth microphone reports as they came, or 48 kHz PCM.
    package func remoteMicrophone(packet: [UInt8]) {
        guard ready, selected?.link == .remote else { return }
        lastMicrophone=tasks.scheduler.now()
        if capturing { microphonePacket?(packet) }
    }
    package func remoteMicrophone(pcm: [Float]) {
        guard ready, selected?.link == .remote else { return }
        lastMicrophone=tasks.scheduler.now()
        if capturing { microphonePCM?(pcm) }
    }

    /// Where coil audio packets are written: the Bluetooth link itself, or the live Bluetooth link of a USB controller.
    private func audioWriter(_ endpoint: HIDEndpoint) -> (([UInt8]) -> HIDResult)? {
        endpoint.link == .bluetooth ? endpoint.write : endpoint.link == .usb ? endpoint.bluetoothAudio() : nil
    }
    /// The coils take PCM through the report stream (Bluetooth, another machine, or USB with Bluetooth alive), not
    /// through the USB audio device.
    package var coilsThroughReports: Bool {
        guard ready, let endpoint=selected else { return false }
        return endpoint.remote != nil || audioWriter(endpoint) != nil
    }
    /// Bluetooth only: streams the waveform to the coils through the composer, on the same sequence as `send`.
    /// A failed write stops every stream and is reported; nothing falls back to the motors.
    package func playCoils(left: [Float], right: [Float], failed: @escaping (HIDResult) -> Void) -> Bool {
        stopCoils()
        if ready, let remote=selected?.remote { return remote.coils(left,right) }
        guard ready, let endpoint=selected, audioWriter(endpoint) != nil else { return false }
        let pcm=BluetoothReport.coilPCM(left:left,right:right)
        guard !pcm.isEmpty else { return false }
        composer.play(coil:pcm); streamFailed=failed
        return streamClock != nil || pump()
    }
    /// Bluetooth speaker (design 4.3, BT-SPEAKER D2): while `pull` is set, the stream clock asks it for one report's
    /// two Opus frames on each speaker turn, after the coils. nil stops it.
    package func streamSpeaker(_ pull: (() -> [UInt8]?)?) {
        guard ready, let endpoint=selected, endpoint.link == .bluetooth, pull != nil else { voice=nil; settleStreams(); return }
        voice=pull
        if streamClock == nil { _=pump() }
    }
    /// Bluetooth capture (design 4.2): seize, configure audio, open the microphone. While it lasts every audio packet
    /// carries the microphone bit and no other reader sees the microphone frames as input. The App's handle and this
    /// sender stay the only writer, so voice-coil cues play before, during and after it unchanged. The result is the
    /// receipt of the open write; on failure nothing stays open.
    @discardableResult package func beginCapture() -> HIDResult {
        guard !capturing else { return HIDCode.success }
        if ready, let remote=selected?.remote {
            let result=remote.microphone(true)
            if result == HIDCode.success { capturing=true }
            return result
        }
        guard ready, let endpoint=selected, endpoint.link == .bluetooth else { return HIDCode.notReady }
        let seize=hold(endpoint)
        // Windows has no seize: every program shares the controller, and the microphone opens all the same (2026-12-23:
        // it never did, so nothing could record over Bluetooth there).
        guard seize == HIDCode.success || system.shared && seize == HIDCode.unsupported else { return seize }
        closeTasks.cancel(); capturing=true
        var result=writeAudio(BluetoothReport.audioConfiguration())
        if result == HIDCode.success { result=openMicrophone() }
        if result != HIDCode.success { endCapture() }
        return result
    }
    /// Sends the open request again (the controller sometimes misses the first one); the bit stays on.
    @discardableResult package func openMicrophone() -> HIDResult {
        guard capturing else { return HIDCode.notReady }
        if let remote=selected?.remote { return remote.microphone(true) }
        let result=writeAudio(BluetoothReport.microphone(open:true,counter:composer.takeCounter()))
        if result == HIDCode.success { composer.microphone=true }
        return result
    }
    /// Closes the microphone (twice, as upstream does), and again every `closeRetry` while frames still come. The
    /// seize stays; no lend happens until no microphone frame has come for `releaseQuiet`.
    package func endCapture() {
        guard capturing else { return }
        capturing=false; composer.microphone=false
        if let remote=selected?.remote { _=remote.microphone(false); return }
        closeMicrophone()
        let scheduler=tasks.scheduler
        lastMicrophone=max(lastMicrophone,scheduler.now())
        var retried=scheduler.now()
        closeTasks.cancel()
        closeTasks.add(0.05,repeating:0.05) { [weak self] in
            guard let self else { return }
            let now=scheduler.now(), quiet=now-self.lastMicrophone
            if quiet >= Self.releaseQuiet { self.closeTasks.cancel() }
            else if quiet < Self.closeRetry, now-retried >= Self.closeRetry { retried=now; self.closeMicrophone() }
        }
    }
    private func closeMicrophone() {
        for _ in 0..<2 { _=writeAudio(BluetoothReport.microphone(open:false,counter:composer.takeCounter())) }
    }
    /// TSK-REMIND: speaker volume and pre-gain to the maximum before the App speaks (the configuration otherwise only
    /// goes out when the microphone opens). Tests whether the speaker getting quieter after its first playback is this.
    @discardableResult package func prepareSpeaker() -> HIDResult {
        guard ready, let endpoint=selected, endpoint.link == .bluetooth, endpoint.remote == nil else { return HIDCode.notReady }
        return writeAudio(BluetoothReport.audioConfiguration())
    }
    package var holdsSeize: Bool { seized != nil }
    private func writeAudio(_ packet: [UInt8]) -> HIDResult {
        guard let endpoint=selected, ready, let write=audioWriter(endpoint) else { return HIDCode.notReady }
        var framed=packet; framed[1]=outputSequence << 4
        outputSequence=(outputSequence+1) & 15
        return write(BluetoothReport.sealed(framed))
    }
    package var microphoneOpen: Bool { composer.microphone }

    private var streaming: Bool { composer.coiling || voice != nil }
    private func settleStreams() {
        guard !streaming else { return }
        streamClock?.cancel(); streamClock=nil; streamFailed=nil
    }
    /// The stream clock's turn: every report due by now. A loop that was held up runs the clock once for all the times it
    /// missed (2026-12-27, Windows: 35 ms four times a second took 0.7 s out of 5 s of speech). What is owed beyond what
    /// the controller holds is let go: it has run dry by then, and the sound goes on from where it was.
    private func catchUp(_ clock: ConnectionTasks) {
        let interval=BluetoothReport.coilInterval, now=tasks.scheduler.now()
        // The clock may ring a hair early or late: half a step decides which turn it is.
        let owed=Int(((now-streamDue)/interval+0.5).rounded(.down))+1
        streamDue += Double(owed)*interval
        for _ in 0..<max(0,min(owed,Self.mostOwed)) where streamClock === clock { _=pump() }
    }
    /// Sends this tick's packet and keeps the stream clock running while the coils or the speaker play. A failed
    /// coil write stops the coils and is reported to their caller; a failed speaker write loses that report only.
    private func pump() -> Bool {
        guard let endpoint=selected, ready else { return false }
        let coiling=composer.coiling, frames=composer.speakerTurn ? voice?() : nil
        if let packet=composer.next(speaker:frames) {
            let result=writeAudio(packet)
            if result != HIDCode.success, coiling {
                let failed=streamFailed; streamFailed=nil; composer.stopCoil(); settleStreams()
                failed?(result); return false
            }
        }
        if !composer.coiling { streamFailed=nil }
        if !streaming { settleStreams(); return true }
        if streamClock == nil {
            let clock=ConnectionTasks(tasks.scheduler); streamClock=clock
            streamDue=tasks.scheduler.now()+BluetoothReport.coilInterval
            clock.add(BluetoothReport.coilInterval,repeating:BluetoothReport.coilInterval) { [weak self] in
                guard let self, self.streamClock === clock, self.selected === endpoint else { return }
                self.catchUp(clock)
            }
        }
        return true
    }
    private func resetStreams() {
        let microphone=composer.microphone
        composer.reset(); composer.microphone=microphone
        streamClock?.cancel(); streamClock=nil; streamFailed=nil; voice=nil
    }
    package func send(_ report: [UInt8]) -> HIDResult {
        guard ready,let selected else { return HIDCode.notReady }
        guard !report.isEmpty else { return HIDCode.badArgument }
        let timed=Self.writeTimed, began=timed == nil ? 0:AppEngine.clock.now
        let packet: [UInt8]
        if selected.link == .bluetooth {
            guard let encoded=BluetoothReport.output(report,sequence:outputSequence) else { return HIDCode.badArgument }
            packet=encoded; outputSequence=(outputSequence+1) & 15
        } else { packet=report }
        let result=selected.write(packet)
        timed?(AppEngine.clock.now-began,result==HIDCode.success)
        if result != HIDCode.success {
            print("⚠️ HID 输出失败：\(selected.transport) #\(selected.id) HIDResult=0x\(String(UInt32(bitPattern:result),radix:16))")
            blocked.insert(selected.id); deactivate(); onChange()
        }
        return result
    }
    package func stop() {
        generation += 1; deactivate(); releaseSeize(); endpoints.removeAll(); blocked.removeAll()
        openError=nil
        if started { started=false; system.stop() }
    }
    deinit { stop() }
}

