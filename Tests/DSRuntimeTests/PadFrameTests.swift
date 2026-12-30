import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class PadFrameTests:XCTestCase {
    func testSquareBackspaceFromControllerReportsAndL1Copy() {
        let config = ConfigFixture.value(#""base":{"square":"backspace"},"macro":{"square":"copy"}"#)
        let fixture = BluetoothFixture(configuration: config), rig = fixture.rig, pad = fixture.pad
        defer { rig.close() }
        fixture.connect(); rig.events = []
        func keys() -> [Int] { rig.events.filter { $0.type == .keyDown }.map { Int(KeyboardEventObservation.code($0)) } }
        pad.buttonX.setValue(1); rig.clock.advance(0.1)
        pad.buttonX.setValue(0); rig.clock.advance(0.5)
        XCTAssertEqual(keys(), [51])
        rig.events = []
        pad.buttonX.setValue(1); rig.clock.advance(0.38)
        XCTAssertEqual(keys(), [51])
        rig.clock.advance(1.04)
        let held = keys()
        XCTAssertTrue((11...13).contains(held.count), "one press, then about eleven repeats: \(held)")
        XCTAssertTrue(held.allSatisfy { $0 == 51 })
        pad.buttonX.setValue(0); rig.clock.advance(0.5)
        XCTAssertEqual(keys(), held)
        rig.events = []
        pad.leftShoulder.setValue(1); rig.clock.advance(0.45)
        pad.buttonX.setValue(1); rig.clock.advance(0.75)
        pad.buttonX.setValue(0); pad.leftShoulder.setValue(0); rig.clock.advance(0.4)
        XCTAssertEqual(keys(), [8])
    }
    func testL1L2ComboSurvivesEngineResetAtPrefixAndCanRepeat() {
        let config=ConfigFixture.value(#""triggers":{"seq:l1+l2>right,left":"copy","seq:l1+l2>up":"paste"}"#)
        let fixture=BluetoothFixture(configuration:config),r=fixture.rig,pad=fixture.pad
        defer {r.close()};fixture.connect();r.events=[]
        func send(_ direction:FakePad.Button?=nil,_ l2:Float=1,_ l1:Bool=true) {
            pad.batch {
                for button in [pad.dpad.up,pad.dpad.left,pad.dpad.right] {button.setValue(button === direction ? 1:0)}
                pad.leftTrigger.setValue(l2);pad.leftShoulder.setValue(l1 ? 1:0)
            }
            r.clock.advance(0.04)
        }
        let right=pad.dpad.right,left=pad.dpad.left
        send(nil,0);send(nil,70/255);send();send(right);send();send(left)
        XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[8])
        send();send(pad.dpad.up)
        XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[8,9])
        send(nil,0,false);send(nil,0);send();send(right);send();send(left)
        XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[8,9,8])
    }
    /// Bluetooth dictation (design 4.2 and 5): the voice-coil start cue plays when the hold starts, as over USB, whether
    /// or not the App-owned capture is running (hardware 2026-11-19: waiting for capture made it half a second late).
    /// Microphone frames never become buttons, and the controller keeps working through the capture and after it.
    func testBluetoothStartCueIsImmediateAndCaptureKeepsTheControllerWorking() {
        var pulled:UInt64=0,written=0
        let audio=BluetoothAudioRegion(begin:{10},pulled:{pulled},write:{ _,frames in written += Int(frames) })
        let config=ConfigFixture.value(#""triggers":{"chord:square+cross":"copy"}"#)
        let fixture=BluetoothFixture(configuration:config,audio:audio),rig=fixture.rig,pad=fixture.pad
        defer {rig.close()};fixture.connect();rig.events=[]
        var cues=0
        rig.runtime.onVoiceStarted={cues += 1}
        func hold(_ down:Bool) {deliverPress(pad.touchpadButton,down ? 1:0);rig.clock.advance(down ? 0.8:0.3)}
        func mic(_ counter:UInt8) {rig.hardware.deliver(1,.init(reportID:0x31,bytes:MicPacket.make(counter:counter),transport:.bluetooth))}
        XCTAssertEqual(rig.hardware.seized,[true],"seized from the connection")
        hold(true);XCTAssertTrue(rig.voice.busy);XCTAssertEqual(cues,1);hold(false)
        rig.runtime.audioLease(mic:true,speaker:false);XCTAssertEqual(rig.hardware.seized,[true])
        hold(true);XCTAssertEqual(cues,2,"no wait for the capture")
        mic(1);XCTAssertGreaterThan(written,0);pulled=20;mic(2);mic(3)
        XCTAssertEqual(rig.notices.filter {$0.contains("蓝牙收音就绪")}.count,1)
        hold(false)
        rig.runtime.audioLease(mic:false,speaker:false);rig.clock.advance(1.1);XCTAssertEqual(rig.hardware.seized,[true],"the seize outlives the capture")
        hold(true);hold(false);XCTAssertEqual(cues,3)
        XCTAssertFalse(rig.notices.contains {$0.contains("蓝牙听写暂停")})
        pad.batch {pad.buttonX.setValue(1);pad.buttonA.setValue(1)};rig.clock.advance(0.1)
        XCTAssertEqual(rig.events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code).filter {$0==8},[8])
    }
    /// V6a, hardware 2026-11-19: the seize hides input from macOS's idle timer, so movement lends the controller
    /// back at most once a minute. A pulled trigger sets its digital bit, yet it must still count as movement.
    func testPullingATriggerLendsTheSeizedControllerToMacOSIdleTimer() {
        let fixture=BluetoothFixture(),rig=fixture.rig,pad=fixture.pad
        defer {rig.close()};fixture.connect()
        XCTAssertEqual(rig.hardware.seized,[true])
        for _ in 0..<61 {pad.leftThumbstick.setValueForXAxis(0,yAxis:0);rig.clock.advance(1)}
        XCTAssertEqual(rig.hardware.seized,[true],"nothing moved")
        pad.batch {pad.rightTrigger.setValue(0.3)};rig.clock.advance(0.01)
        XCTAssertEqual(rig.hardware.seized,[true,false]);XCTAssertTrue(rig.notices.contains("● 独占让出给系统空闲计时"))
        rig.clock.advance(0.1);XCTAssertEqual(rig.hardware.seized,[true,false,true])
        pad.batch {pad.rightTrigger.setValue(0)};rig.clock.advance(0.1);XCTAssertEqual(rig.hardware.seized.count,3,"once a minute")
    }
    func testAudioUnknownTagsWrongLengthsAndCorruptionCannotBecomeButtons() {
        for tag in UInt8(0)...15 {
            let packet=BluetoothSamples.packet(touch:true,face:255,shoulders:255,tag:tag)
            XCTAssertNil(PadFrame.decode(.init(reportID:49,bytes:packet,transport:.bluetooth),voiceButton:"touchpad"))
        }
        for tag:UInt8 in [0,2,3,4,7,15] {
            let packet=BluetoothSamples.packet(touch:true,face:0x28,tag:tag)
            XCTAssertNil(PadFrame.decode(.init(reportID:49,bytes:packet,transport:.bluetooth),voiceButton:"touchpad"))
        }
        var packet=BluetoothSamples.packet(touch:true,face:0x28,shoulders:0xc1)
        let report=HIDInputReport(reportID:49,bytes:packet,transport:.bluetooth)
        let input=PadFrame.decode(report,voiceButton:"touchpad")!
        XCTAssertEqual(input.sample.buttons,[.cross,.l1,.l3]);XCTAssertTrue(input.sample.actualR3!)
        XCTAssertTrue(input.pressed);XCTAssertEqual(input.sample.leftY,0)
        packet[10] ^= 1
        XCTAssertNil(PadFrame.decode(.init(reportID:49,bytes:packet,transport:.bluetooth),voiceButton:"touchpad"))
    }
    /// The same state bytes decode to the same frame over USB 0x01 (with or without the ID byte) and Bluetooth 0x31.
    func testUSBAndBluetoothDecodeToTheSameFrame() throws {
        let packet=BluetoothSamples.packet(touch:true,face:0x28,shoulders:0xc1)
        let usb=[UInt8](packet[1..<65]).enumerated().map { $0.offset == 0 ? 1:$0.element }
        let bluetooth=try XCTUnwrap(PadFrame.decode(.init(reportID:49,bytes:packet,transport:.bluetooth),voiceButton:"l2"))
        for bytes in [usb,Array(usb.dropFirst())] {
            let frame=try XCTUnwrap(PadFrame.decode(.init(reportID:1,bytes:bytes,transport:.usb),voiceButton:"l2"))
            XCTAssertEqual(frame.sample.buttons,bluetooth.sample.buttons); XCTAssertEqual(frame.sample.actualR3,bluetooth.sample.actualR3); XCTAssertEqual(frame.pressed,bluetooth.pressed)
            XCTAssertEqual(frame.state.buttons,bluetooth.state.buttons)
        }
        XCTAssertNil(PadFrame.decode(.init(reportID:1,bytes:Array(usb.prefix(40)),transport:.usb),voiceButton:"l2"))
        XCTAssertNil(PadFrame.decode(.init(reportID:49,bytes:packet,transport:.usb),voiceButton:"l2"))
    }
    func testQuietLinkAndReconnectCannotReplayHeldGesture() {
        let config=ConfigFixture.value(#""triggers":{"hold:triangle":"paste"}"#)
        let fixture=BluetoothFixture(configuration:config),rig=fixture.rig,pad=fixture.pad
        defer {rig.close()};fixture.connect();rig.events=[]
        // The link goes quiet well before the hold threshold (0.4 s); stale is declared 0.25 s after the last frame.
        pad.buttonY.setValue(1);rig.clock.advance(0.1)
        fixture.available=false;rig.clock.advance(0.7)
        XCTAssertTrue(rig.events.isEmpty)
        fixture.available=true;rig.clock.advance(0.7)
        XCTAssertTrue(rig.events.isEmpty)
        pad.buttonY.setValue(0);rig.clock.advance(0.05)
        pad.buttonY.setValue(1);rig.clock.advance(0.6)
        XCTAssertEqual(rig.events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[9])
    }
    /// The other Mac's controller comes over Wi-Fi/TCP: a 0.6 s stall (reports late, none lost) keeps the hold.
    func testForwardedLinkRidesOutANetworkStallWithoutDroppingTheHold() {
        let config=ConfigFixture.value(#""triggers":{"hold:triangle":"paste"}"#)
        let fixture=BluetoothFixture(configuration:config,transport:"remote"),rig=fixture.rig,pad=fixture.pad
        defer {rig.close()};fixture.connect();rig.events=[]
        XCTAssertEqual(Desk.connection.transport,.remote)
        pad.buttonY.setValue(1);rig.clock.advance(0.1)
        fixture.available=false;rig.clock.advance(0.6)
        fixture.available=true;rig.clock.advance(0.3)
        XCTAssertEqual(rig.events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[9])
    }
    func testForwardedLinkStillDropsInputWhenItStaysQuiet() {
        let config=ConfigFixture.value(#""triggers":{"hold:triangle":"paste"}"#)
        let fixture=BluetoothFixture(configuration:config,transport:"remote"),rig=fixture.rig,pad=fixture.pad
        defer {rig.close()};fixture.connect();rig.events=[]
        pad.buttonY.setValue(1);rig.clock.advance(0.1)
        fixture.available=false;rig.clock.advance(7)
        fixture.available=true;rig.clock.advance(0.7)
        // Fired once while the link was only late; the long silence ends it, and the still-held key is not replayed.
        XCTAssertEqual(rig.events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[9])
        rig.events=[];pad.buttonY.setValue(0);rig.clock.advance(0.05)
        pad.buttonY.setValue(1);rig.clock.advance(0.6)
        XCTAssertEqual(rig.events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[9])
    }
    func testDirectHIDRejectsAudioAndUsesValidatedButtons() {
        let config=ConfigFixture.value(#""triggers":{"chord:square+cross":"copy"}"#)
        let rig=ConnectionRig(configuration:config)
        defer {rig.close()}
        rig.connect(1,transport:"Bluetooth")
        func feed(_ packet:[UInt8]) {rig.hardware.deliver(1,.init(reportID:49,bytes:packet,transport:.bluetooth))}
        feed(BluetoothSamples.packet());rig.events=[]
        for tag:UInt8 in [2,3,7,15] {feed(BluetoothSamples.packet(touch:true,face:0x38,tag:tag))}
        rig.clock.advance(0.2)
        XCTAssertTrue(rig.events.isEmpty);XCTAssertTrue(rig.fn.isEmpty)
        feed(BluetoothSamples.packet(face:0x38))
        XCTAssertEqual(rig.events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[8])
    }
}
