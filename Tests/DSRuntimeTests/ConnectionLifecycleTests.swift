import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class ConnectionLifecycleTests: XCTestCase {
    func testOptionsMouseActionClicksOnceThroughTheCoordinator() {
        let config=ConfigFixture.value(#""base":{"options":"mouse_right"}"#)
        let r=ConnectionRig(configuration:config)
        defer {r.close()};r.connect()
        r.events=[]
        r.input(.init(buttons:[.options]))
        r.clock.advance(0.1)
        r.input(.init())
        XCTAssertEqual(r.events.filter{$0.type == .rightMouseDown}.count,1)
        XCTAssertEqual(r.events.filter{$0.type == .rightMouseUp}.count,1)
    }
    func testTouchpadShortSupportsTheSharedKeyAndMouseActions() {
        for (action,keyCode,mouseDown) in [("tab",48,SentEvent.Kind?.none),("mouse_right",-1,.rightMouseDown)] {
            let config=ConfigFixture.value("\"base\":{\"touchpad\":\""+action+"\"}")
            let r=ConnectionRig(configuration:config)
            defer {r.close()};r.connect()
            let button=r.controller.touchpadButton
            r.events=[]
            deliverPress(button,1);r.clock.advance(0.1);deliverPress(button,0);r.clock.advance(TriggerStage.doubleWindow)
            if keyCode >= 0 {XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[Int64(keyCode)])}
            else {
                XCTAssertEqual(r.events.filter{$0.type == mouseDown}.count,1)
                XCTAssertEqual(r.events.filter{$0.type == .rightMouseUp}.count,1)
            }
        }
    }
    func testTouchpadShortRecordedKeyAndNoneKeepLongVoiceSeparate() {
        for action in ["custom_key","none"] {
            let plan=action == "custom_key" ? #", "recordedKeys":{"base":{"touchpad":{"keyCode":53,"modifiers":[]}}}"# : ""
            let config=ConfigFixture.value("\"base\":{\"touchpad\":\""+action+"\"}"+plan)
            let r=ConnectionRig(configuration:config)
            defer {r.close()};r.connect()
            let button=r.controller.touchpadButton
            r.events=[];r.fn=[]
            deliverPress(button,1);r.clock.advance(0.1);deliverPress(button,0);r.clock.advance(TriggerStage.doubleWindow)
            XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),action == "custom_key" ? [53]:[])
            XCTAssertTrue(r.fn.isEmpty)
            r.events=[]
            deliverPress(button,1);r.clock.advance(0.4);deliverPress(button,0)
            XCTAssertTrue(r.events.filter{$0.type == .keyDown}.isEmpty)
            XCTAssertFalse(r.fn.isEmpty,"long touch must keep dictation")
        }
    }
    func testTouchpadHoldExecutesChosenActionOnceWithoutVoiceOrShortPress() {
        for (action,code) in [("tab",48),("copy",8),("custom_key",53),("none",-1)] {
            let recorded=action == "custom_key" ? #", "recordedKeys":{"base":{"touchpadHold":{"keyCode":53,"modifiers":[]}}}"# : ""
            let config=ConfigFixture.value("\"base\":{\"touchpad\":\"space\",\"touchpadHold\":\""+action+"\"},\"parameters\":{\"touchpadHoldThreshold\":0.5}"+recorded)
            let r=ConnectionRig(configuration:config)
            defer {r.close()};r.connect()
            let button=r.controller.touchpadButton
            r.events=[];r.fn=[]
            deliverPress(button,1);r.clock.advance(0.499)
            XCTAssertTrue(r.events.filter{$0.type == .keyDown}.isEmpty)
            r.clock.advance(0.001);r.clock.advance(0.4);deliverPress(button,0)
            let keys=r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code)
            XCTAssertEqual(keys,code < 0 ? []:[Int64(code)],action)
            XCTAssertTrue(r.fn.isEmpty,action)
            XCTAssertFalse(keys.contains(49),"long release must not send short-press space")
        }
    }
    func testTouchpadRecordedKeyIsCancelledWhenTargetChanges() {
        let config=ConfigFixture.value(#""base":{"touchpad":"custom_key"},"recordedKeys":{"base":{"touchpad":{"keyCode":53,"modifiers":[]}}}"#)
        let r=ConnectionRig(configuration:config)
        defer {r.close()};r.connect()
        let button=r.controller.touchpadButton
        deliverPress(button,1);r.target = .init(pid:2,launch:2);r.clock.advance(0.1);deliverPress(button,0)
        XCTAssertTrue(r.events.filter{$0.type == .keyDown}.isEmpty)
    }
    func testTouchpadCancellationWinsSameObservationAtEquality() {
        for released in [false,true] { for kind in ["l1","r1","lock","session","target","busy"] {
            let r=ConnectionRig()
            let pad=r.controller
            defer {r.close()};r.connect()
            var starts=0,spaces=0
            r.runtime.onVoiceStarted={starts += 1};r.runtime.onTouchpadSpace={_ in spaces += 1}
            let button=pad.touchpadButton
            deliverPress(button,1);let old=r.clock.jobs.filter{$0.interval == nil}.map(\.action)
            switch kind {
            case "l1":pad.leftShoulder.setValue(1)
            case "r1":pad.rightShoulder.setValue(1)
            case "lock":pad.batch {pad.rightThumbstickButton!.setValue(1);pad.rightTrigger.setValue(1)}
            case "session":r.sessionUsable=false
            case "target":r.target = .init(pid:1,launch:2)
            default:Desk.control.coordinator.session.outputBlocked=true
            }
            r.clock.now=0.3
            if released {deliverPress(button,0)} else {old.forEach{$0()};deliverPress(button,0)}
            r.sessionUsable=true;r.target = .init(pid:1,launch:1)
            pad.batch {[pad.leftShoulder,pad.rightShoulder,pad.rightThumbstickButton!,pad.rightTrigger].forEach {$0.setValue(0)}}
            Desk.control.coordinator.session.outputBlocked=false
            old.forEach{$0()}
            XCTAssertTrue(r.fn.isEmpty,kind);XCTAssertEqual(starts,0,kind);XCTAssertEqual(spaces,0,kind)
            XCTAssertFalse(r.events.contains{$0.type == .keyDown && [49,36].contains(KeyboardEventObservation.code($0))},kind)
        }}
    }
    func testTouchpadTargetAwayAndBackAndOldDeadlineDoNotReviveGesture() {
        for desktop in [true,false] {
            let r=ConnectionRig(desktop:desktop)
            defer {r.close()};r.connect()
            let button=r.controller.touchpadButton
            deliverPress(button,1);let old=r.clock.jobs.filter{$0.interval == nil}.map(\.action)
            r.target = .init(pid:2,launch:2);Desk.control.coordinator.environmentChanged(at:0.05)
            r.target = .init(pid:1,launch:1);Desk.control.coordinator.environmentChanged(at:0.06)
            r.clock.now=0.1;deliverPress(button,0)
            XCTAssertTrue(r.fn.isEmpty);XCTAssertTrue(r.events.isEmpty)
            r.clock.now=1;deliverPress(button,1);old.forEach{$0()}
            r.clock.now=1.1;deliverPress(button,0);r.clock.advance(TriggerStage.doubleWindow)
            XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[49])
            XCTAssertTrue(r.fn.isEmpty)
        }
    }
    func testTouchpadLateReleaseStartsStopsAndKeepsAutoSendBudget() {
        for desktop in [true,false] {for autoSend in [true,false] {
            let config=ConfigFixture.value(#""parameters":{"touchpadHoldThreshold":0.5}"#)
            let r=ConnectionRig(desktop:desktop,configuration:config,autoSend:autoSend)
            defer {r.close()};r.connect()
            let button=r.controller.touchpadButton
            var starts=0,immediate=false
            r.runtime.onVoiceStarted={starts += 1;immediate=r.runtime.immediateVoiceFeedback}
            deliverPress(button,1);r.clock.now=0.5;deliverPress(button,0)
            XCTAssertEqual(r.fn,[true,false]);XCTAssertEqual(starts,1);XCTAssertTrue(immediate)
            r.clock.advance(0.019);XCTAssertEqual(r.fn,[true,false])
            XCTAssertTrue(r.events.isEmpty)
            r.clock.advance(0.002)
            XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),autoSend ? [36]:[])
        }}
    }
    func testTouchpadFailedStartAndBusyDoNotFallbackOrReportSuccess() {
        for fault in ["post","busy"] {
            let r=ConnectionRig()
            defer {r.close()};r.connect()
            if fault == "busy" {XCTAssertTrue(r.runtime.startVoice());r.runtime.stopVoice()}
            else {r.failFnDown=true}
            var starts=0,spaces=0
            r.runtime.onVoiceStarted={starts += 1};r.runtime.onTouchpadSpace={_ in spaces += 1}
            let button=r.controller.touchpadButton
            deliverPress(button,1);r.clock.now=0.3;deliverPress(button,0)
            XCTAssertEqual(starts,0);XCTAssertEqual(spaces,0)
            XCTAssertFalse(r.events.contains{$0.type == .keyDown && KeyboardEventObservation.code($0)==49})
        }
    }
    func testTouchpadPreparationReentryCannotReviveCancelledPermit() {
        for cancel in [false,true] {
            let r=ConnectionRig()
            defer {r.close()};r.connect()
            var fired=false,starts=0,preparing=false
            r.runtime.onVoiceStarted={starts += 1}
            // Real status observer reaches the real HID sender; only the external write reenters.
            Desk.control.coordinator.onStatusContext={_ in _=Desk.output.setLightbar(r:2,g:3,b:4)}
            r.hardware.onWrite={
                guard cancel,preparing,!fired else {return};fired=true
                _=Desk.control.coordinator.interrupt(at:r.clock.now)
            }
            deliverPress(r.controller.touchpadButton,1)
            r.clock.now=0.3
            let deadlines=r.clock.jobs.filter{$0.interval == nil}.map(\.action)
            preparing=true;deadlines.forEach{$0()}
            XCTAssertEqual(starts,cancel ? 0:1)
            XCTAssertEqual(r.fn,cancel ? []:[true])
            if cancel {XCTAssertTrue(fired)}
            Desk.control.coordinator.onStatusContext=nil
        }
    }
    func testTouchpadCancelledConnectionAndFastTapsCannotReplayOldActions() {
        let r=ConnectionRig()
        defer {r.close()};r.connect()
        let button=r.controller.touchpadButton
        deliverPress(button,1);let old=r.clock.jobs.map(\.action)
        r.hardware.remove?(1);r.hardware.match?(r.hardware.endpoint(2))
        old.forEach{$0()};deliverPress(button,0)
        XCTAssertTrue(r.fn.isEmpty);r.events=[]
        for i in 0..<30 {
            r.clock.now=Double(i)+1;deliverPress(button,1)
            old.forEach{$0()};r.clock.now += 0.1;deliverPress(button,0);r.clock.advance(TriggerStage.doubleWindow)
        }
        XCTAssertEqual(r.events.filter{$0.type == .keyDown && KeyboardEventObservation.code($0)==49}.count,30)
        XCTAssertTrue(r.fn.isEmpty)
    }
    func testTouchpadDoubleTapTogglesDictationAndTheNextPressOnlyEndsIt() {
        let r=ConnectionRig()
        defer {r.close()};r.connect()
        let button=r.controller.touchpadButton
        r.events=[];r.fn=[]
        deliverPress(button,1);r.clock.advance(0.05);deliverPress(button,0);r.clock.advance(0.1);deliverPress(button,1)
        XCTAssertEqual(r.fn,[true,false]);deliverPress(button,0)
        r.clock.advance(1);deliverPress(button,1);r.clock.advance(0.05);deliverPress(button,0);r.clock.advance(1)
        XCTAssertEqual(r.fn,[true,false,true,false]);XCTAssertTrue(r.events.filter{$0.type == .keyDown}.isEmpty)
        Desk.control.coordinator.toggleDictation()
        Desk.control.receiveSample(.init(buttons:[.cross]),cause:.input);Desk.control.receiveSample(.init(),cause:.input)
        XCTAssertEqual(r.fn.count,8);XCTAssertTrue(r.events.filter{$0.type == .leftMouseDown}.isEmpty,"the ending press is swallowed")
    }
    func testDictationHoldCanLiveOnAnyHoldableButton() {
        let r=ConnectionRig(configuration:ConfigFixture.value("\"base\":{\"square\":\"dictation\"}"))
        defer {r.close()};r.connect();r.events=[];r.fn=[]
        let square=r.controller.buttonX
        deliverPress(square,1);r.clock.advance(0.05)
        XCTAssertEqual(r.fn,[true,false,true],"same hold-to-talk key pattern as the voice button")
        deliverPress(square,0);r.clock.advance(1)
        XCTAssertEqual(r.fn,[true,false,true,false])
    }
    func testPressedAgainWhileTheLastWordsAreOnTheirWayStartsTheNextDictation() {
        let r=ConnectionRig(configuration:ConfigFixture.value("\"base\":{\"square\":\"dictation\"}"))
        defer {r.close()};r.connect();r.voice.tail={300};r.events=[];r.fn=[]
        let square=r.controller.buttonX
        deliverPress(square,1);r.clock.advance(0.05)
        deliverPress(square,0);r.clock.advance(0.1)
        XCTAssertEqual(r.fn,[true,false,true],"it waits for them")
        deliverPress(square,1);r.clock.advance(0.05)
        XCTAssertEqual(r.fn,[true,false,true,false,true,false,true])
        deliverPress(square,0);r.clock.advance(1)
        XCTAssertEqual(r.fn.count,8);XCTAssertEqual(r.fn.last,false)
    }
    func testTouchpadTapWaitsThenSendsOneVirtualSpace() {
        let r=ConnectionRig()
        defer {r.close()};r.connect()
        let button=r.controller.touchpadButton
        r.events=[];r.fn=[]
        deliverPress(button,1)
        XCTAssertTrue(r.fn.isEmpty,"touchpad down must not start dictation")
        r.clock.advance(0.1)
        deliverPress(button,0)
        XCTAssertTrue(r.events.isEmpty,"double-tap is bound by default (R12): a tap waits out its window")
        r.clock.advance(TriggerStage.doubleWindow)
        XCTAssertTrue(r.fn.isEmpty,"tap must never submit Fn")
        XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[49])
        XCTAssertEqual(r.events.filter{$0.type == .keyUp}.map(KeyboardEventObservation.code),[49])
        let old=r.clock.jobs.map(\.action);old.forEach{$0()}
        XCTAssertEqual(r.events.filter{$0.type == .keyDown}.map(KeyboardEventObservation.code),[49])
        XCTAssertTrue(r.fn.isEmpty)
    }
    func testTouchpadLongPressStartsAtDeadlineAndNeverSendsSpace() {
        let r=ConnectionRig()
        defer {r.close()};r.connect()
        let button=r.controller.touchpadButton
        r.events=[];r.fn=[]
        deliverPress(button,1)
        r.clock.advance(0.299)
        XCTAssertTrue(r.fn.isEmpty)
        r.clock.advance(0.001)
        XCTAssertEqual(r.fn,[true])
        r.clock.advance(0.2)
        XCTAssertEqual(r.fn,[true],"holding the touchpad must not synthesize more Fn events")
        deliverPress(button,0)
        XCTAssertEqual(r.fn,[true,false])
        r.clock.advance(0.2)
        XCTAssertEqual(r.fn,[true,false],"release must not replay the old double-Fn sequence")
        XCTAssertFalse(r.events.contains{$0.type == .keyDown && KeyboardEventObservation.code($0)==49})
    }
    func testVoiceFeedbackUsesProductionHIDWithoutChangingFnOrReturnBudget() {
        let r=ConnectionRig(); defer {r.close()}; r.connect()
        let playback=Desk.output.haptics
        var speech:UInt64=0
        r.runtime.onVoiceStarted={speech=playback.beginSpeech()}
        r.runtime.onVoiceStopped={playback.endSpeech(session:speech)}
        XCTAssertTrue(r.runtime.startVoice()); r.clock.advance(0.03)
        XCTAssertEqual(r.fn,[true,false,true])
        XCTAssertTrue(r.hardware.reports.contains{$0.1[11]==0x26})
        r.runtime.stopVoice(); r.clock.advance(0.031)
        XCTAssertEqual(r.fn,[true,false,true,false])
        XCTAssertFalse(r.events.contains{$0.type == .keyDown && $0.code==36})
        r.clock.advance(0.02)
        XCTAssertTrue(r.events.contains{$0.type == .keyDown && $0.code==36})
        r.clock.advance(1.08)
        XCTAssertTrue(r.hardware.reports.contains{$0.1[4]==255 && $0.1[3]==180},"speech-enter")
        XCTAssertTrue(r.hardware.reports.contains{$0.1[4]==210 && $0.1[3]==140},"speech-release")
        XCTAssertTrue(r.hardware.reports.contains{$0.1[4]==70 && $0.1[3]==90},"speech-estimated")
    }
    func testVoiceFeedbackWriteFailureCannotStartCaptureAfterSynchronousPause() {
        for failing in [false,true] {
            let r=ConnectionRig(); defer { r.close() }; r.connect()
            var starts=0, capturing=false
            r.runtime.onVoiceStarted={ _=Desk.output.setLightbar(r:1,g:2,b:3) }
            r.runtime.onVoiceCaptureStarted={ starts += 1; capturing=true }
            r.runtime.onSuspend={ r.suspended += 1; capturing=false }
            if failing { r.hardware.failure=HIDCode.error }
            XCTAssertEqual(r.runtime.startVoice(),!failing)
            XCTAssertEqual(starts,failing ? 0:1)
            XCTAssertEqual(capturing,!failing)
            if failing {
                XCTAssertTrue(r.hid.quarantined(1))
                XCTAssertFalse(r.runtime.accepting); XCTAssertFalse(r.voice.held)
                XCTAssertEqual(r.fn.last,false); XCTAssertEqual(r.clock.active,0)
                r.hardware.failure=HIDCode.success
                r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(2))
                XCTAssertTrue(r.runtime.startVoice()); XCTAssertEqual(starts,1)
                XCTAssertTrue(capturing)
            }
        }
    }
    func testDuplicateMatchesAmbiguityAndOldRemoval() {
        let r=ConnectionRig(); defer { r.close() }
        r.connect(); XCTAssertTrue(r.runtime.accepting)
        let count=r.hardware.reports.count, tasks=r.clock.active
        for _ in 0..<10 { r.hardware.match?(r.hardware.endpoint(1)) }
        XCTAssertEqual(r.hardware.reports.count,count); XCTAssertEqual(r.clock.active,tasks)
        r.hardware.match?(r.hardware.endpoint(2)); XCTAssertFalse(r.runtime.accepting)
        let warnings=r.notices.count
        r.hardware.match?(r.hardware.endpoint(2)); XCTAssertEqual(r.notices.count,warnings)
        r.hardware.remove?(1); XCTAssertTrue(r.runtime.accepting)
        r.hardware.remove?(1); XCTAssertTrue(r.runtime.accepting)
        XCTAssertEqual(r.hardware.reports.last?.0,2)
    }
    func testMissedRemovalNeverLeavesAPhantomSecondDevice() {
        let r=ConnectionRig(); defer { r.close() }
        r.connect(); XCTAssertTrue(r.runtime.accepting)
        // Re-enumeration: the old interface vanishes without a removal callback, a new one appears.
        r.hardware.missedRemovals=[1]
        r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(2))
        XCTAssertEqual(r.runtime.hidCount,1); XCTAssertNotEqual(r.runtime.connectionState,"ambiguous")
        XCTAssertTrue(r.runtime.accepting)
    }
    func testTenReconnectsCancelTasksAndOldCallbacksCannotOutput() {
        let r=ConnectionRig(); defer { r.close() }
        for cycle in 1...10 {
            r.connect(UInt64(cycle))
            XCTAssertTrue(r.runtime.accepting)
            var resurrected=0
            let engineCallback=r.runtime.guarded { resurrected += 1 }
            r.runtime.after(1) { _=Desk.output.setLightbar(r:255,g:0,b:0) }
            _=try? Desk.output.haptics.play(named:"speech-release")
            let old=r.clock.jobs.map(\.action)
            r.hardware.remove?(UInt64(cycle))
            XCTAssertFalse(r.runtime.accepting); XCTAssertEqual(r.clock.active,0)
            let count=r.hardware.reports.count
            r.connect(UInt64(cycle+100))
            let fresh=r.hardware.reports.count
            XCTAssertGreaterThan(fresh,count)
            for action in old { action() }; engineCallback()
            XCTAssertEqual(resurrected,0); XCTAssertEqual(r.hardware.reports.count,fresh)
            XCTAssertEqual(r.clock.active,1,"only one desktop timer")
            r.hardware.remove?(UInt64(cycle+100))
            XCTAssertEqual(r.clock.active,0)
        }
        XCTAssertEqual(r.hardware.starts,1)
        r.runtime.stop(); XCTAssertEqual(r.hardware.stops,1)
    }
    func testFirstReportAndRunningWriteFailuresQuarantineUntilPhysicalReinsert() {
        for first in [false,true] {
            let r=ConnectionRig(); defer { r.close() }
            if first { r.hardware.failure=HIDCode.error }
            r.connect()
            if !first { r.hardware.failure=HIDCode.error; _=Desk.output.setLightbar(r:1,g:2,b:3) }
            XCTAssertFalse(r.runtime.accepting); XCTAssertEqual(r.clock.active,0)
            let count=r.hardware.reports.count, warnings=r.notices.count
            r.hardware.failure=HIDCode.success
            for _ in 0..<10 {
                r.connect()
                _=Desk.output.setLightbar(r:9,g:9,b:9); _=try? Desk.output.haptics.play(named:"click")
            }
            r.clock.advance(60)
            XCTAssertEqual(r.hardware.reports.count,count); XCTAssertEqual(r.notices.count,warnings)
            r.hardware.remove?(1); r.hardware.match?(r.hardware.endpoint(1))
            XCTAssertTrue(r.runtime.accepting); XCTAssertEqual(r.hardware.reports.last?.1[4],0)
        }
    }
    func testDictationAndAutoSendClosuresCannotCrossReconnect() {
        for phase in 0..<4 {
            let r=ConnectionRig(); defer { r.close() }; r.connect()
            XCTAssertTrue(r.runtime.startVoice())
            if phase>=1 { r.clock.advance(0.03) }
            if phase>=2 { r.runtime.stopVoice() }
            if phase>=3 { r.clock.advance(0.031) }
            let old=r.clock.jobs.map(\.action)
            r.hardware.remove?(1)
            XCTAssertFalse(r.voice.down); XCTAssertEqual(r.fn.last,false)
            r.hardware.match?(r.hardware.endpoint(2)); XCTAssertTrue(r.runtime.accepting)
            let fn=r.fn.count, keys=r.events.count, reports=r.hardware.reports.count
            old.forEach { $0() }
            XCTAssertEqual(r.fn.count,fn); XCTAssertEqual(r.events.count,keys); XCTAssertEqual(r.hardware.reports.count,reports)
            XCTAssertTrue(r.runtime.startVoice())
        }
    }
    func testReleaseFailureDoesNotSkipOtherOwnedReleasesAndRetryIsBounded() {
        let r=ConnectionRig(); defer { r.close() }; r.connect()
        r.controller.buttonA.setValue(1) // Keep physical sampling consistent while advancing the clock.
        r.input(.init(buttons:[.cross])); XCTAssertTrue(Desk.control.pointer.leftHeld)
        XCTAssertTrue(r.runtime.startVoice()); r.clock.advance(0.03)
        r.failMouse=true; r.hardware.remove?(1)
        XCTAssertGreaterThan(r.mouseFaults,0); XCTAssertEqual(r.fn.last,false)
        XCTAssertTrue(Desk.control.pointer.leftHeld); XCTAssertFalse(r.runtime.accepting)
        r.hardware.match?(r.hardware.endpoint(2)); XCTAssertFalse(r.runtime.accepting)
        r.clock.advance(1); XCTAssertEqual(r.clock.active,0)
        let faults=r.mouseFaults; r.clock.advance(60); XCTAssertEqual(r.mouseFaults,faults)
        r.failMouse=false; r.reconnect()
        XCTAssertFalse(Desk.control.pointer.leftHeld); XCTAssertTrue(r.runtime.accepting)
    }
    func testFnAndCommandFailuresRetainOwnershipWithoutReplayingBusiness() {
        for voice in [false,true] {
            let r=ConnectionRig(); defer { r.close() }; r.connect()
            if voice { XCTAssertTrue(r.runtime.startVoice()); r.clock.advance(0.03); r.failFn=true }
            else {
                r.input(.init(buttons:[.r1])); r.clock.now += 0.3
                r.input(.init(buttons:[.r1]),cause:.tick)
                XCTAssertTrue(KeyboardEventObservation.commandHeld(r.events)); r.failKey=true
            }
            r.hardware.remove?(1); XCTAssertFalse(r.runtime.accepting)
            XCTAssertGreaterThan(voice ? r.fnFaults:r.keyFaults,0); XCTAssertGreaterThan(r.suspended,0)
            let boundary=r.events.count, fn=r.fn.count
            r.hardware.match?(r.hardware.endpoint(2)); r.clock.advance(2)
            XCTAssertFalse(r.runtime.startVoice())
            XCTAssertTrue(r.events.dropFirst(boundary).allSatisfy { !KeyboardEventObservation.isDown($0) })
            XCTAssertTrue(r.fn.dropFirst(fn).allSatisfy { !$0 }); XCTAssertEqual(r.clock.active,0)
            r.failFn=false; r.failKey=false; r.reconnect()
            XCTAssertTrue(r.runtime.accepting); XCTAssertFalse(r.voice.down)
            XCTAssertFalse(KeyboardEventObservation.commandHeld(r.events))
        }
    }
    /// B9: desktop control off at launch in the App is only off; R3+R2 still reaches it and turns it on.
    func testDesktopOffAtLaunchStillTurnsOnWithR3R2() {
        let r=ConnectionRig(); defer { r.close() }
        Desk.control.startOff(); r.connect()
        XCTAssertFalse(Desk.session.state.enabled); XCTAssertEqual(Desk.session.state.layer,.disabled)
        let before=r.events.count
        r.input(.init(buttons:[.cross])); r.input(.init())
        XCTAssertFalse(r.events.dropFirst(before).contains { $0.type == .leftMouseDown },"off: no click")
        r.input(.init(),cause:.r3(true)); r.clock.advance(0.05)
        r.input(.init(r2:0.6)); r.clock.advance(0.03); r.input(.init(r2:1)); r.clock.advance(0.1)
        r.input(.init()); r.input(.init(),cause:.r3(false)); r.clock.advance(0.3)
        XCTAssertTrue(Desk.session.state.enabled,"R3+R2 turns it on")
        r.input(.init(buttons:[.cross])); r.input(.init())
        XCTAssertTrue(r.events.dropFirst(before).contains { $0.type == .leftMouseDown },"on: cross clicks")
    }
    func testPersistentInsuranceAndRecoveryGateDoNotReplayHeldButtonsOrAxes() {
        for enabled in [false,true] { for sticks in [false,true] {
            let r=ConnectionRig(); defer { r.close() }
            Desk.session=DesktopSession(enabled:enabled,sticksEnabled:sticks)
            r.connect(); r.hardware.remove?(1)
            let pad=r.controller
            pad.buttonA.setValue(1); pad.leftThumbstick.setValueForXAxis(1,yAxis:0)
            r.hardware.match?(r.hardware.endpoint(2))
            XCTAssertEqual(Desk.session.state.enabled,enabled); XCTAssertEqual(Desk.session.state.sticksEnabled,sticks)
            let before=r.events.count
            r.input(.init(buttons:[.cross,.l1,.r1],l2:1,r2:1,leftX:1,rightY:1))
            XCTAssertFalse(r.events.dropFirst(before).contains { $0.type == .leftMouseDown })
            r.input(.init()); r.input(.init(buttons:[.cross]))
            if enabled { XCTAssertTrue(r.events.dropFirst(before).contains { $0.type == .leftMouseDown }) }
        }}
    }
}
