import DSConfig
import DSProtocol
import PAL
import VoiceCoil
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class DualSenseHIDTests: XCTestCase {
    func testCoilPCMStreamingSharesSequenceAndCancelsWithoutRumbleFallback() throws {
        let hardware=FakeHIDSystem(), clock=ConnectionClock(), link=HIDConnection(system:hardware.system)
        link.tasks=ConnectionTasks(clock.scheduler); link.start(); defer { link.stop() }
        hardware.match?(hardware.endpoint(1,transport:"Bluetooth")); XCTAssertTrue(link.activate(1))
        let left=[Float](repeating:0.5,count:640), right=[Float](repeating:-0.5,count:640)
        var errors:[HIDResult]=[]
        XCTAssertTrue(link.playCoils(left:left,right:right) { errors.append($0) })
        let first=try XCTUnwrap(hardware.reports.first?.1)
        XCTAssertEqual(first.count,78); XCTAssertEqual(Array(first.prefix(10)),[0x31,0,0x91,4,0x66,48,16,0,0x92,64])
        XCTAssertEqual(Array(first[10..<74]),Array(repeating:[UInt8(59),197],count:32).flatMap{$0})
        XCTAssertEqual(Array(first.suffix(4)),[168,225,220,74])
        XCTAssertEqual(link.send(PadOutput.blankReport()),HIDCode.success)
        clock.advance(BluetoothReport.coilInterval); let last=try XCTUnwrap(hardware.reports.last?.1)
        XCTAssertEqual(last[1],0x20); XCTAssertEqual(last[7],1); XCTAssertEqual(Array(last[26..<74]),Array(repeating:0,count:48))
        XCTAssertEqual(clock.active,0)
        XCTAssertTrue(link.playCoils(left:left,right:right) { errors.append($0) }); link.deactivate()
        let count=hardware.reports.count; clock.advance(1); XCTAssertEqual(count,hardware.reports.count)
        XCTAssertTrue(link.activate(1)); hardware.failure=HIDCode.error
        XCTAssertFalse(link.playCoils(left:left,right:right) { errors.append($0) }); XCTAssertEqual(errors,[HIDCode.error]); XCTAssertTrue(link.ready)
        XCTAssertEqual(hardware.reports.last?.1[2],0x91); XCTAssertEqual(clock.active,0)
    }
    /// BT-SPEAKER D3: one report per link slot. The coils go first; the speaker takes every other free tick (two
    /// 10 ms Opus frames per 21.33 ms) and resumes where it stopped. No 0x33 report: coil plus speaker overruns the link.
    func testComposerPutsTheCoilsFirstAndTheSpeakerOnEveryOtherTurn() {
        var composer=BluetoothComposer()
        let voice=[UInt8](repeating:7,count:2*BluetoothComposer.speakerFrame)
        XCTAssertTrue(composer.speakerTurn)
        let first=composer.next(speaker:voice)!
        XCTAssertEqual(first.count,78); XCTAssertEqual(Array(first[0..<10]),[0x31,0,0x91,4,0x66,48,48,0,0xD3,31])
        XCTAssertEqual(Array(first[10..<72]),voice); XCTAssertEqual(Array(first[72..<78]),Array(repeating:0,count:6))
        XCTAssertFalse(composer.speakerTurn); XCTAssertNil(composer.next(speaker:nil))
        XCTAssertTrue(composer.speakerTurn); XCTAssertNil(composer.next(speaker:nil),"nothing ready: nothing sent")
        XCTAssertTrue(composer.speakerTurn,"asked again on the next tick")
        XCTAssertNil(composer.next(speaker:[1]),"only whole reports")
        composer.microphone=true; let coil=[UInt8](repeating:5,count:100); composer.play(coil:coil)
        XCTAssertFalse(composer.speakerTurn,"coils first")
        let one=composer.next(speaker:voice)!
        XCTAssertEqual(one.count,78); XCTAssertEqual(Array(one[0..<10]),[0x31,0,0x91,4,0x67,48,16,2,0x92,64])
        XCTAssertEqual(Array(one[10..<74]),Array(coil[0..<64]))
        let two=composer.next(speaker:nil)!
        XCTAssertEqual(Array(two[0..<10]),[0x31,0,0x91,4,0x67,48,16,3,0x92,64])
        XCTAssertEqual(Array(two[10..<46]),Array(coil[64...])); XCTAssertEqual(Array(two[46..<74]),Array(repeating:0,count:28))
        XCTAssertFalse(composer.coiling); XCTAssertTrue(composer.speakerTurn)
        let resumed=composer.next(speaker:voice)!
        XCTAssertEqual(Array(resumed[0..<10]),[0x31,0,0x91,4,0x67,48,48,4,0xD3,31])
        XCTAssertEqual(composer.takeCounter(),6)
    }
    /// BT-SPEAKER D2: the sender's one clock pulls the speaker on its turns, exactly one report's frames each, and
    /// the speaker waits while the coils play. Every report is a voice-coil/speaker report: nothing selects the motors.
    func testSpeakerIsPulledOnItsTurnsAndWaitsForTheCoils() throws {
        let hardware=FakeHIDSystem(), clock=ConnectionClock(), link=HIDConnection(system:hardware.system)
        link.tasks=ConnectionTasks(clock.scheduler); link.start(); defer { link.stop() }
        hardware.match?(hardware.endpoint(1,transport:"Bluetooth")); XCTAssertTrue(link.activate(1))
        let interval=BluetoothReport.coilInterval, voice=[UInt8](repeating:7,count:2*BluetoothComposer.speakerFrame)
        var pulls=0
        link.streamSpeaker { pulls += 1; return voice }
        XCTAssertEqual(pulls,1); XCTAssertEqual(Array(try XCTUnwrap(hardware.reports.last?.1)[8..<10]),[0xD3,31])
        clock.advance(10.5*interval); XCTAssertEqual(pulls,6)
        let before=pulls, cue=[Float](repeating:0.5,count:640)
        XCTAssertTrue(link.playCoils(left:cue,right:cue) { XCTFail("\($0)") })
        clock.advance(2*interval); XCTAssertEqual(pulls,before,"the coils go first, on the clock's next ticks")
        XCTAssertEqual(hardware.reports.suffix(2).map { $0.1[8] },[0x92,0x92])
        clock.advance(4*interval); XCTAssertEqual(pulls,before+2,"the speaker resumes")
        XCTAssertFalse(hardware.reports.contains { $0.1[0]==0x33 })
        let audio=hardware.reports.map(\.1).filter { $0[2]==0x91 }
        XCTAssertTrue(audio.allSatisfy { $0[0]==0x31 && $0.count==78 && [0x92,0xD3].contains($0[8]) })
        link.streamSpeaker(nil); clock.advance(1); XCTAssertEqual(clock.active,0)
        link.streamSpeaker { pulls += 1; return nil }; clock.advance(2*interval)
        XCTAssertEqual(hardware.reports.filter { $0.1[2]==0x91 }.count,audio.count,"nothing ready: nothing sent")
        link.deactivate(); XCTAssertEqual(clock.active,0)
    }
    /// The loop was held up and rings the clock once for the turns it missed: they are sent then, so the controller has all the
    /// speech there should be by now. After longer than it can hold, only what it can hold, and the speech goes on from there.
    func testSpeechCatchesUpAfterTheLoopWasHeldUp() throws {
        let hardware=FakeHIDSystem(), link=HIDConnection(system:hardware.system), interval=BluetoothReport.coilInterval
        var now=0.0, ring:(() -> Void)?, pulls=0
        link.tasks=ConnectionTasks(.init(now:{ now },schedule:{ _,_,action in ring=action; return { ring=nil } })); link.start(); defer { link.stop() }
        hardware.match?(hardware.endpoint(1,transport:"Bluetooth")); XCTAssertTrue(link.activate(1))
        link.streamSpeaker { pulls += 1; return [UInt8](repeating:7,count:2*BluetoothComposer.speakerFrame) }
        func at(_ turn: Double) -> Int { now=turn*interval; ring?(); return pulls }
        XCTAssertEqual([0.98,2.02,3,4.01].map(at),[1,2,2,3],"on time, a hair early or late")
        XCTAssertEqual(at(9.3),5,"five turns at once"); XCTAssertEqual([10,11,12].map(at),[6,6,7])
        XCTAssertEqual(at(112),10,"a second later: six turns"); XCTAssertEqual([113,114].map(at),[10,11])
        link.streamSpeaker(nil); XCTAssertNil(ring)
    }
    /// BT-CAPTURE D1: a system device hands its microphone reports over on the HID thread. They reach the capture there
    /// (never the input subscribers, never through the main thread) and still count as the microphone's last frame.
    func testMicrophoneReportsFromTheHIDThreadReachTheCaptureWithoutTheMainThread() throws {
        let hardware=FakeHIDSystem(), clock=ConnectionClock(), link=HIDConnection(system:hardware.system)
        link.tasks=ConnectionTasks(clock.scheduler); link.start(); defer { link.stop() }
        let endpoint=hardware.endpoint(1,transport:"Bluetooth"); var tap:(([UInt8]) -> Void)?
        endpoint.microphoneReports = { tap=$0 }
        hardware.match?(endpoint); XCTAssertTrue(link.activate(1))
        var seen:[HIDInputReport]=[]; let cancel=link.subscribeInput { seen.append($0) }
        XCTAssertNotNil(tap,"subscribing installs the HID-thread receiver")
        let lock=NSLock(); var packets=0, onMain=0
        link.microphonePacket = { _ in lock.lock(); packets += 1; if Thread.isMainThread { onMain += 1 }; lock.unlock() }
        XCTAssertEqual(link.beginCapture(),HIDCode.success)
        let done=DispatchSemaphore(value:0)
        Thread.detachNewThread { for n in 0..<5 { tap?(MicPacket.make(counter:UInt8(n))) }; done.signal() }
        XCTAssertEqual(done.wait(timeout:.now()+2),.success)
        XCTAssertEqual(packets,5); XCTAssertEqual(onMain,0); XCTAssertTrue(seen.isEmpty)
        link.endCapture(); clock.advance(0.5); tap?(MicPacket.make(counter:9)); XCTAssertEqual(packets,5,"closed")
        clock.advance(0.9); XCTAssertFalse(link.microphoneQuiet,"a frame came 0.9 s ago")
        clock.advance(0.2); XCTAssertTrue(link.microphoneQuiet)
        cancel(); XCTAssertNil(tap,"cancelling removes it")
    }
    /// Design 4.2: the App holds the device seized, yet the start cue (microphone bit set) and the end cue (after release)
    /// both reach the coils through the same sender, and no report ever selects the motors.
    func testCaptureCuesStayOnTheVoiceCoils() throws {
        let hardware=FakeHIDSystem(), clock=ConnectionClock(), link=HIDConnection(system:hardware.system)
        link.tasks=ConnectionTasks(clock.scheduler); link.start(); defer { link.stop() }
        hardware.match?(hardware.endpoint(1,transport:"Bluetooth")); XCTAssertTrue(link.activate(1))
        let cue=[Float](repeating:0.4,count:2048)
        XCTAssertEqual(hardware.seized,[true],"seized from activation: macOS never acts on the input")
        XCTAssertEqual(link.beginCapture(),HIDCode.success); XCTAssertEqual(hardware.seized,[true],"no second seize"); XCTAssertTrue(link.microphoneOpen)
        XCTAssertTrue(link.playCoils(left:cue,right:cue) { XCTFail("\($0)") })
        XCTAssertEqual(link.send(PadOutput.blankReport()),HIDCode.success)
        clock.advance(1)
        let toggles=hardware.reports.map(\.1).filter { $0[0]==0x32 }
        XCTAssertEqual(toggles.count,1); XCTAssertEqual(toggles.first?[4],0xFF)
        let start=hardware.reports.map(\.1).filter { $0[0]==0x31 && $0[2]==0x91 }
        XCTAssertEqual(start.count,4); XCTAssertTrue(start.allSatisfy { $0[4]==0x67 && $0[8]==0x92 && $0[10] != 0 })
        // Hardware 2026-11-19: a capture's end keeps the seize; giving the controller up releases it only once the
        // microphone has been quiet for a second, so no late microphone frame reaches macOS as buttons.
        func mic(_ counter:UInt8) { hardware.deliver(1,.init(reportID:0x31,bytes:MicPacket.make(counter:counter),transport:.bluetooth)) }
        var seen:[HIDInputReport]=[]; let cancel=link.subscribeInput { seen.append($0) }; defer { cancel() }
        func closes() -> Int { hardware.reports.filter { $0.1[0]==0x32 && $0.1[4]==0xFE }.count }
        link.endCapture(); XCTAssertFalse(link.microphoneOpen); XCTAssertEqual(closes(),2); XCTAssertEqual(hardware.seized,[true])
        clock.advance(0.5); mic(1); clock.advance(0.9); XCTAssertEqual(hardware.seized,[true],"a frame came 0.9 s ago")
        XCTAssertEqual(link.beginCapture(),HIDCode.success); XCTAssertEqual(hardware.seized,[true],"no second seize")
        link.endCapture(); let before=closes()
        for n in 0..<40 { mic(UInt8(n)); clock.advance(0.05) }
        XCTAssertEqual(hardware.seized,[true],"frames still coming: the seize stays")
        XCTAssertGreaterThanOrEqual(closes()-before,2*6,"the close request is repeated while frames come")
        XCTAssertTrue(seen.isEmpty,"microphone frames never reach input subscribers")
        clock.advance(1.1); XCTAssertEqual(hardware.seized,[true],"the end of a capture keeps the seize"); XCTAssertTrue(link.holdsSeize)
        hardware.reports.removeAll()
        XCTAssertTrue(link.playCoils(left:cue,right:cue) { XCTFail("\($0)") }); clock.advance(1)
        XCTAssertEqual(hardware.reports.count,4); XCTAssertTrue(hardware.reports.allSatisfy { $0.1[4]==0x66 && $0.1[8]==0x92 })
        let sequences=hardware.reports.map { $0.1[1] >> 4 }; XCTAssertEqual(sequences,(0..<4).map { (sequences[0]+$0) & 15 }, "one sequence across config, toggles, cues and state")
        XCTAssertTrue(hardware.reports.allSatisfy { $0.1[2] != 0x10 || $0.1[3] & 0x03 == 0 })
        link.beginCapture(); link.endCapture(); mic(99); link.deactivate(); XCTAssertEqual(hardware.seized,[true],"the seize waits")
        clock.advance(1.1); XCTAssertEqual(hardware.seized,[true,false]); XCTAssertFalse(link.holdsSeize); XCTAssertEqual(clock.active,0)
        hardware.seizeResult=HIDCode.exclusive
        XCTAssertTrue(link.activate(1))
        XCTAssertEqual(link.beginCapture(),HIDCode.exclusive); XCTAssertFalse(link.microphoneOpen)
        XCTAssertEqual(link.seizeResult,HIDCode.exclusive)
        link.deactivate(); XCTAssertEqual(clock.active,0)
    }
    /// V6a: a seize hides the input from macOS's idle timer. Movement with nothing held lends the controller back
    /// for a moment, at most once a minute; a press inside that window keeps it lent until released.
    func testSeizeLendsTheControllerToMacOSIdleTimer() {
        let hardware=FakeHIDSystem(), clock=ConnectionClock(), link=HIDConnection(system:hardware.system)
        link.tasks=ConnectionTasks(clock.scheduler); link.start(); defer { link.stop() }
        hardware.match?(hardware.endpoint(1,transport:"Bluetooth")); XCTAssertTrue(link.activate(1))
        XCTAssertEqual(hardware.seized,[true])
        link.observeInput(moving:true,held:false); XCTAssertEqual(hardware.seized,[true],"not within a minute of connecting")
        clock.advance(61)
        link.observeInput(moving:true,held:true); XCTAssertEqual(hardware.seized,[true],"never while a button is held")
        link.observeInput(moving:false,held:false); XCTAssertEqual(hardware.seized,[true],"only movement counts")
        link.observeInput(moving:true,held:false); XCTAssertEqual(hardware.seized,[true,false]); XCTAssertTrue(link.lent)
        clock.advance(0.06); XCTAssertEqual(hardware.seized,[true,false,true]); XCTAssertFalse(link.lent)
        link.observeInput(moving:true,held:false); XCTAssertEqual(hardware.seized.count,3,"once a minute")
        clock.advance(61); link.observeInput(moving:true,held:false); link.observeInput(moving:false,held:true)
        clock.advance(0.5); XCTAssertEqual(hardware.seized,[true,false,true,false],"a press in the window stays lent")
        link.observeInput(moving:false,held:false); clock.advance(0.06); XCTAssertEqual(hardware.seized.last,true)
        clock.advance(61); link.observeInput(moving:true,held:false)
        XCTAssertEqual(link.beginCapture(),HIDCode.success); XCTAssertFalse(link.lent,"a capture seizes at once")
        XCTAssertEqual(hardware.seized.suffix(2),[false,true])
        let cancel=link.subscribeInput { _ in }; defer { cancel() }
        link.endCapture(); clock.advance(61)
        hardware.deliver(1,.init(reportID:0x31,bytes:MicPacket.make(counter:1),transport:.bluetooth))
        link.observeInput(moving:true,held:false); XCTAssertFalse(link.lent,"not while the microphone may still send")
        clock.advance(1.1); link.observeInput(moving:true,held:false); XCTAssertTrue(link.lent)
        link.deactivate(); clock.advance(1.1); XCTAssertEqual(hardware.seized.last,false); XCTAssertEqual(clock.active,0)
    }
    func testInputSameIDResubscribeCancellationAndLateFailureCannotPolluteCurrentStream() {
        let system=FakeHIDSystem(), id:UInt64=1
        let hid=HIDConnection(system:system.system); hid.start(); system.match?(system.endpoint(id))
        XCTAssertTrue(hid.activate(id))
        var first:[HIDInputReport]=[], second:[HIDInputReport]=[]
        let cancel=hid.subscribeInput{first.append($0)}
        let old=system.inputHandlers[id]!.last!
        old(TouchSamples.report([(7,100,100)])); XCTAssertEqual(first.count,1)
        hid.deactivate(); XCTAssertEqual(system.activeInputs,0)
        XCTAssertTrue(hid.activate(id))
        let cancelNew=hid.subscribeInput{second.append($0)}
        XCTAssertEqual(system.activeInputs,1)
        old(HIDInputReport(result:HIDCode.error,bytes:[])); cancel(); cancel()
        XCTAssertEqual(first.count,1); XCTAssertTrue(second.isEmpty); XCTAssertEqual(system.activeInputs,1)
        system.inputHandlers[id]!.last!(TouchSamples.report([(7,110,100)]))
        XCTAssertEqual(second.count,1)
        cancelNew(); cancelNew(); XCTAssertEqual(system.activeInputs,0)
        hid.stop()
        system.inputHandlers[id]!.last!(TouchSamples.report([(7,120,100)]))
        XCTAssertEqual(second.count,1)
    }
    func testManagerRegistersOnceFiltersUnsupportedDevicesAndClosesFailedStartup() {
        let system=FakeHIDSystem()
        let connection=HIDConnection(system:system.system)
        connection.start(); connection.start(); XCTAssertEqual(system.starts,1)
        system.match?(system.endpoint(1,transport:"Virtual"))
        system.match?(system.endpoint(2,product:123))
        system.match?(system.endpoint(3,usage:0))
        XCTAssertTrue(connection.devices.isEmpty)
        system.match?(system.endpoint(4)); system.match?(system.endpoint(4))
        XCTAssertEqual(connection.devices,[4])
        let old=system.match
        connection.stop(); XCTAssertEqual(system.stops,1)
        old?(system.endpoint(5)); XCTAssertTrue(connection.devices.isEmpty)
        system.openResult=HIDCode.notPermitted
        connection.start(); XCTAssertEqual(system.stops,2)
        connection.start(); XCTAssertEqual(system.starts,3)
        connection.stop()
    }
    func testBluetoothLightFramesTouchAndSwitchBackToUSB() throws {
        let system=FakeHIDSystem(), connection=HIDConnection(system:system.system)
        connection.start(); defer { connection.stop() }
        system.match?(system.endpoint(1,transport:"Bluetooth"))
        guard connection.activate(1) else { return XCTFail("Bluetooth endpoint not selectable") }
        var light=PadOutput.blankReport()
        light[2]=4; light[39]=2; light[42]=2; light[45]=180; light[47]=140
        for sequence in 0...16 {
            XCTAssertEqual(connection.send(light),HIDCode.success)
            let packet=try XCTUnwrap(system.reports.last?.1)
            XCTAssertEqual(packet.count,78); guard packet.count==78 else { return }
            XCTAssertEqual(Array(packet.prefix(3)),[0x31,UInt8(sequence % 16)<<4,0x10])
            XCTAssertEqual(Array(packet[3...64]),Array(light.dropFirst()))
            if sequence % 16 == 0 { XCTAssertEqual(Array(packet.suffix(4)),[0x80,0x2f,0xae,0xef]) }
            if sequence == 1 { XCTAssertEqual(Array(packet.suffix(4)),[0x29,0xdb,0x92,0x93]) }
        }
        var frames:[TouchpadInput.Frame]=[]
        let cancel=connection.subscribeInput { frames.append($0.touchFrame) }; defer { cancel() }
        let receive=try XCTUnwrap(system.inputHandlers[1]?.last)
        var packet=[UInt8](repeating:0,count:78); packet[0]=0x31; packet[1]=0xa1
        packet.replaceSubrange(34...38,with:[7,0x34,0x12,0x23,0x80]); packet.replaceSubrange(74...77,with:[0x95,0xe4,0x9b,0x87])
        receive(.init(reportID:0x31,bytes:packet)); packet[35] ^= 1
        receive(.init(reportID:0x31,bytes:packet)); receive(.init(reportID:0x31,bytes:Array(packet.prefix(30))))
        receive(.init(reportID:1,bytes:Array(repeating:0,count:10)))
        XCTAssertEqual(frames,[.contacts([.init(id:7,x:564,y:561)]),.invalid,.invalid,.ignored])
        system.remove?(1); system.match?(system.endpoint(2)); XCTAssertTrue(connection.activate(2))
        XCTAssertEqual(connection.send(light),HIDCode.success); XCTAssertEqual(system.reports.last?.1,light)
        receive(.init(reportID:0x31,bytes:packet)); XCTAssertEqual(frames.count,4)
    }
    func testRemovedEndpointIsReleasedAndOldSendSessionCannotRevive() {
        let system=FakeHIDSystem()
        let hid=HIDConnection(system:system.system); hid.start()
        weak var reference:HIDEndpoint?
        do { let device=system.endpoint(1); reference=device; system.match?(device) }
        XCTAssertNotNil(reference); XCTAssertTrue(hid.activate(1))
        system.remove?(1); XCTAssertNil(reference)
        XCTAssertNotEqual(hid.send([2]),HIDCode.success); XCTAssertTrue(system.reports.isEmpty)
        hid.stop()
    }
    func testFullReportsComposeAndDisconnectedTriggersAreNotReplayed() {
        let r=ConnectionRig(); defer { r.close() }; r.connect()
        _=Desk.output.apply(.wall,side:.left); _=Desk.output.apply(.damped,side:.right)
        _=Desk.output.setLightbar(r:1,g:2,b:3)
        let report=r.hardware.reports.last!.1
        XCTAssertEqual(report.count,63); XCTAssertEqual(report[0],2)
        XCTAssertEqual(Array(report[45...47]),[1,2,3])
        XCTAssertEqual(report[11],0x21); XCTAssertEqual(report[22],0x25)
        XCTAssertEqual(report[1],0x0C)
        r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(2))
        let restored=r.hardware.reports.last!.1
        XCTAssertEqual(Array(restored[3...4]),[0,0]); XCTAssertEqual(restored[11],0); XCTAssertEqual(restored[22],0)
    }

    /// Design COIL: "rumble select" 0x02 switches the voice coils off until replugged. Each connection sends the unlock
    /// report (only valid_flag0 0x01) first; no other report sets 0x01, 0x02 or valid_flag2 0x04.
    func testConnectionUnlocksVoiceCoilsAndNoReportSwitchesThemOff() throws {
        let r=ConnectionRig(); defer { r.close() }
        for device in [UInt64(1),2] {
            let before=r.hardware.reports.count
            r.connect(device)
            XCTAssertEqual(r.hardware.reports[before].1,OutputReport.unlock())
            _=Desk.output.setLightbar(r:1,g:2,b:3); _=Desk.output.apply(.wall,side:.right)
            for name in ["speech-enter","speech-release","toggle-off","click","confirm-wall"] {
                _=try Desk.output.haptics.play(named:name,priority:.toggle,durationMS:50); r.clock.advance(1)
            }
            r.hardware.remove?(device)
        }
        let others=r.hardware.reports.map(\.1).filter { $0 != OutputReport.unlock() }
        XCTAssertGreaterThan(others.count,10)
        XCTAssertFalse(others.contains { $0[1]&0x03 != 0 || $0[39]&0x04 != 0 })
    }

    func testNamedParameterFamiliesReachUSBCompositorAndSurviveLightUpdates() throws {
        let cases:[(String,[UInt8],UInt8,UInt8)] = [
            ("confirm-wall",[0x25,72,0,7,0,0,0,0,0,0,0],0,0),
            ("damped-wall",[0x21,124,0,0,34,31,0,0,0,0,0],0,0),
            ("light-feedback",[0x21,252,3,64,146,36,9,0,0,0,0],0,0),
            ("recording-pulse",[0x26,252,3,0,0,0,0,0,0,8,0],0,0),
            ("click",Array(repeating:0,count:11),80,130)
        ]
        for (name,effect,strong,weak) in cases {
            let r=ConnectionRig(); defer {r.close()}; r.connect()
            _=Desk.output.setLightbar(r:9,g:8,b:7)
            XCTAssertTrue(try Desk.output.haptics.play(named:name,side:.right,durationMS:100))
            var report=r.hardware.reports.last!.1
            XCTAssertEqual(report.count,63); XCTAssertEqual(report[0],2)
            XCTAssertEqual(Array(report[11...21]),effect,name)
            XCTAssertEqual(Array(report[3...4]),[weak,strong],name)
            XCTAssertEqual(Array(report[45...47]),[9,8,7])
            _=Desk.output.setLightbar(r:1,g:2,b:3); report=r.hardware.reports.last!.1
            XCTAssertEqual(Array(report[11...21]),effect,name)
            XCTAssertEqual(Array(report[3...4]),[weak,strong],name)
            XCTAssertEqual(Array(report[45...47]),[1,2,3]); XCTAssertEqual(report[1],0x0C)
            r.clock.advance(0.11); report=r.hardware.reports.last!.1
            XCTAssertEqual(report[11],0); XCTAssertEqual(Array(report[3...4]),[0,0])
            XCTAssertEqual(Array(report[45...47]),[1,2,3])
        }
    }

    func testWriteFailureDuringVoiceFeedbackRevokesCaptureAndAllLateOutput() {
        let r=ConnectionRig(); defer {r.close()}; r.connect()
        let playback=Desk.output.haptics
        var capture=0, feedbackReached=false
        r.runtime.onVoiceStarted={
            feedbackReached=true; r.hardware.failure=HIDCode.error
            _=playback.beginSpeech()
        }
        r.runtime.onVoiceCaptureStarted={capture += 1}
        XCTAssertFalse(r.runtime.startVoice()); XCTAssertTrue(feedbackReached); XCTAssertEqual(capture,0)
        XCTAssertFalse(r.runtime.accepting); XCTAssertFalse(r.voice.down)
        let late=r.clock.jobs.map(\.action), boundary=r.hardware.reports.count
        XCTAssertGreaterThan(boundary,1,"must actually enter a HID write, not only reject the request")
        late.forEach{$0()}; r.clock.advance(60)
        XCTAssertEqual(r.hardware.reports.count,boundary); XCTAssertEqual(r.clock.active,0)
        r.hardware.failure=HIDCode.success; r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(2))
        XCTAssertTrue(r.runtime.accepting)
        let restored=r.hardware.reports.last!.1
        XCTAssertEqual(Array(restored[3...4]),[0,0]); XCTAssertEqual(restored[11],0); XCTAssertEqual(restored[22],0)
        let recovered=r.hardware.reports.count
        late.forEach{$0()}; XCTAssertEqual(r.hardware.reports.count,recovered)
    }

    func testSameDeviceReconnectRejectsOldPlaybackAndDelayedEstimate() throws {
        let r=ConnectionRig(); defer {r.close()}; r.connect()
        let old=Desk.output.haptics
        let speech=old.beginSpeech(); old.endSpeech(session:speech)
        let callbacks=r.clock.jobs.map(\.action)
        r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(1))
        XCTAssertTrue(r.runtime.accepting)
        let boundary=r.hardware.reports.count
        callbacks.forEach{$0()}
        XCTAssertFalse(try old.play(named:"click"))
        XCTAssertEqual(r.hardware.reports.count,boundary)
        XCTAssertTrue(try Desk.output.haptics.play(named:"click"))
        XCTAssertEqual(Array(r.hardware.reports.last!.1[3...4]),[130,80])
        r.clock.advance(2)
        XCTAssertFalse(r.hardware.reports.dropFirst(boundary).contains{$0.1[4]==70 && $0.1[3]==90})
    }
}
