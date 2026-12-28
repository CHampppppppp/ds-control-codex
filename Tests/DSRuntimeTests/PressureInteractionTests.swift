import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// Drives the production runtime, compositor and keyboard; fakes stop at OS boundaries.
private final class PressureRig {
    let connection: ConnectionRig
    var sample = DesktopInput.Snapshot()
    init(connect: Bool = true, desktop: Bool = true, configuration: Configuration = .builtIn) {
        connection=ConnectionRig(desktop:desktop,configuration:configuration)
        if connect { connection.connect() }
    }
    deinit { connection.close() }
    func send(_ input: DesktopInput.Snapshot, after delay: Double = 0.01,
              cause: DesktopInput.Cause = .input) {
        sample = input; connection.clock.now += delay; connection.input(input, cause:cause)
    }
    func tick(after delay: Double = 0.01) { send(sample, after:delay, cause:.tick) }
    func enterMacro() {
        send(.init()); send(.init(buttons:[.l1])); tick(after:0.251)
        XCTAssertEqual(Desk.session.state.layer,.macro)
    }
    func requestWall() { send(.init(buttons:[.l1,.down])) }
    func arm(file: StaticString = #filePath, line: UInt = #line) {
        enterMacro(); requestWall()
        XCTAssertEqual(connection.hardware.reports.last?.1[11],0x25,"must actually establish confirmation wall",file:file,line:line)
        XCTAssertTrue(keys.isEmpty,"arming must not send a key",file:file,line:line)
    }
    /// Armed with the runtime's own timers run on the way, for tests that let time pass afterwards.
    func armRunning() {
        send(.init()); send(.init(buttons:[.l1])); connection.clock.advance(0.3)
        send(.init(buttons:[.l1,.down]),after:0); connection.clock.advance(0.05)
        XCTAssertTrue(Desk.session.interacting)
    }
    func depth(_ value: Float) { sample.r2=value; send(sample) }
    /// Business keys only: the Control-Command-Q pair (Q = 12) that locking sends for R6 is expected and excluded.
    var keys: [SentEvent] { connection.events.filter { ($0.type == .keyDown || $0.type == .keyUp || $0.type == .flagsChanged) &&
        KeyboardEventObservation.code($0) != 12 } }
    var downs: [Int64] { keys.filter(KeyboardEventObservation.isDown).map(KeyboardEventObservation.code) }
    var scrolls: [Int64] {
        connection.events.filter { $0.type == .scrollWheel }.map { $0.dy }
    }

    func leftInsurance() {
        sample.buttons.insert(.l3); sample.l2=0; send(sample)
        sample.l2=0.95; send(sample,cause:.tick)
        sample.buttons.remove(.l3); send(sample) // L2 is still deep: insurance tail.
        tick(); sample.l2=0; send(sample)
    }
}

final class PressureInteractionTests: XCTestCase {
    private func clicks(_ r:PressureRig)->Int {
        var previous=false, count=0
        for (_,bytes) in r.connection.hardware.reports {
            let current=bytes[3]==130 && bytes[4]==80
            if current && !previous {count += 1};previous=current
        }
        return count
    }
    func testFastAndSlowConfirmationUsesRealKeyboardAndOnePostWallClick() {
        for ms in [0,100,249,251,400] {
            let r=PressureRig();r.send(.init());r.send(.init(buttons:[.l1]))
            r.send(.init(buttons:[.l1,.down]),after:Double(ms)/1000)
            let reports=r.connection.hardware.reports
            let wall=reports.firstIndex{$0.1[11]==0x25}
            let click=reports.firstIndex{$0.1[3]==130 && $0.1[4]==80}
            XCTAssertNotNil(wall,"ms=\(ms)");XCTAssertNotNil(click,"ms=\(ms)")
            if let wall,let click {XCTAssertGreaterThan(click,wall)}
            XCTAssertTrue(r.keys.isEmpty)
            r.depth(0.5);r.depth(0.92)
            XCTAssertEqual(r.downs,[36],"ms=\(ms)")
            XCTAssertEqual(r.keys.map(\.type),[.keyDown,.keyUp]);XCTAssertTrue(r.keys.allSatisfy{$0.flags == []})
            XCTAssertEqual(clicks(r),1)
            for _ in 0..<3 {r.depth(0);r.depth(0.6);r.depth(1)}
            r.send(.init());XCTAssertEqual(r.downs,[36])
        }
    }
    func testLightTouchWaitTracksEnvironmentAndNeverResurrects() {
        for reason in ["recover","pid","launch","unavailable","nil","voice","square","deep"] {
            let r=PressureRig();r.send(.init());r.send(.init(buttons:[.l1]))
            r.send(.init(buttons:[.l1,.down],r2:0.3))
            XCTAssertTrue(Desk.session.interacting,reason)
            XCTAssertFalse(r.connection.hardware.reports.contains{$0.1[11]==0x25});XCTAssertEqual(clicks(r),0)
            switch reason {
            case "pid":r.connection.target = .init(pid:2,launch:1)
            case "launch":r.connection.target = .init(pid:1,launch:2)
            case "nil":r.connection.target=nil
            case "unavailable":r.connection.sessionUsable=false
            case "voice":XCTAssertTrue(r.connection.runtime.startVoice())
            case "square":r.sample.buttons.insert(.square);r.send(r.sample)
            case "deep":r.depth(0.5)
            default:break
            }
            Desk.control.coordinator.environmentChanged(at:r.connection.clock.now)
            r.connection.target = .init(pid:1,launch:1);r.connection.sessionUsable=true
            if reason == "voice" {r.connection.runtime.stopVoice()}
            r.sample.buttons=[.l1];r.send(r.sample);r.depth(0)
            r.depth(0.5);r.depth(0.92)
            if reason == "recover" {XCTAssertEqual(r.downs,[36]);XCTAssertEqual(clicks(r),1)}
            else {XCTAssertFalse(r.downs.contains(36),reason);XCTAssertFalse(r.downs.contains(19),reason);XCTAssertEqual(clicks(r),0,reason)}
        }
    }
    // Issue 31: with the guard armed (L1 held), voice input ends the guard and starts in the same press.
    func testVoiceInputEndsTheArmedGuardAndStarts() {
        for armed in [true,false] {   // armed; or already ended under the same L1 hold
            let r=PressureRig(),rig=r.connection;r.armRunning()
            if !armed {r.sample.buttons.insert(.square);r.send(r.sample);r.sample.buttons=[.l1];r.send(r.sample)}
            rig.fn=[]
            deliverPress(rig.controller.touchpadButton,1);rig.clock.advance(0.5)
            XCTAssertTrue(rig.voice.held,"armed=\(armed)");XCTAssertFalse(Desk.session.interacting)
            XCTAssertNotEqual(rig.hardware.reports.last?.1[11],0x25,"the wall is gone")
            deliverPress(rig.controller.touchpadButton,0);rig.clock.advance(0.01)
            XCTAssertFalse(rig.voice.held);XCTAssertEqual(rig.fn.last,false)
        }
        // A tap (Space by default) still does nothing there and leaves the guard armed.
        let tap=PressureRig();tap.armRunning()
        deliverPress(tap.connection.controller.touchpadButton,1);tap.connection.clock.advance(0.05)
        deliverPress(tap.connection.controller.touchpadButton,0);tap.connection.clock.advance(0.5)
        XCTAssertTrue(Desk.session.interacting,"still armed")
        XCTAssertTrue(tap.keys.isEmpty,"no Space")
        XCTAssertEqual(tap.connection.fn,[])
        // Outside the guard, L1 held is its own layer: the touchpad stays out of it.
        let layer=PressureRig();layer.enterMacro()
        deliverPress(layer.connection.controller.touchpadButton,1);layer.connection.clock.advance(0.5)
        XCTAssertFalse(layer.connection.voice.held)
    }
    // Issue 31 again: armed within the L1 hold time and let go without sending, L1 stayed "pending" and voice input was
    // refused until L1 was pressed once more.
    func testVoiceInputWorksAfterLeavingTheGuardWithoutSending() {
        for order in ["l1 first","down first","together","slow"] {
            let r=PressureRig(),rig=r.connection
            r.send(.init());r.send(.init(buttons:[.l1]))
            rig.clock.advance(order == "slow" ? 0.3:0.1)
            r.send(.init(buttons:[.l1,.down]),after:0);rig.clock.advance(0.5)
            XCTAssertTrue(Desk.session.interacting,order)
            if order == "l1 first" {r.send(.init(buttons:[.down]))}
            if order == "down first" {r.send(.init(buttons:[.l1]))}
            r.send(.init());rig.clock.advance(0.5);rig.fn=[]
            XCTAssertFalse(Desk.session.l1Pending,order)
            deliverPress(rig.controller.touchpadButton,1);rig.clock.advance(0.5)
            XCTAssertTrue(rig.voice.held,order)
            deliverPress(rig.controller.touchpadButton,0);rig.clock.advance(0.01)
            XCTAssertFalse(rig.voice.held,order);XCTAssertTrue(r.keys.isEmpty,order)
        }
    }
    // The dictation tool's own key put on the pad by hand (here right Option, as in the maintainer's file) is voice input too.
    func testADictationKeyBoundByHandEndsTheArmedGuard() {
        for same in [true,false] {
            let toggle=same ? 61:62
            let r=PressureRig(configuration:ConfigFixture.value(
                "\"macros\":{\"binding:1\":{\"keyCodes\":[61],\"mode\":\"tap\"},\"dictation_toggle\":{\"keyCodes\":[\(toggle)]}},\"triggers\":{\"double:touchpad\":\"binding:1\"}"))
            r.armRunning()
            let rig=r.connection,pad=rig.controller.touchpadButton
            deliverPress(pad,1);rig.clock.advance(0.05);deliverPress(pad,0);rig.clock.advance(0.1);deliverPress(pad,1)
            XCTAssertEqual(Desk.session.interacting,!same)
            XCTAssertEqual(r.keys.map(KeyboardEventObservation.code),same ? [61,61]:[])
        }
    }
    func testVoiceButtonAndDoubleTapEndTheArmedGuardToo() {
        // One rig at a time: each puts back what it found, so the next is made after the last is gone.
        do {
            let twice=PressureRig(),rig=twice.connection;twice.armRunning();rig.fn=[]
            let pad=rig.controller.touchpadButton
            deliverPress(pad,1);rig.clock.advance(0.05);deliverPress(pad,0);rig.clock.advance(0.1);deliverPress(pad,1)
            XCTAssertEqual(rig.fn,[true,false]);XCTAssertFalse(Desk.session.interacting);XCTAssertTrue(twice.keys.isEmpty)
        }
        do {
            let button=PressureRig(configuration:ConfigFixture.value("\"base\":{\"square\":\"dictation\"}"));button.armRunning()
            button.sample.buttons.insert(.square);button.send(button.sample);button.connection.clock.advance(0.05)
            XCTAssertTrue(button.connection.voice.held);XCTAssertFalse(Desk.session.interacting);XCTAssertTrue(button.keys.isEmpty)
            button.sample.buttons=[.l1];button.send(button.sample);button.connection.clock.advance(0.01)
            XCTAssertFalse(button.connection.voice.held)
        }
        // The guard already ended by another press, L1 still held.
        do {
            let later=PressureRig(configuration:ConfigFixture.value("\"base\":{\"square\":\"dictation\"}"));later.armRunning()
            later.sample.buttons.insert(.create);later.send(later.sample);later.sample.buttons=[.l1];later.send(later.sample)
            XCTAssertFalse(Desk.session.interacting)
            later.sample.buttons.insert(.square);later.send(later.sample);later.connection.clock.advance(0.05)
            XCTAssertTrue(later.connection.voice.held);XCTAssertTrue(later.keys.isEmpty)
        }
    }
    func testPostWallHintHonorsHapticSettingsWithoutChangingConfirmation() throws {
        for suppression in ["none","off","higher"] {
            let r=PressureRig()
            if suppression == "off" {Desk.output.haptics.setHapticsEnabled(false)}
            if suppression == "higher" {_=try Desk.output.haptics.play(named:"toggle-on",priority:.toggle)}
            r.send(.init());r.send(.init(buttons:[.l1]));r.send(.init(buttons:[.l1,.down]))
            XCTAssertEqual(clicks(r),suppression == "none" ? 1:0)
            XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0x25)
            r.depth(0.5);r.depth(0.92);XCTAssertEqual(r.downs,[36])
            r.connection.clock.advance(1);XCTAssertEqual(clicks(r),suppression == "none" ? 1:0)
        }
    }
    func testHintWriteReentryCannotSendReturnOrDestroyReplacement() {
        for replacement in [false,true] {
            let r=PressureRig();var fired=false
            r.connection.hardware.onWrite={
                guard !fired,let report=r.connection.hardware.reports.last?.1,report[3]==130,report[4]==80 else{return}
                fired=true;r.send(.init())
                if replacement {r.send(.init(buttons:[.l1]));r.send(.init(buttons:[.l1,.down]))}
            }
            r.send(.init(buttons:[.l1]));r.send(.init(buttons:[.l1,.down]));XCTAssertTrue(fired)
            r.depth(0.5);r.depth(0.92)
            XCTAssertEqual(r.downs,replacement ? [36]:[])
            r.connection.hardware.onWrite={}
        }
    }
    func testGenericAtSenderRemainsAvailableOutsideChordProcessing() {
        let r=PressureRig();r.send(.init(buttons:[.l1]));r.send(.init(buttons:[.l1,.down],r2:0.6))
        XCTAssertTrue(r.keys.isEmpty)
        XCTAssertEqual(Desk.control.coordinator.keyboard.send(.at),.success)
        XCTAssertEqual(r.downs,[0]);XCTAssertEqual(r.keys.first!.text," @");XCTAssertEqual(r.keys.count,2)
    }
    func testFreshWallStrokeConfirmsOnceWithCleanReturn() {
        let r=PressureRig(); r.arm(); r.depth(0.5)
        XCTAssertTrue(r.keys.isEmpty); r.depth(0.92)
        XCTAssertEqual(r.downs,[36])
        XCTAssertEqual(r.keys.map(KeyboardEventObservation.code),[36,36])
        XCTAssertEqual(r.keys.map(\.type),[.keyDown,.keyUp])
        XCTAssertTrue(r.keys.allSatisfy { $0.flags == [] })
        for _ in 0..<4 { r.tick(); r.depth(1) }
        r.depth(0); r.depth(0.6); r.depth(1)
        XCTAssertEqual(r.downs,[36],"same L1 hold cannot reapprove or type @")
        XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0)
    }

    func testTouchPreviewRetreatAndSkippedWallNeverLeakKeys() {
        // Depths travel as bytes (1/255 steps), so each retreat is at least one step past its boundary.
        let paths: [[Float]] = [[0.2,0.19,0.6,1],[0.5,0.5,0.45,1],[0.75,0.69,1],[0.49,0.92],[0.92],[1]]
        for path in paths {
            let r=PressureRig(); r.arm()
            for value in path { r.depth(value); r.tick() }
            XCTAssertTrue(r.keys.isEmpty,"cancelled path \(path) must not leak @, y or Return")
        }
        let r=PressureRig(); r.arm(); r.depth(0.75); r.depth(0.7001)
        XCTAssertTrue(r.keys.isEmpty); r.depth(0.92)
        XCTAssertEqual(r.downs,[36],"retreat strictly below 0.05 is tolerated")
    }

    func testEarlierActionOrDeepeningTouchRejectsConfirmationWithoutAtFallback() {
        for prior in 1..<5 {
            let r=PressureRig()
            var zoomKeyCount=0
            do {
                r.send(.init(buttons:[.l1]))
                if prior == 1 { r.send(.init(buttons:[.l1],r2:0.6)) }
                r.sample.r2=0; r.tick(after:0.251)
                if prior == 2 { r.send(.init(buttons:[.l1,.square])); r.send(.init(buttons:[.l1])) }
                if prior == 3 { r.depth(0.3) }
                if prior == 4 {
                    r.send(.init(buttons:[.l1],rightY:1))
                    XCTAssertEqual(r.downs,[55,24],"zoom must actually output before entry")
                    r.send(.init(buttons:[.l1]))
                    zoomKeyCount=r.keys.count
                }
                r.sample.buttons.insert(.down); r.send(r.sample)
            }
            let boundary=r.keys.count
            r.depth(0.6); r.depth(0.95)
            XCTAssertFalse(r.keys.dropFirst(boundary).contains { KeyboardEventObservation.code($0)==36 })
            XCTAssertFalse(r.connection.hardware.reports.contains { $0.1[11]==0x25 },"unqualified entry \(prior)")
            if prior == 4 {
                XCTAssertTrue(r.keys.dropFirst(zoomKeyCount).isEmpty,"arrow forbids @ after earlier zoom")
                XCTAssertEqual(r.downs,[55,24],"dirty entry neither types @ nor approves")
                r.send(.init()); r.enterMacro(); r.requestWall(); r.depth(0.5); r.depth(0.92)
                XCTAssertEqual(r.downs,[55,24,36],"actual release permits a fresh legal confirmation once")
            }
        }
    }

    func testCancelledHoldNeedsActualReleaseAndNewL1AndArrow() {
        let r=PressureRig(); r.arm(); r.depth(0.6); r.depth(0.4)
        r.depth(0); r.depth(0.6); r.depth(1)
        r.sample.buttons.remove(.down); r.send(r.sample); r.sample.buttons.insert(.down); r.send(r.sample)
        r.depth(0.6); r.depth(1); XCTAssertTrue(r.keys.isEmpty)
        r.send(.init()); r.enterMacro(); r.requestWall(); r.depth(0.5); r.depth(0.92)
        XCTAssertEqual(r.downs,[36])
    }

    func testRecoveryFilterCannotConvertHeldTriggerIntoActualRelease() {
        let r=PressureRig(connect:false)
        r.connection.controller.rightTrigger.setValue(1)
        r.connection.connect()
        r.send(.init(buttons:[.l1],r2:1)); r.tick(after:0.251)
        r.send(.init(buttons:[.l1,.down],r2:1)); r.depth(0.6); r.depth(1)
        XCTAssertTrue(r.keys.isEmpty)
        XCTAssertFalse(r.connection.hardware.reports.contains { $0.1[11]==0x25 })
        r.connection.controller.rightTrigger.setValue(0)
        r.send(.init()); r.arm(); r.depth(0.5); r.depth(0.92)
        XCTAssertEqual(r.downs,[36])
    }

    func testEachCancellationWinsOverThresholdAndNeverFallsBack() {
        // Out-of-range depths (NaN, ±∞, <0, >1) cannot arrive in an 8-bit report; DesktopInputTests' badDepth covers them.
        for reason in 0..<13 {
            let r=PressureRig(); r.arm(); r.depth(0.6)
            switch reason {
            case 0: r.sample.buttons.remove(.l1); r.sample.r2=0.92; r.send(r.sample)
            case 1: r.sample.buttons.remove(.l1); r.sample.l2=0.7; r.sample.r2=0.92; r.send(r.sample)
            case 2: r.sample.r2=0.92; r.send(r.sample,cause:.r3(true)); r.tick()
            case 3: r.connection.hardware.remove?(1)
            case 4: r.connection.unplug()
            case 5: r.connection.runtime.stop()
            case 6: XCTAssertTrue(r.connection.runtime.startVoice())
            case 7: r.connection.target = .init(pid:2,launch:1); Desk.control.coordinator.environmentChanged(at:r.connection.clock.now)
            case 8: r.connection.sessionUsable=false; Desk.control.coordinator.environmentChanged(at:r.connection.clock.now)
            case 9: r.sample.buttons.insert(.square); r.sample.r2=0.92; r.send(r.sample)
            case 10: r.connection.hardware.failure=HIDCode.error; _=Desk.output.setLightbar(r:1,g:2,b:3)
            case 11: r.connection.target = .init(pid:1,launch:2); Desk.control.coordinator.environmentChanged(at:r.connection.clock.now)
            default: r.connection.target=nil; Desk.control.coordinator.environmentChanged(at:r.connection.clock.now)
            }
            r.depth(0.92); r.depth(1); r.tick()
            XCTAssertTrue(r.keys.isEmpty,"cancel reason \(reason) must consume all business keys")
            XCTAssertFalse(KeyboardEventObservation.commandHeld(r.keys))
        }
    }

    func testSuccessfulHIDWriteReenteringCancelOrReplacementCannotApprove() {
        for interruption in 0..<3 {
            let r=PressureRig(); r.enterMacro()
            var fired=false
            r.connection.hardware.onWrite = {
                guard !fired,r.connection.hardware.reports.last?.1[11]==0x25 else { return }
                fired=true
                if interruption == 1 {
                    r.connection.hardware.remove?(1)
                    r.connection.connect(1)
                } else {
                    r.send(.init())
                    if interruption == 2 {
                        r.enterMacro(); r.requestWall(); r.depth(0.6); r.depth(0.4)
                    }
                }
            }
            r.requestWall(); XCTAssertTrue(fired,"must reach real HID write")
            r.depth(0.5); r.depth(0.92); r.tick()
            XCTAssertTrue(r.keys.isEmpty,"old successful return must not revive a cancelled arm")
            r.connection.hardware.onWrite={}
            r.send(.init()); r.arm(); r.depth(0.5); r.depth(0.92)
            XCTAssertEqual(r.downs,[36],"only a fresh arm may approve after recovery")
        }
    }

    func testWallFailureAndKeepaliveFailureNeverEnableApproval() {
        for initial in [false,true] {
            let r=PressureRig(); r.enterMacro()
            if initial { r.connection.hardware.failure=HIDCode.error }
            r.requestWall()
            if !initial { r.depth(0.5); r.connection.hardware.failure=HIDCode.error; _=Desk.output.setLightbar(r:1,g:2,b:3) }
            XCTAssertFalse(r.connection.runtime.accepting)
            r.depth(0.92); r.tick(); XCTAssertTrue(r.keys.isEmpty)
            let old=r.connection.clock.jobs.map(\.action), boundary=r.connection.hardware.reports.count
            old.forEach { $0() }; XCTAssertEqual(r.connection.hardware.reports.count,boundary)
        }
    }

    func testBothInsuranceTransitionsAndDeepL2TailPreserveConfirmation() {
        let r=PressureRig(); r.arm()
        for expected in [false,true] {
            r.leftInsurance(); XCTAssertEqual(Desk.session.state.sticksEnabled,expected)
            XCTAssertEqual(Desk.session.state.layer,.macro)
            XCTAssertTrue(r.keys.isEmpty)
            XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0x25)
        }
        r.depth(0.5); r.depth(0.92); XCTAssertEqual(r.downs,[36])
    }



    func testEveryApprovalEventConstructionFailurePostsNothing() {
        for failAt in 0..<2 {
            let r=PressureRig(); r.arm(); r.depth(0.5)
            var count=0,fired=false
            r.connection.keyFactory = { code,down in
                if code==36 {
                    defer { count += 1 }
                    if count==failAt { fired=true; return false }
                }
                return true
            }
            r.depth(0.92); XCTAssertTrue(fired); XCTAssertTrue(r.keys.isEmpty)
            Desk.control.coordinator.keyboard.flush(); r.tick()
            XCTAssertTrue(r.keys.isEmpty,"failed transaction is never replayed")
        }
    }

    func testPartialApprovalPostFailureOnlyRetriesReleasesNeverReturnOrY() {
        enum Fault: Error { case injected }
        for failAt in 0..<2 {
            for deliveredBeforeFailure in [false,true] {
                let r=PressureRig(); r.arm(); r.depth(0.5)
                var calls=0,fired=false,attempts:[SentEvent]=[],delivered:[SentEvent]=[]
                r.connection.keyBoundary = { event in
                    attempts.append(event)
                    if !fired {
                        defer { calls += 1 }
                        if calls==failAt {
                            fired=true
                            if deliveredBeforeFailure { delivered.append(event) }
                            throw Fault.injected
                        }
                    }
                    delivered.append(event)
                }
                r.depth(0.92); XCTAssertTrue(fired)
                let boundary=attempts.count
                Desk.control.coordinator.keyboard.flush(); r.tick(); r.depth(1)
                XCTAssertTrue(attempts.dropFirst(boundary).allSatisfy(KeyboardEventObservation.isRelease))
                XCTAssertLessThanOrEqual(delivered.filter { KeyboardEventObservation.code($0)==36 && $0.type == .keyDown }.count,1)
                XCTAssertFalse(KeyboardEventObservation.commandHeld(delivered))
            }
        }
    }



    func testPersistentReturnReleaseFailureBlocksBusinessAndDoesNotResumeOldConfirmation() {
        enum Fault: Error { case release }
        let r=PressureRig(); r.arm(); r.depth(0.5)
        var failing=true,failed=0,attempts:[SentEvent]=[]
        r.connection.keyBoundary = { event in
            attempts.append(event)
            if failing && KeyboardEventObservation.code(event)==36 && event.type == .keyUp {
                failed += 1; throw Fault.release
            }
        }
        r.depth(0.92); XCTAssertGreaterThan(failed,0)
        XCTAssertTrue(Desk.control.coordinator.keyboard.cleanupFailed)
        let boundary=attempts.count
        r.sample.buttons.insert(.square); r.send(r.sample); r.tick()
        XCTAssertTrue(attempts.dropFirst(boundary).allSatisfy(KeyboardEventObservation.isRelease))
        failing=false; Desk.control.coordinator.keyboard.flush()
        XCTAssertTrue(Desk.control.coordinator.keyboard.ready)
        r.depth(0); r.depth(0.5); r.depth(0.92)
        XCTAssertEqual(attempts.filter { KeyboardEventObservation.code($0)==36 && $0.type == .keyDown }.count,1)
    }

    func testR2DepthNeverDivertsR1FromTapOrHoldOrCreatesScroll() {
        for depth:Float in [0,0.1999,0.2,0.6,1] {
            for duration in [0.25,0.2501,1.0] {
                let r=PressureRig()
                r.send(.init(r2:depth))
                r.send(.init(buttons:[.r1],r2:depth))
                r.tick(after:duration)
                XCTAssertEqual(r.downs,duration>0.25 ? [55,48]:[])
                r.sample.r2=1;r.send(r.sample,after:0)
                r.sample.r2=0;r.send(r.sample,after:0)
                r.send(.init(),after:0)
                XCTAssertTrue(r.scrolls.isEmpty,"R2 alone cannot scroll")
                XCTAssertEqual(r.downs,duration>0.25 ? [55,48]:[48])
                XCTAssertFalse(KeyboardEventObservation.commandHeld(r.keys))
                XCTAssertEqual(r.keys.last?.flags,[])
                XCTAssertFalse(r.connection.hardware.reports.contains { $0.1[11]==0x21 })
            }
        }
    }







    func testConfirmationUsesPersistentFullReportsAndCurrentDemandCleanup() {
        let r=PressureRig(); _=Desk.output.setLightbar(r:9,g:8,b:7)
        r.arm()
        let report=r.connection.hardware.reports.last!.1
        XCTAssertEqual(report.count,63); XCTAssertEqual(report[0],2)
        XCTAssertEqual(Array(report[11...21]),[0x25,72,0,7,0,0,0,0,0,0,0])
        XCTAssertEqual(Array(report[45...47]),[9,8,7])
        r.tick(after:0.6); XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0x25)
        r.send(.init()); XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0)
        XCTAssertTrue(r.keys.isEmpty)
    }

    func testOldPlaybackAndCallbacksCannotRestoreInteractionAfterReconnect() {
        let r=PressureRig(); r.arm(); r.depth(0.5)
        let old=Desk.output.haptics, callbacks=r.connection.clock.jobs.map(\.action)
        r.connection.hardware.remove?(1); r.connection.connect(1)
        let boundary=r.connection.hardware.reports.count
        callbacks.forEach { $0() }; XCTAssertFalse((try? old.play(named:"confirm-wall")) ?? true)
        XCTAssertEqual(r.connection.hardware.reports.count,boundary)
        XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0)
        r.depth(0.92); XCTAssertTrue(r.keys.isEmpty)
    }

    func testCurrentRecordingAndLeftWallAreRecomputedAfterInteractionExit() throws {
        let r=PressureRig(); r.arm(); let playback=Desk.output.haptics
        let speech=playback.beginSpeech()
        XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0x25,"confirmation outranks recording")
        try playback.setWall(named:"confirm-wall",side:.left,on:true)
        r.send(.init())
        XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0x26)
        XCTAssertEqual(r.connection.hardware.reports.last?.1[22],0x25)
        playback.endSpeech(session:speech)
        r.arm(); let next=playback.beginSpeech()
        playback.setEnabled(false,announce:false)
        XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0)
        XCTAssertEqual(r.connection.hardware.reports.last?.1[22],0)
        playback.endSpeech(session:next); playback.setEnabled(true,announce:false)
        XCTAssertEqual(r.connection.hardware.reports.last?.1[11],0)
        r.depth(0.5); r.depth(0.92); XCTAssertTrue(r.keys.isEmpty)
    }

    func testNoHapticsKeepsConfirmationWallAndSingleReturn() {
        let r=PressureRig(); Desk.output.haptics.setHapticsEnabled(false)
        r.arm(); r.depth(0.5); r.depth(0.92); XCTAssertEqual(r.downs,[36])
    }

    func testDesktopDisabledAndTotalLockRejectConfirmation() {
        do {
            let r=PressureRig(desktop:false)
            r.send(.init(buttons:[.l1])); r.tick(after:0.3); r.requestWall(); r.depth(0.5); r.depth(0.92)
            XCTAssertTrue(r.keys.isEmpty); XCTAssertTrue(r.scrolls.isEmpty)
        }
        let r=PressureRig(); r.send(.init(r2:0.95),cause:.r3(true)); r.tick()
        XCTAssertFalse(Desk.session.state.enabled)
        r.send(.init(),cause:.r3(false)); r.tick(after:0.3)
        r.send(.init(buttons:[.l1])); r.tick(after:0.3); r.requestWall(); r.depth(0.5); r.depth(0.92)
        XCTAssertTrue(r.keys.isEmpty); XCTAssertTrue(r.scrolls.isEmpty)
    }

    func testSuccessfulActionsRoundTripRealTrackerWriterAndStrictReport() throws {
        for mode in ["confirm_return","failed"] {
            let r=PressureRig(); var tracker=UsageTracker(), records:[UsageEvent]=[]
            _=tracker.install([],now:0)
            Desk.control.coordinator.observe = { sample,outputs,time in
                var raw=Set(sample.buttons.map { String(describing:$0) })
                if sample.r2>0.5 { raw.insert("r2") }
                records += tracker.observe(raw,context:.init(layer:UsageTracker.layer(Desk.session.state.layer)),now:time,
                                           outputs:outputs,l2:sample.l2,r2:sample.r2)
            }
            do {
                r.arm(); r.depth(0.5)
                if mode == "failed" {
                    enum Fault: Error { case post }
                    r.connection.keyBoundary = { if KeyboardEventObservation.code($0)==36 { throw Fault.post } }
                }
                r.depth(0.92)
            }
            r.send(.init())
            let actions=records.filter { $0.event=="action" && ["confirm_return"].contains($0.action) }
            XCTAssertEqual(actions.count,mode == "failed" ? 0:1)
            XCTAssertTrue(actions.allSatisfy { $0.executed && !$0.cancelled && $0.input != "square" && $0.command_id == nil })
            if mode == "confirm_return" { XCTAssertTrue(actions.allSatisfy { ["r2","l1+r2"].contains($0.input) }) }
            let dir=try UsageFixture.directory(); defer { try? FileManager.default.removeItem(at:dir) }
            let url=dir.appendingPathComponent("usage.jsonl"), writer=try UsageWriter.open(url:url)
            XCTAssertTrue(writer.submit(records)); UsageFixture.finish(writer)
            let report=UsageReport.read(url:url); XCTAssertTrue(report.complete,report.text)
            r.connection.keyBoundary=nil
        }
    }


    func testOrdinaryAtAndR2AccelerationRemainOutsideInteraction() {
        let r=PressureRig(); r.enterMacro(); r.depth(0.6)
        XCTAssertEqual(r.downs,[0]);XCTAssertEqual(r.keys.first!.text," @"); XCTAssertFalse(r.downs.contains(36))
        var session=DesktopSession(cursorSpeed:100)
        _=session.begin(.init(),at:0)
        let plain=session.receive(.init(leftX:1),cause:.tick,at:0.05,generation:session.generation)
        let fast=session.receive(.init(r2:1,leftX:1),cause:.tick,at:0.1,generation:session.generation)
        func dx(_ events:[DesktopInput.Output]) -> Double { events.reduce(0) { total,event in if case .move(let x,_)=event { return total+x }; return total } }
        XCTAssertGreaterThan(dx(fast),dx(plain))
    }

    func testCancellationDuringReturnSubmissionOnlyFinishesRelease() {
        for replace in [false,true] {
            let r=PressureRig(); r.arm(); r.depth(0.5)
            var attempted:[SentEvent]=[], fired=false
            r.connection.keyBoundary = { event in
                attempted.append(event)
                guard !fired,event.type == .keyDown,KeyboardEventObservation.code(event)==36 else {return}
                fired=true
                if replace {
                    r.connection.hardware.remove?(1)
                    r.connection.connect(1)
                } else { r.send(.init()) }
            }
            r.depth(0.92); XCTAssertTrue(fired)
            Desk.control.coordinator.keyboard.flush();r.tick()
            XCTAssertEqual(attempted.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[36])
            XCTAssertEqual(attempted.last?.type,.keyUp);XCTAssertEqual(attempted.last?.flags,[])
            XCTAssertFalse(KeyboardEventObservation.commandHeld(attempted))
        }
    }

    func testDryRunCannotCreateConfirmationSuccess() {
        let r=PressureRig(); Desk.dryRun=true; Desk.control.coordinator.keyboard.dryRun=true
        r.enterMacro(); r.requestWall(); r.depth(0.5); r.depth(0.92)
        XCTAssertTrue(r.keys.isEmpty); XCTAssertTrue(r.scrolls.isEmpty)
    }


}
