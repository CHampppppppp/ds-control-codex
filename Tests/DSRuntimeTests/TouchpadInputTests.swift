import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class TouchpadInputTests: XCTestCase {
    let linear = TouchpadInput.Configuration(sensitivity: 1, deadzone: 0, acceleration: 0)
    func testGoldenBytesLayoutsAndBoundaries() {
        // Independent golden bytes: ID7, x=0x123, y=0x234; second contact inactive.
        var golden = [UInt8](repeating: 0, count: 64)
        golden[0] = 1; golden.replaceSubrange(33...40, with: [7,0x23,0x41,0x23,0x80,255,255,255])
        for bytes in [golden, Array(golden.dropFirst())] {
            XCTAssertEqual(TouchpadInput.decode(reportID: 1, bytes: bytes), .contacts([.init(id:7,x:291,y:564)]))
        }
        for (x,y) in [(0,0),(1919,1079)] {
            let report = TouchSamples.report([(127,x,y)])
            XCTAssertEqual(TouchpadInput.decode(reportID:1,bytes:report.bytes), .contacts([.init(id:127,x:x,y:y)]))
        }
        var noID = Array(golden.dropFirst()); noID[0] = 1
        XCTAssertEqual(TouchpadInput.decode(reportID:1,bytes:noID), .contacts([.init(id:7,x:291,y:564)]))
    }
    func testMalformedIgnoredAndDuplicateContacts() {
        for bytes in [[], [UInt8](repeating:0,count:62), [UInt8](repeating:0,count:65), [UInt8](repeating:0,count:64)] {
            XCTAssertEqual(TouchpadInput.decode(reportID:1,bytes:bytes), .invalid)
        }
        XCTAssertEqual(TouchpadInput.decode(reportID:2,bytes:[]), .ignored)
        for points in [[(7,1920,10)],[(7,10,1080)],[(7,100,100),(7,101,100)]] {
            XCTAssertEqual(TouchpadInput.decode(reportID:1,bytes:TouchSamples.report(points).bytes), .invalid)
        }
    }
    func testDirectionAndNoReplay() {
        var motion = TouchpadInput.Motion(configuration:linear)
        XCTAssertEqual(motion.receive(TouchSamples.frame(100),at:0), [])
        XCTAssertEqual(motion.receive(TouchSamples.frame(110,105),at:0.01), [.move(10,5)])
        XCTAssertEqual(motion.receive(TouchSamples.frame(100),at:0.02), [.move(-10,-5)])
        XCTAssertEqual(motion.receive(TouchSamples.frame(100),at:0.03), [])
    }
    func testEveryDiscontinuityClearsBaselineAndRemainder() {
        let interruptions: [TouchpadInput.Frame] = [.invalid, .contacts([]), .contacts([.init(id:7,x:110,y:100),.init(id:8,x:500,y:100)])]
        for interruption in interruptions {
            var motion = TouchpadInput.Motion(configuration:.init(sensitivity:0.35,deadzone:0))
            _ = motion.receive(TouchSamples.frame(100),at:0)
            XCTAssertEqual(motion.receive(TouchSamples.frame(110),at:0.01), [.move(3,0)])
            XCTAssertEqual(motion.receive(interruption,at:0.02), [])
            XCTAssertEqual(motion.receive(TouchSamples.frame(1000),at:0.03), [])
            XCTAssertEqual(motion.receive(TouchSamples.frame(1010),at:0.04), [.move(3,0)])
        }
        var motion = TouchpadInput.Motion(configuration:linear)
        _ = motion.receive(TouchSamples.frame(100,id:127),at:0)
        XCTAssertEqual(motion.receive(TouchSamples.frame(1000,id:0),at:0.01), [])
        XCTAssertEqual(motion.receive(TouchSamples.frame(1010,id:0),at:0.02), [.move(10,0)])
    }
    func testFractionsPauseIgnoredFramesAndReversal() {
        for sign in [-1,1] {
            var motion = TouchpadInput.Motion(configuration:.init(sensitivity:0.35,deadzone:0))
            _ = motion.receive(TouchSamples.frame(500),at:0)
            XCTAssertEqual(motion.receive(TouchSamples.frame(500+sign*10),at:0.01), [.move(Double(sign*3),0)])
            XCTAssertEqual(motion.receive(.ignored,at:0.015), [])
            XCTAssertEqual(motion.receive(TouchSamples.frame(500+sign*20),at:0.02), [.move(Double(sign*4),0)])
            motion.reset()
            XCTAssertEqual(motion.receive(TouchSamples.frame(1000),at:0.03), [])
            XCTAssertEqual(motion.receive(TouchSamples.frame(1010),at:0.04), [.move(3,0)])
        }
    }
    func testDeadzoneAndAcceleration() {
        var dead = TouchpadInput.Motion(configuration:.init(sensitivity:1,deadzone:1))
        _ = dead.receive(TouchSamples.frame(100),at:0)
        XCTAssertEqual(dead.receive(TouchSamples.frame(101),at:0.01), [])
        XCTAssertEqual(dead.receive(TouchSamples.frame(104,104),at:0.02), [.move(2,3)])
        for (dt, expected) in [(0.02,15.0),(0.01,20.0),(0.005,20.0)] {
            var motion = TouchpadInput.Motion(configuration:.init(sensitivity:1,deadzone:0,acceleration:1))
            _ = motion.receive(TouchSamples.frame(100),at:0)
            XCTAssertEqual(motion.receive(TouchSamples.frame(110),at:dt), [.move(expected,0)])
        }
        var jitter = TouchpadInput.Motion(configuration:.init())
        for n in 0..<30 { XCTAssertEqual(jitter.receive(TouchSamples.frame(100+n%2),at:Double(n)*0.002), []) }
    }
    func testTimeBoundariesAndInvalidTime() {
        for time in [0.0,-0.01,0.100001,Double.nan,Double.infinity] {
            var motion = TouchpadInput.Motion(configuration:linear)
            _ = motion.receive(TouchSamples.frame(100),at:0)
            XCTAssertEqual(motion.receive(TouchSamples.frame(1000),at:time), [])
            if time.isFinite {
                XCTAssertEqual(motion.receive(TouchSamples.frame(1010),at:time+0.01), [.move(10,0)])
            }
        }
        var motion = TouchpadInput.Motion(configuration:linear)
        _ = motion.receive(TouchSamples.frame(100),at:0)
        XCTAssertEqual(motion.receive(TouchSamples.frame(110),at:0.1), [.move(10,0)])
    }
    func testConfigurationEntryDefaultsBoundsAndInvalidValues() {
        let fallback = TouchpadInput.Configuration()
        XCTAssertEqual(fallback.sensitivity,0.35); XCTAssertEqual(fallback.deadzone,1); XCTAssertEqual(fallback.acceleration,0)
        for (flag, values) in [("--touchpad-sensitivity",["0","6","nan","inf","bad"]),
                               ("--touchpad-deadzone",["-1","21","nan","inf","bad"]),
                               ("--touchpad-acceleration",["-1","4","nan","inf","bad"])] {
            for value in values {
                var notices:[String]=[]
                XCTAssertEqual(TouchpadInput.Configuration.parse([flag,value],notice:{notices.append($0)}),fallback)
                XCTAssertEqual(notices.count,1)
            }
            var notices:[String]=[]
            XCTAssertEqual(TouchpadInput.Configuration.parse([flag],notice:{notices.append($0)}),fallback)
            XCTAssertEqual(notices.count,1)
        }
        XCTAssertEqual(TouchpadInput.Configuration.parse(["--touchpad-sensitivity","0.01","--touchpad-deadzone","20","--touchpad-acceleration","3"]), .init(sensitivity:0.01,deadzone:20,acceleration:3))
        XCTAssertEqual(TouchpadInput.Configuration.parse(["--touchpad-sensitivity","5","--touchpad-deadzone","0"]), .init(sensitivity:5,deadzone:0))
    }
}

final class TouchpadDesktopTests: XCTestCase {
    func testNoHIDDuringPauseStillResetsAtResume() {
        for pause in ["lock","sticks","macro","l1","r1"] {
            var session = DesktopSession(touchConfiguration:.init(sensitivity:0.35,deadzone:0))
            _=session.begin(.init(),at:0)
            _=session.receive(.init(),cause:.input,at:0,generation:session.generation)
            _=session.receiveTouch(TouchSamples.frame(100),at:0)
            XCTAssertEqual(session.receiveTouch(TouchSamples.frame(110),at:0.01),[.move(3,0)])
            func input(_ s:DesktopInput.Snapshot,_ cause:DesktopInput.Cause = .input,_ t:Double) {
                _=session.receive(s,cause:cause,at:t,generation:session.generation)
            }
            func input(_ s:DesktopInput.Snapshot,_ t:Double) { input(s,.input,t) }
            switch pause {
            case "lock":
                input(.init(r2:1),.r3(true),0.02); input(.init(r2:1),.tick,0.021)
                XCTAssertFalse(session.state.enabled)
                input(.init(),.r3(false),0.022); input(.init(),.r3(true),0.023)
                input(.init(r2:1),.tick,0.024); XCTAssertTrue(session.state.enabled)
                input(.init(),.r3(false),0.025)
            case "sticks":
                input(.init(buttons:[.l3]),0.02); input(.init(buttons:[.l3],l2:1),0.021)
                XCTAssertFalse(session.state.sticksEnabled)
                input(.init(buttons:[.l3]),0.022); input(.init(buttons:[.l3],l2:1),0.023)
                XCTAssertTrue(session.state.sticksEnabled); input(.init(),0.024)
            case "macro":
                input(.init(buttons:[.l1]),0.02); input(.init(buttons:[.l1]),.tick,0.28)
                XCTAssertEqual(session.state.layer,.macro); input(.init(),0.29)
            default:
                input(.init(buttons:pause == "l1" ? [.l1]:[.r1]),0.02)
                input(.init(),0.03)
            }
            let at = pause == "macro" ? 0.30:0.04
            input(.init(),at-0.001)
            XCTAssertEqual(session.receiveTouch(TouchSamples.frame(1000),at:at),[],pause)
            XCTAssertEqual(session.receiveTouch(TouchSamples.frame(1010),at:at+0.01),[.move(3,0)],pause)
        }
    }
    func testTouchIndependentOfUncenteredStickAndTriggerMultipliers() {
        for (l2,r2,expected):(Float,Float,Double) in [(0,0,100),(1,0,20),(0,1,250),(1,1,50)] {
            var s = DesktopSession(touchConfiguration:.init(sensitivity:1,deadzone:0))
            let input=DesktopInput.Snapshot(l2:l2,r2:r2,leftX:1)
            _=s.begin(input,at:0)
            XCTAssertTrue(TouchSamples.movement(s.receive(input,cause:.tick,at:0.01,generation:s.generation)).isEmpty)
            XCTAssertEqual(s.receiveTouch(TouchSamples.frame(100),at:0.01),[])
            let move=TouchSamples.movement(s.receiveTouch(TouchSamples.frame(200),at:0.02))
            XCTAssertEqual(move.count,1)
            XCTAssertEqual(move.first?.0 ?? -999,expected,accuracy:1)
            XCTAssertEqual(move.first?.1,0)
        }
    }
    func testPendingLockMacroAndOutputFailureSuppressTouch() {
        var s=DesktopSession(touchConfiguration:.init(sensitivity:1,deadzone:0))
        _=s.begin(.init(),at:0); _=s.receive(.init(),cause:.input,at:0,generation:s.generation)
        _=s.receiveTouch(TouchSamples.frame(100),at:0)
        _=s.receive(.init(r2:1),cause:.r3(true),at:0.01,generation:s.generation)
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(200),at:0.02),[])
        _=s.receive(.init(),cause:.r3(false),at:0.03,generation:s.generation)
        s.outputBlocked=true
        _=s.receive(.init(),cause:.input,at:0.04,generation:s.generation)
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(300),at:0.05),[])
        s.outputBlocked=false; _=s.receive(.init(),cause:.input,at:0.06,generation:s.generation)
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(400),at:0.07),[])
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(410),at:0.08),[.move(10,0)])
        _=s.receive(.init(buttons:[.l1]),cause:.input,at:0.09,generation:s.generation)
        _=s.receive(.init(buttons:[.l1]),cause:.tick,at:0.36,generation:s.generation)
        XCTAssertEqual(s.state.layer,.macro)
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(500),at:0.361),[])
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(510),at:0.37),[])
        _=s.receive(.init(),cause:.input,at:0.38,generation:s.generation)
        _=s.receive(.init(),cause:.input,at:0.381,generation:s.generation)
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(600),at:0.39),[])
        XCTAssertEqual(s.receiveTouch(TouchSamples.frame(610),at:0.40),[.move(10,0)])
        for state in [DesktopInput.State(enabled:false),DesktopInput.State(sticksEnabled:false)] {
            var locked=DesktopSession(enabled:state.enabled,sticksEnabled:state.sticksEnabled,touchConfiguration:linearConfiguration)
            _=locked.begin(.init(),at:0)
            _=locked.receive(.init(),cause:.input,at:0.01,generation:locked.generation)
            XCTAssertEqual(locked.receiveTouch(TouchSamples.frame(100),at:0.02),[])
            XCTAssertEqual(locked.receiveTouch(TouchSamples.frame(200),at:0.03),[])
        }
    }
    private var linearConfiguration:TouchpadInput.Configuration { .init(sensitivity:1,deadzone:0) }
}

final class TouchpadConnectionTests: XCTestCase {
    func testMicrophoneReportsAreNotTouchSamples() {
        var packet=[UInt8](repeating:0,count:78); packet[0]=0x31; packet[1]=2
        XCTAssertEqual(TouchpadInput.decode(reportID:0x31,bytes:packet,transport:.bluetooth),.ignored)
    }
    func testBluetoothTouchMovesCursorAndComposedLightUsesSameEndpoint() throws {
        let rig=ConnectionRig(); defer { rig.close() }; Desk.control.touchConfiguration=linear
        rig.connect(1,transport:"Bluetooth")
        let deliver=try XCTUnwrap(rig.hardware.inputHandlers[1]?.last)
        for position:UInt8 in [100,110] {
            var packet=BluetoothSamples.packet()
            packet.replaceSubrange(34...38,with:[7,position,0x40,6,0x80]);BluetoothSamples.seal(&packet)
            rig.clock.now += 0.01; deliver(.init(reportID:0x31,bytes:packet,transport:.bluetooth))
        }
        XCTAssertEqual(rig.events.filter{$0.type == .mouseMoved}.map{$0.dx},[10])
        XCTAssertEqual(Desk.output.setLightbar(r:1,g:2,b:3),HIDCode.success)
        let output=try XCTUnwrap(rig.hardware.reports.last?.1)
        guard output.count==78 else { return XCTFail("Expected Bluetooth output") }
        XCTAssertEqual(output[0],0x31); XCTAssertEqual(output[4] & 4,4); XCTAssertEqual(Array(output[47...49]),[1,2,3])
    }
    func emit(_ rig:ConnectionRig,_ x:Int, id:Int=7, time:Double) {
        rig.clock.now=time
        rig.controller.touch([(id,x,100)])
    }
    var linear:TouchpadInput.Configuration { .init(sensitivity:1,deadzone:0) }
    func testOtherReportsDoNotBreakSegmentButInputErrorClearsIt() {
        let r=ConnectionRig(); defer {r.close()}; Desk.control.touchConfiguration=linear; r.connect()
        emit(r,100,time:0.01)
        let deliver=r.hardware.inputHandlers[1]!.last!
        deliver(.init(type:.output,bytes:[]))
        deliver(.init(reportID:2,bytes:[]))
        let before=r.events.count
        emit(r,110,time:0.02)
        XCTAssertEqual(r.events.dropFirst(before).filter{$0.type == .mouseMoved}.map{$0.dx},[10])
        deliver(.init(result:HIDCode.error,bytes:[]))
        let reset=r.events.count
        emit(r,1000,time:0.03); XCTAssertEqual(r.events.count,reset)
        emit(r,1010,time:0.04)
        XCTAssertEqual(r.events.dropFirst(reset).filter{$0.type == .mouseMoved}.map{$0.dx},[10])
        XCTAssertTrue(r.fn.isEmpty)
    }
    func testSameDeviceOldSubscriptionCannotOutputOrPoisonNewBaseline() {
        let r=ConnectionRig(); defer {r.close()}; Desk.control.touchConfiguration=linear; r.connect()
        emit(r,100,time:0.01); emit(r,110,time:0.02)
        XCTAssertTrue(r.events.contains{$0.type == .mouseMoved})
        let old=r.hardware.inputHandlers[1]!.last!
        r.reconnect()
        XCTAssertTrue(r.runtime.accepting)
        XCTAssertEqual(r.hardware.activeInputs,1)
        emit(r,500,time:0.03); emit(r,510,time:0.04)
        let count=r.events.count
        for report in [TouchSamples.report([(7,1800,900)]),TouchSamples.report([]),TouchSamples.report([(7,100,100),(8,200,200)]),HIDInputReport(result:HIDCode.error,bytes:[])] {old(report)}
        XCTAssertEqual(r.events.count,count)
        emit(r,520,time:0.05)
        XCTAssertEqual(r.events.dropFirst(count).filter{$0.type == .mouseMoved}.map{$0.dx},[10])
    }
    func testRefreshFailureReallyRevokesAndStopsCurrentFrameThenRecovers() {
        let r=ConnectionRig(); defer {r.close()}; Desk.control.touchConfiguration=linear; r.connect()
        emit(r,100,time:0.01); emit(r,110,time:0.02)
        let count=r.events.count
        var delivering=false, failuresInside=0
        r.hardware.onWrite={if delivering && r.hardware.failure != HIDCode.success {failuresInside += 1}}
        r.hardware.failure=HIDCode.error; r.controller.quietly {r.controller.leftThumbstickButton!.setValue(1)}
        delivering=true; emit(r,200,time:0.03); delivering=false
        XCTAssertGreaterThan(failuresInside,0)
        XCTAssertFalse(r.runtime.accepting); XCTAssertGreaterThan(r.suspended,0)
        XCTAssertEqual(r.hardware.activeInputs,0)
        XCTAssertFalse(r.events.dropFirst(count).contains{$0.type == .mouseMoved || $0.type == .leftMouseDragged})
        r.hardware.failure=HIDCode.success; r.controller.quietly {r.controller.leftThumbstickButton!.setValue(0)}
        r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(1))
        XCTAssertTrue(r.runtime.accepting)
        let recovered=r.events.count
        emit(r,1000,time:0.04); XCTAssertEqual(r.events.count,recovered)
        emit(r,1010,time:0.05)
        XCTAssertEqual(r.events.dropFirst(recovered).filter{$0.type == .mouseMoved}.map{$0.dx},[10])
    }
    func testSuccessfulRefreshControlStillMovesAndTenSubscriptionsStayBounded() {
        let r=ConnectionRig(); defer {r.close()}; Desk.control.touchConfiguration=linear; r.connect()
        for cycle in 0..<10 {
            let t=Double(cycle)*0.1+0.01
            emit(r,100,time:t); r.controller.quietly {r.controller.leftThumbstickButton!.setValue(1)}
            let count=r.events.count
            emit(r,110,time:t+0.01)
            XCTAssertTrue(r.runtime.accepting)
            XCTAssertEqual(r.events.dropFirst(count).filter{$0.type == .mouseMoved}.map{$0.dx},[10])
            let old=r.hardware.inputHandlers[1]!.last!
            r.unplug(); XCTAssertEqual(r.hardware.activeInputs,0)
            r.controller.quietly {r.controller.leftThumbstickButton!.setValue(0)}; r.connect()
            XCTAssertEqual(r.hardware.activeInputs,1)
            let boundary=r.events.count; old(TouchSamples.report([(7,1000,100)]))
            XCTAssertEqual(r.events.count,boundary)
        }
        r.runtime.stop(); XCTAssertEqual(r.hardware.activeInputs,0)
    }
    /// Touch contacts only move the cursor; dictation needs the touchpad's press bit held to the deadline.
    func testContactsDoNotDictateButThePressStillDoes() {
        let r=ConnectionRig()
        defer {r.close()}; Desk.control.touchConfiguration=linear; r.connect()
        for (n,points) in [[(7,100,100)],[(7,110,100)],[],[(7,120,100),(8,200,100)]].enumerated() {
            r.clock.now=Double(n)*0.01
            r.hardware.deliver(1,TouchSamples.report(points))
        }
        XCTAssertTrue(r.fn.isEmpty); XCTAssertFalse(r.voice.held)
        XCTAssertTrue(r.events.allSatisfy{$0.type == .mouseMoved})
        let pad=r.controller
        deliverPress(pad.touchpadButton,1)
        XCTAssertFalse(r.voice.held);XCTAssertTrue(r.fn.isEmpty)
        let deadline=r.clock.jobs.filter{!$0.cancelled && $0.interval == nil}.min{$0.deadline < $1.deadline}!
        r.clock.now=deadline.deadline;deadline.action()
        XCTAssertTrue(r.voice.held); XCTAssertEqual(r.fn,[true])
        deliverPress(pad.touchpadButton,0)
        XCTAssertFalse(r.voice.held)
        r.input(.init(r2:1),cause:.r3(true)); r.input(.init(r2:1),cause:.tick)
        XCTAssertFalse(Desk.control.enabled)
        r.clock.advance(0.1) // Settle the preceding dictation release before checking the locked gesture.
        let count=r.fn.count
        deliverPress(pad.touchpadButton,1);r.clock.advance(0.5)
        XCTAssertFalse(r.voice.held); XCTAssertEqual(r.fn.count,count)
    }
}
