import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class OptionsCoordinatorTests:XCTestCase {
    func testTapHoldAndLateReleaseReachRealSenderExactlyOnce() {
        for hold in [0.1,0.4,0.8] {
            let f=OptionsCoordinatorFixture()
            f.receive(.init(buttons:[.options]),at:0)
            XCTAssertTrue(f.events.isEmpty)
            if hold == 0.4 {f.fire(0,at:hold)}
            f.receive(.init(),at:hold)
            f.fire(0,at:1)
            XCTAssertEqual(f.codes,hold < 0.4 ? [48,48]:[53,53])
            XCTAssertEqual(f.events.map(\.type),[.keyDown,.keyUp])
            XCTAssertTrue(f.events.allSatisfy{$0.flags == []})
            XCTAssertEqual(f.log.filter{$0.event == "action" && $0.executed}.map(\.action),[hold < 0.4 ? "tab":"escape"])
            f.coordinator.end(at:2)
        }
    }
    func testCancelledOldJobsCannotEmitCancelOrAdvanceNewPress() {
        for reinstall in [false,true] {
            let f=OptionsCoordinatorFixture()
            f.receive(.init(buttons:[.options]),at:0)
            f.app = .init(pid:2,launch:2);f.coordinator.environmentChanged(at:0.4)
            XCTAssertTrue(f.events.isEmpty)
            f.receive(.init(buttons:[.options]),at:0.5)
            XCTAssertTrue(f.events.isEmpty)
            f.receive(.init(),at:1)
            if reinstall {f.coordinator.end(at:1);f.coordinator.begin(.init(),at:1)}
            f.receive(.init(buttons:[.options]),at:2)
            XCTAssertEqual(f.jobs.count,2)
            f.fire(0,at:2.4)
            XCTAssertTrue(f.events.isEmpty)
            XCTAssertNotNil(f.coordinator.session.optionsPending)
            f.fire(1,at:2.4)
            XCTAssertEqual(f.codes,[53,53])
            f.coordinator.end(at:3)
        }
    }
    func testPhysicalResamplingAndEnvironmentCancellationWinAtDeadline() {
        for reason in ["l1","total","unreadable","target","nil-target","session"] {
            let f=OptionsCoordinatorFixture();f.receive(.init(buttons:[.options]),at:0)
            switch reason {
            case "l1":f.sample.buttons.insert(.l1)
            case "total":f.sample.actualR3=true;f.sample.r2=1
            case "unreadable":f.readable=false
            case "target":f.app = .init(pid:2,launch:2)
            case "nil-target":f.app=nil
            default:f.available=false
            }
            f.fire(0,at:0.4)
            XCTAssertTrue(f.events.isEmpty,reason)
            f.readable=true;f.available=true;f.app = .init(pid:3,launch:3)
            f.receive(.init(buttons:[.options]),at:1)
            f.receive(.init(),at:2)
            XCTAssertTrue(f.events.isEmpty,reason)
            f.receive(.init(buttons:[.options]),at:3)
            f.receive(.init(),at:3.1)
            XCTAssertEqual(f.codes,[48,48],reason)
            f.coordinator.end(at:4)
        }
    }
    func testEarlyWakeReschedulesAndFailureNeverLogsOrReplays() {
        let early=OptionsCoordinatorFixture();early.receive(.init(buttons:[.options]),at:0)
        early.fire(0,at:0.2);XCTAssertTrue(early.events.isEmpty);XCTAssertEqual(early.jobs.count,2)
        early.fire(1,at:0.4);early.fire(0,at:1);XCTAssertEqual(early.codes,[53,53])
        early.coordinator.end(at:2)
        for mode in ["create","post","dry"] {
            let f=OptionsCoordinatorFixture();f.receive(.init(buttons:[.options]),at:0)
            f.failCreate=mode == "create";f.failPost=mode == "post";f.coordinator.keyboard.dryRun=mode == "dry"
            f.fire(0,at:0.4)
            f.failCreate=false;f.failPost=false;f.coordinator.keyboard.dryRun=false
            f.receive(.init(),at:1);f.fire(0,at:2)
            if mode == "post" {
                XCTAssertTrue(f.events.allSatisfy {KeyboardEventObservation.code($0)==53 && $0.type == .keyUp && $0.flags == []})
            } else {XCTAssertTrue(f.events.isEmpty,mode)}
            XCTAssertFalse(f.log.contains{$0.event == "action" && $0.executed},mode)
            f.receive(.init(buttons:[.options]),at:3)
            f.receive(.init(),at:3.1)
            XCTAssertEqual(Array(f.codes.suffix(2)),[48,48],mode)
            f.coordinator.end(at:4)
        }
    }
    func testSynchronousObserverCancellationBeforeSubmissionDropsOnlyOldIntent() {
        let f=OptionsCoordinatorFixture();f.receive(.init(buttons:[.options]),at:0)
        var once=true
        f.coordinator.observe={_,_,_ in
            if once {once=false;f.app = .init(pid:2,launch:2);f.coordinator.environmentChanged(at:0.4)}
        }
        f.fire(0,at:0.4);XCTAssertTrue(f.events.isEmpty)
        f.coordinator.end(at:1)
    }
}

final class DesktopTests: XCTestCase {
    func testMenuCoordinatorRejectsTargetChangeAndReentrantCancellationBeforePost() {
        for configured in [false,true] { for fault in ["none","target","cancel"] {
            let config=configured ? ConfigFixture.value(#""macro":{"r1":"at"}"#):Configuration.builtIn
            let r=ConnectionRig(configuration:config);defer {r.close()};r.connect()
            r.input(.init(buttons:[.l1]))
            r.clock.now=0.1;r.input(.init(buttons:[.l1,.r1]))
            var fired=false
            r.keyFactory={code,down in
                if !fired {
                    fired=true
                    if fault == "target" {r.target = .init(pid:2,launch:2)}
                    if fault == "cancel" {_=Desk.control.coordinator.interrupt(at:r.clock.now)}
                }
                return true
            }
            r.clock.now=0.3;r.input(.init(buttons:[.l1,.r1]),cause:.tick)
            XCTAssertTrue(fired)
            let downs=r.events.filter{$0.type == .keyDown}
            XCTAssertEqual(downs.count,fault == "none" ? 1:0)
            if let e=downs.first {
                XCTAssertEqual(e.text,configured ? " @":" /")
            }
        }
    }}
    func testReconnectGateRequiresIndependentReleaseAndTriggerLowBeforeInput() {
        var gate=ConnectionInputGate(initial:.init(buttons:[.cross,.l1,.r1],l2:1,r2:1,leftX:1,rightY:1),r3:true)
        let held=DesktopInput.Snapshot(buttons:[.cross,.l1,.r1],l2:1,r2:1,leftX:1,rightY:1)
        let filtered=gate.filter(held,cause:.r3(true))
        XCTAssertTrue(filtered.0.buttons.isEmpty); XCTAssertEqual(filtered.0.l2,0); XCTAssertEqual(filtered.0.r2,0)
        XCTAssertEqual(filtered.1,.input)
        _=gate.filter(.init(buttons:[.l1,.r1],l2:0.1,r2:1),cause:.input)
        let independent=gate.filter(.init(buttons:[.cross,.l1,.r1],l2:0.6,r2:1),cause:.input)
        XCTAssertEqual(independent.0.buttons,[.cross]); XCTAssertEqual(independent.0.l2,0.6); XCTAssertEqual(independent.0.r2,0)
        _=gate.filter(.init(),cause:.r3(false))
        XCTAssertEqual(gate.filter(.init(),cause:.r3(true)).1,.r3(true))
    }
    func testCoordinatorConfirmOrCancelReleaseFailureNeverLogsSuccessOrPermitsNewDown() {
        enum Fault:Error {case injected}
        for cancel in [false,true] {
            var events:[SentEvent]=[],observed:[DesktopInput.Output]=[],fail=false,fired=0
            let c=Desk.coordinator(keyboard:Desk.keyboard(post:{e in
                events.append(e)
                if fail && KeyboardEventObservation.code(e)==55 && KeyboardEventObservation.isRelease(e) {fired += 1;throw Fault.injected}
            }),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
            c.observe={_,out,_ in observed += out}
            c.begin(.init(),at:0);c.receive(.init(buttons:[.r1]),cause:.input,at:0)
            c.receive(.init(buttons:[.r1]),cause:.tick,at:0.3);observed=[];fail=true
            // Circle and R1-up share a sample: cancellation must win.
            c.receive(.init(buttons:cancel ? [.circle]:[]),cause:.input,at:0.4)
            XCTAssertGreaterThan(fired,0)
            XCTAssertFalse(observed.contains(.switcher(.confirm)));XCTAssertFalse(observed.contains(.switcher(.cancel)))
            XCTAssertEqual(events.filter{KeyboardEventObservation.code($0)==53 && $0.type == .keyDown}.count,cancel ? 1:0)
            let boundary=events.count
            c.receive(.init(buttons:[.r1,.square,.cross,.l1]),cause:.input,at:1)
            c.receive(.init(buttons:[.r1,.square,.cross,.l1]),cause:.tick,at:2)
            XCTAssertFalse(c.prepareVoice(at:2.1))
            XCTAssertTrue(events.dropFirst(boundary).allSatisfy{KeyboardEventObservation.isRelease($0)})
            XCTAssertTrue(events.dropFirst(boundary).allSatisfy{$0.flags == []})
            fail=false;c.receive(.init(),cause:.input,at:3)
            c.receive(.init(),cause:.input,at:4)
            let recovered=events.count
            c.receive(.init(buttons:[.r1]),cause:.input,at:5)
            c.receive(.init(),cause:.input,at:5.1)
            XCTAssertEqual(events.dropFirst(recovered).map{$0.code},[48,48])
            c.end(at:6)
        }
    }

    func testFirstDelayedFnUpFailureSuppressesSecondDownAndRetainsCleanup() {
        enum Fault:Error {case injected}
        var events:[SentEvent]=[],fn:[Bool]=[],jobs:[()->Void]=[],fail=false,fired=0
        let c=Desk.coordinator(keyboard:Desk.keyboard(post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        let life=UsageInputLifecycle(schedule:{_,job in jobs.append(job)})
        let voice=DictationInput(coordinator:c,lifecycle:life,gap:10,sendDelay:20,postFn:{down in
            fn.append(down);if !down && fail {fired += 1;throw Fault.injected}
        })
        c.begin(.init(),at:0);XCTAssertTrue(voice.start(at:0.1));fail=true
        jobs.removeFirst()();XCTAssertGreaterThan(fired,0);XCTAssertTrue(jobs.isEmpty)
        XCTAssertEqual(fn.filter{$0}.count,1);XCTAssertFalse(voice.start(at:1))
        c.receive(.init(buttons:[.r1]),cause:.input,at:2)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:3)
        c.receive(.init(),cause:.input,at:4);XCTAssertTrue(events.isEmpty)
        fail=false;voice.shutdown();XCTAssertEqual(fn.last,false)
        c.receive(.init(buttons:[.r1]),cause:.input,at:5)
        c.receive(.init(),cause:.input,at:5.1)
        XCTAssertEqual(events.map{$0.code},[48,48])
        life.shutdown(release:{c.end(at:6);voice.shutdown()},drain:{})
    }
    func testReleaseFailureStillAllowsInsuranceWithoutAnyNewDown() {
        enum Fault:Error {case injected}
        var events:[SentEvent]=[],trace:[String]=[],fail=false
        let c=Desk.coordinator(keyboard:Desk.keyboard(post:{e in
            events.append(e)
            if KeyboardEventObservation.isRelease(e) {trace.append("release");if fail {throw Fault.injected}}
        }),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        c.observe={_,outputs,_ in if outputs.contains(where:{if case .state(let s)=$0 {return !s.enabled};return false}) {trace.append("off")} }
        c.begin(.init(),at:0);c.receive(.init(buttons:[.r1]),cause:.input,at:0)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:0.3);fail=true
        XCTAssertFalse(c.prepareVoice(at:0.4))
        let boundary=events.count;trace=[]
        c.receive(.init(buttons:[.r1,.cross,.l3],r2:1),cause:.r3(true),at:0.5)
        c.receive(.init(buttons:[.r1,.cross,.l3],r2:1),cause:.tick,at:0.6)
        XCTAssertFalse(c.session.state.enabled)
        XCTAssertTrue(trace.contains("off"));XCTAssertEqual(trace.first,"release")
        XCTAssertFalse(events.dropFirst(boundary).contains{KeyboardEventObservation.isDown($0)})
        fail=false;c.end(at:1)
    }
    func testFnPostingFailureRetainsReleaseAndBlocksR1AndLateDowns() {
        enum Fault:Error {case injected}
        for failDown in [false,true] {
            for delivered in [false,true] {
                var events:[SentEvent]=[],fn:[Bool]=[],jobs:[()->Void]=[]
                var injectDown=failDown,injectUp=false,failures=0
                let c=Desk.coordinator(keyboard:Desk.keyboard(post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
                let life=UsageInputLifecycle(schedule:{_,job in jobs.append(job)})
                let voice=DictationInput(coordinator:c,lifecycle:life,gap:10,sendDelay:20,postFn:{down in
                    if down {XCTAssertFalse(KeyboardEventObservation.commandHeld(events))}
                    if down ? injectDown:injectUp {
                        failures += 1;if delivered {fn.append(down)};throw Fault.injected
                    }
                    fn.append(down)
                })
                c.begin(.init(),at:0)
                if failDown {
                    injectUp=true
                    XCTAssertFalse(voice.start(at:0.1))
                } else {
                    XCTAssertTrue(voice.start(at:0.1));jobs.removeFirst()()
                    // Fail the genuine second Fn-down, not a copy of its algorithm.
                    injectDown=true;injectUp=true;jobs.removeFirst()()
                }
                XCTAssertGreaterThan(failures,0)
                let boundary=fn.count,keys=events.count
                XCTAssertFalse(voice.start(at:1))
                c.receive(.init(buttons:[.r1]),cause:.input,at:1)
                c.receive(.init(buttons:[.r1]),cause:.tick,at:2)
                c.receive(.init(),cause:.input,at:3)
                XCTAssertEqual(events.count,keys)
                voice.shutdown();XCTAssertTrue(fn.dropFirst(boundary).allSatisfy{!$0})
                injectDown=false;injectUp=false;voice.shutdown()
                XCTAssertEqual(fn.last,false)
                c.receive(.init(),cause:.input,at:4)
                c.receive(.init(buttons:[.r1]),cause:.input,at:5)
                c.receive(.init(),cause:.input,at:5.1)
                XCTAssertEqual(events.suffix(2).map{$0.code},[48,48])
                life.shutdown(release:{c.end(at:6);voice.shutdown()},drain:{})
                let end=fn.count;for job in jobs {job()};XCTAssertEqual(fn.count,end)
            }
        }
    }

    func testDelayedFnUpFailureCannotAutoSendOrOpenSwitcherUntilReleased() {
        enum Fault:Error {case injected}
        var events:[SentEvent]=[],fn:[Bool]=[],jobs:[()->Void]=[],failUp=false,failures=0
        let c=Desk.coordinator(keyboard:Desk.keyboard(post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        let life=UsageInputLifecycle(schedule:{_,job in jobs.append(job)})
        let voice=DictationInput(coordinator:c,lifecycle:life,gap:10,sendDelay:20,postFn:{down in
            fn.append(down);if !down && failUp {failures += 1;throw Fault.injected}
        })
        c.begin(.init(),at:0);XCTAssertTrue(voice.start(at:0.1))
        jobs.removeFirst()();jobs.removeFirst()();voice.stop(autoSend:true,at:0.2)
        failUp=true;jobs.removeFirst()();XCTAssertGreaterThan(failures,0);XCTAssertTrue(jobs.isEmpty)
        XCTAssertFalse(voice.start(at:1))
        c.receive(.init(buttons:[.r1]),cause:.input,at:2)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:3)
        c.receive(.init(),cause:.input,at:4);XCTAssertTrue(events.isEmpty)
        failUp=false;voice.shutdown();XCTAssertEqual(fn.last,false)
        c.receive(.init(buttons:[.r1]),cause:.input,at:5)
        c.receive(.init(),cause:.input,at:5.1)
        XCTAssertEqual(events.map{$0.code},[48,48])
        life.shutdown(release:{c.end(at:6);voice.shutdown()},drain:{})
    }
    func testRealCoordinatorTapLongSelectionAndNormalActivation() {
        var events:[SentEvent]=[];var target:InputCoordinator.Target? = .init(pid:1,launch:1)
        let c=Desk.coordinator(keyboard:Desk.keyboard(post:{events.append($0)}),target:{target},sessionAvailable:{true})
        c.begin(.init(),at:0)
        c.receive(.init(buttons:[.r1]),cause:.input,at:0)
        XCTAssertTrue(events.isEmpty)
        c.receive(.init(),cause:.input,at:0.25)
        XCTAssertEqual(events.count,2)
        events=[];c.receive(.init(buttons:[.r1]),cause:.input,at:1)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:1.3)
        c.receive(.init(buttons:[.r1,.right]),cause:.input,at:1.4)
        c.receive(.init(),cause:.input,at:1.5)
        XCTAssertEqual(events.map{$0.code},[55,48,48,48,48,55])
        let count=events.count;target = .init(pid:2,launch:2)
        c.environmentChanged(at:1.6);XCTAssertEqual(events.count,count)
        c.end(at:2)
    }

    func testCoordinatorAppSessionAnomaliesConsumeWithoutFallback() {
        for holding in [false,true] {
            for anomaly in 0..<4 {
                var events:[SentEvent]=[];var target:InputCoordinator.Target? = .init(pid:1,launch:1);var available=true
                let c=Desk.coordinator(keyboard:Desk.keyboard(post:{events.append($0)}),target:{target},sessionAvailable:{available})
                c.begin(.init(),at:0);c.receive(.init(buttons:[.r1]),cause:.input,at:0)
                if holding {c.receive(.init(buttons:[.r1]),cause:.tick,at:0.3)}
                switch anomaly {case 0:target=nil;case 1:target = .init(pid:1,launch:2);case 2:target = .init(pid:2,launch:1);default:available=false}
                c.environmentChanged(at:0.4)
                c.receive(.init(buttons:[.r1,.right]),cause:.tick,at:1)
                c.receive(.init(),cause:.input,at:2)
                if holding {XCTAssertEqual(events.last?.code,55);XCTAssertEqual(events.last?.type,.flagsChanged);XCTAssertEqual(events.last?.flags,[])}
                else {XCTAssertTrue(events.isEmpty)}
                available=true;target = .init(pid:3,launch:3)
                let count=events.count;c.receive(.init(),cause:.tick,at:3);XCTAssertEqual(events.count,count)
                c.end(at:4)
            }
        }
    }

    func testRealCoordinatorFailureBlocksBatchAndSuccessLogging() {
        enum Fault:Error {case injected}
        for dry in [false,true] {
            var events:[SentEvent]=[],observed:[DesktopInput.Output]=[];var fail=true
            let keyboard=Desk.keyboard(post:{e in events.append(e);if fail {throw Fault.injected}});keyboard.dryRun=dry
            let c=Desk.coordinator(keyboard:keyboard,target:{.init(pid:1,launch:1)},sessionAvailable:{true})
            c.observe={_,out,_ in observed += out};c.begin(.init(),at:0)
            c.receive(.init(buttons:[.l1,.r1,.square,.cross]),cause:.input,at:0)
            c.receive(.init(),cause:.input,at:0.1)
            XCTAssertFalse(observed.contains(.symbol(.slash)));XCTAssertFalse(observed.contains(.shortcut(.paste)))
            XCTAssertFalse(observed.contains(.shortcut(.copy)))
            if !dry {
                let count=events.count;c.receive(.init(buttons:[.r1]),cause:.input,at:1)
                c.receive(.init(buttons:[.r1]),cause:.tick,at:2)
                XCTAssertTrue(events.dropFirst(count).allSatisfy{KeyboardEventObservation.isRelease($0)})
                fail=false;c.receive(.init(buttons:[.r1]),cause:.tick,at:3)
                let downs=events.filter{KeyboardEventObservation.isDown($0)}.count
                c.receive(.init(),cause:.input,at:4)
                XCTAssertEqual(events.filter{KeyboardEventObservation.isDown($0)}.count,downs)
            }
            c.end(at:5)
        }
    }

    func testProductionDictationDelayedCallbacksShareRealKeyboardGuard() {
        var events:[SentEvent]=[],fn:[Bool]=[],jobs:[()->Void]=[]
        let c=Desk.coordinator(keyboard:Desk.keyboard(post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        let life=UsageInputLifecycle(schedule:{_,job in jobs.append(job)})
        let voice=DictationInput(coordinator:c,lifecycle:life,gap:10,sendDelay:20,postFn:{down in
            if down {XCTAssertFalse(KeyboardEventObservation.commandHeld(events),"Fn-down cannot overlap an unreleased Cmd")}
            fn.append(down)
        })
        c.begin(.init(),at:0);c.receive(.init(buttons:[.r1]),cause:.input,at:0)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:0.3)
        XCTAssertTrue(voice.start(at:0.4));XCTAssertEqual(fn,[true])
        XCTAssertEqual(events.last?.code,55)
        XCTAssertEqual(events.last?.type,.flagsChanged);XCTAssertEqual(events.last?.flags,[])
        let count=events.count
        c.receive(.init(),cause:.input,at:1);c.receive(.init(buttons:[.r1]),cause:.input,at:2)
        jobs.removeFirst()();jobs.removeFirst()()
        XCTAssertEqual(fn,[true,false,true]);XCTAssertEqual(events.count,count)
        voice.stop(autoSend:true,at:3)
        c.receive(.init(),cause:.input,at:3.1);c.receive(.init(buttons:[.r1]),cause:.input,at:3.2)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:4);XCTAssertEqual(events.count,count)
        jobs.removeFirst()();XCTAssertEqual(fn.last,false)
        c.receive(.init(),cause:.input,at:5);c.receive(.init(buttons:[.r1]),cause:.input,at:6)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:6.3)
        jobs.removeFirst()()
        XCTAssertEqual(events.suffix(3).map{$0.code},[55,36,36])
        XCTAssertEqual(events.suffix(2).map(\.flags),[[],[]])
        c.receive(.init(),cause:.input,at:7)
        XCTAssertTrue(voice.start(at:8))
        life.shutdown(release:{c.end(at:9);voice.shutdown()},drain:{})
        let after=fn.count;for job in jobs {job()};XCTAssertEqual(fn.count,after)
    }

    func testVoiceFailureAndAutoSendFailureNeverOverlapOrRetryBusiness() {
        enum Fault:Error {case injected}
        var events:[SentEvent]=[],fn:[Bool]=[],jobs:[()->Void]=[],fail=false,releaseFailures=0
        let c=Desk.coordinator(keyboard:Desk.keyboard(post:{e in events.append(e);if fail && KeyboardEventObservation.isRelease(e) {releaseFailures += 1;throw Fault.injected}}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        let life=UsageInputLifecycle(schedule:{_,job in jobs.append(job)})
        let voice=DictationInput(coordinator:c,lifecycle:life,gap:10,sendDelay:20,postFn:{fn.append($0)})
        c.begin(.init(),at:0);c.receive(.init(buttons:[.r1]),cause:.input,at:0)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:0.3);fail=true
        XCTAssertFalse(voice.start(at:0.4));XCTAssertTrue(fn.isEmpty);XCTAssertGreaterThan(releaseFailures,0)
        fail=false;c.receive(.init(),cause:.input,at:1)
        XCTAssertTrue(voice.start(at:2));voice.stop(autoSend:true,at:2.1)
        jobs.removeFirst()() // Invalidated first double-tap callback.
        jobs.removeFirst()() // Actual delayed Fn-up; schedules the auto-send callback.
        XCTAssertEqual(fn,[true,false]);XCTAssertEqual(jobs.count,1)
        c.receive(.init(),cause:.input,at:2.2)
        c.receive(.init(buttons:[.r1]),cause:.input,at:3)
        c.receive(.init(buttons:[.r1]),cause:.tick,at:3.3);fail=true
        let beforeFailures=releaseFailures
        jobs.removeFirst()()
        XCTAssertGreaterThan(releaseFailures,beforeFailures)
        XCTAssertFalse(events.contains{$0.type == .keyDown && $0.code==36})
        fail=false;c.receive(.init(),cause:.tick,at:4)
        XCTAssertFalse(events.contains{$0.type == .keyDown && $0.code==36})
        c.end(at:5);voice.shutdown()
    }
    func testTheVoiceKeyStaysDownUntilTheLastWordsHaveArrived() {
        var fn:[Bool]=[],waits:[Int]=[],jobs:[()->Void]=[]
        let life=UsageInputLifecycle(schedule:{wait,job in waits.append(wait);jobs.append(job)})
        let voice=DictationInput(coordinator:Desk.control.coordinator,lifecycle:life,gap:10,sendDelay:20,postFn:{fn.append($0)})
        XCTAssertTrue(voice.start(at:0));voice.stop(autoSend:false,at:1)
        XCTAssertEqual(waits.last,30);jobs.last?()
        voice.tail={300}
        XCTAssertTrue(voice.start(at:2));voice.stop(autoSend:false,at:3)
        XCTAssertEqual(waits.last,300);XCTAssertEqual(fn,[true,false,true]);XCTAssertTrue(voice.busy,"the microphone stays open")
        jobs.last?();XCTAssertEqual(fn,[true,false,true,false]);XCTAssertFalse(voice.busy)
        // Pressed again meanwhile: the key goes up at once and only once, and the next dictation starts.
        XCTAssertTrue(voice.start(at:4));voice.stop(autoSend:false,at:5)
        voice.releaseNow();voice.releaseNow();XCTAssertFalse(voice.busy)
        let late=jobs.count-1
        XCTAssertTrue(voice.start(at:5.1));jobs[late]()
        XCTAssertEqual(fn,[true,false,true,false,true,false,true]);XCTAssertTrue(voice.held)
        _=voice.shutdown()
    }
    func testUnboundVoicePlanDoesNotPostAKey() throws {
        var posts=0
        let output=VoiceKeyOutput(plan:{nil},post:{_,_ in posts += 1})
        XCTAssertThrowsError(try output.send(true))
        XCTAssertEqual(posts,0)
        var sends=0
        let voice=DictationInput(coordinator:Desk.control.coordinator,
            lifecycle:UsageInputLifecycle(schedule:{_,_ in}),gap:10,sendDelay:20,
            configured:{false},postFn:{_ in sends += 1})
        XCTAssertFalse(voice.start(at:0))
        XCTAssertEqual(sends,0)
        XCTAssertFalse(voice.held)
    }
    func testShutdownInvalidatesNewAndQueuedInputBeforeReleaseAndDraining() {
        var queued: [() -> Void] = []
        let lifecycle = UsageInputLifecycle(schedule: { _, callback in queued.append(callback) })
        var trace: [String] = []
        lifecycle.input { trace.append("Fn down") }
        lifecycle.after(milliseconds: 1) { trace.append("Fn down") }
        lifecycle.after(milliseconds: 2) { trace.append("Return") }
        lifecycle.shutdown(release: {
            XCTAssertFalse(lifecycle.accepting)
            trace.append("Fn up")
            lifecycle.input { trace.append("Fn down") }
        }, drain: { trace.append("drain pending") })
        lifecycle.input { trace.append("Fn down") }
        for callback in queued { callback() }
        lifecycle.shutdown(release: { trace.append("duplicate release") }, drain: { trace.append("duplicate drain") })
        XCTAssertEqual(trace, ["Fn down", "Fn up", "drain pending"])
    }

    private typealias Snapshot = DesktopInput.Snapshot
    private typealias Output = DesktopInput.Output

    func testUsageObservationDoesNotChangeRealSessionOutputs() {
        var plain = DesktopSession()
        var logged = DesktopSession()
        var tracker = UsageTracker()
        XCTAssertEqual(plain.begin(.init(), at: 0), logged.begin(.init(), at: 0))
        let sequence: [(Snapshot, DesktopInput.Cause, Double)] = [
            (.init(buttons: [.triangle, .circle]), .input, 0.1),
            (.init(buttons: [.triangle, .circle]), .tick, 0.6),
            (.init(buttons: [.l1]), .input, 1),
            (.init(buttons: [.l1]), .tick, 1.3),
            (.init(), .input, 1.5),
            (.init(r2: 1), .r3(true), 2),
            (.init(r2: 1), .tick, 2.1),
            (.init(), .r3(false), 2.2)
        ]
        for (snapshot, cause, time) in sequence {
            let expected = plain.receive(snapshot, cause: cause, at: time, generation: plain.generation)
            let actual = logged.receive(snapshot, cause: cause, at: time, generation: logged.generation)
            _ = tracker.observe(Set(snapshot.buttons.map { String(describing: $0) }), now: time, outputs: actual,
                                l2: snapshot.l2, r2: snapshot.r2)
            XCTAssertEqual(actual, expected)
        }
        XCTAssertEqual(plain.end(at: 3), logged.end(at: 3))
    }

    private func movement(_ events: [Output]) -> [Double] {
        events.flatMap { event -> [Double] in
            if case .move(let x, let y) = event { return [x, y] }
            if case .scroll(let x, let y) = event { return [Double(x), Double(y)] }
            return []
        }
    }

    func testRealMotionPathsShareMultiplierAndPreserveR3Suppression() {
        for (l2, r2, r3, factor): (Float, Float, Bool, Double) in [(0, 0, false, 1), (0.25, 1, false, 2), (0.25, 1, true, 0.8)] {
            var s = DesktopSession(cursorSpeed: 1000, scrollSpeed: 1000)
            _ = s.begin(Snapshot(), at: 0)
            let token = s.generation
            if r3 { _ = s.receive(Snapshot(), cause: .r3(true), at: 0, generation: token) }
            // Below right safety threshold so this test is about acceleration, not toggling.
            let input = Snapshot(l2: l2, r2: r2 * 0.8, leftX: 1, rightY: 1)
            let actualFactor = r3 ? factor : DesktopInput.speedMultiplier(l2: l2, r2: r2 * 0.8, r3Held: false)
            let events = s.receive(input, cause: .tick, at: 0.05, generation: token)
            let values = movement(events)
            XCTAssertEqual(values.count, 4)
            XCTAssertEqual(values[0], (50 * actualFactor).rounded(.towardZero))
            XCTAssertEqual(values[3], (50 * actualFactor).rounded(.towardZero))
        }
    }

    func testSafetyClearsFractionalMotionAndRequiresIndependentRecentering() {
        var s = DesktopSession(cursorSpeed: 10, scrollSpeed: 10)
        _ = s.begin(Snapshot(), at: 0)
        let token = s.generation
        var input = Snapshot(buttons: [.l3], leftX: 1, rightY: 1)
        XCTAssertTrue(movement(s.receive(input, cause: .tick, at: 0.04, generation: token)).isEmpty)
        input.l2 = 1
        XCTAssertTrue(movement(s.receive(input, cause: .tick, at: 0.05, generation: token)).isEmpty)
        for t in [0.1, 0.2, 0.3] {
            XCTAssertTrue(movement(s.receive(input, cause: .tick, at: t, generation: token)).isEmpty)
        }
        input.l2 = 0
        _ = s.receive(input, cause: .input, at: 0.4, generation: token)
        input.l2 = 1
        _ = s.receive(input, cause: .input, at: 0.5, generation: token)
        input.buttons = []
        input.l2 = 0
        for t in [0.6, 0.7] { XCTAssertTrue(movement(s.receive(input, cause: .tick, at: t, generation: token)).isEmpty) }
        input.leftX = 0
        _ = s.receive(input, cause: .tick, at: 0.8, generation: token)
        input.leftX = 1
        var after: [Output] = []
        for t in [0.85, 0.9, 0.95] { after += s.receive(input, cause: .tick, at: t, generation: token) }
        XCTAssertTrue(after.contains { if case .move = $0 { return true }; return false })
        XCTAssertFalse(after.contains { if case .scroll = $0 { return true }; return false })
    }

    func testLifecycleReleasesBeforeIgnoringOldGeneration() {
        var s = DesktopSession()
        _ = s.begin(Snapshot(), at: 0)
        let old = s.generation
        let down = Snapshot(buttons: [.cross, .circle])
        let pressed = s.receive(down, cause: .input, at: 0.1, generation: old)
        XCTAssertTrue(pressed.contains(.mouse(.left, true)))
        XCTAssertTrue(pressed.contains(.mouse(.right, true)))
        let end = s.end(at: 0.2)
        XCTAssertTrue(end.contains(.mouse(.left, false)))
        XCTAssertTrue(end.contains(.mouse(.right, false)))
        XCTAssertTrue(end.contains(.wall(.left, false)))
        XCTAssertTrue(end.contains(.wall(.right, false)))
        XCTAssertTrue(s.receive(down, cause: .input, at: 0.3, generation: old).isEmpty)
        _ = s.begin(down, at: 1)
        XCTAssertTrue(s.receive(down, cause: .tick, at: 2, generation: old).isEmpty)
        XCTAssertFalse(s.receive(down, cause: .tick, at: 3, generation: s.generation).contains(.mouse(.left, true)))
        _ = s.receive(Snapshot(), cause: .input, at: 4, generation: s.generation)
        XCTAssertTrue(s.receive(down, cause: .input, at: 5, generation: s.generation).contains(.mouse(.left, true)))
    }

    func testTotalOffReleasesAndFreshPressRequiredOnRecovery() {
        var s = DesktopSession()
        _ = s.begin(Snapshot(), at: 0)
        let token = s.generation
        var input = Snapshot(buttons: [.cross, .triangle], r2: 1, leftX: 1, rightY: 1)
        _ = s.receive(input, cause: .input, at: 0.1, generation: token)
        _ = s.receive(input, cause: .r3(true), at: 0.2, generation: token)
        let off = s.receive(input, cause: .tick, at: 0.3, generation: token)
        XCTAssertTrue(off.contains(.mouse(.left, false)))
        XCTAssertTrue(movement(off).isEmpty)
        _ = s.receive(input, cause: .r3(false), at: 0.4, generation: token)
        _ = s.receive(input, cause: .r3(true), at: 0.5, generation: token)
        let on = s.receive(input, cause: .tick, at: 0.6, generation: token)
        XCTAssertFalse(on.contains(.mouse(.left, true)))
        XCTAssertFalse(on.contains(.key(.backspace)))
        XCTAssertTrue(movement(on).isEmpty)
        input = Snapshot()
        _ = s.receive(input, cause: .input, at: 1, generation: token)
        input.buttons = [.cross, .triangle]
        let fresh = s.receive(input, cause: .input, at: 2, generation: token)
        XCTAssertTrue(fresh.contains(.mouse(.left, true)))
        XCTAssertTrue(fresh.contains(.key(.backspace)))
    }

    func testLeftSafetyDoesNotCancelUnrelatedDragOrDeleteAndWallsAreIndependent() {
        var s = DesktopSession()
        _ = s.begin(Snapshot(), at: 0)
        let token = s.generation
        var input = Snapshot(buttons: [.cross, .triangle, .l3])
        _ = s.receive(input, cause: .input, at: 0, generation: token)
        let right = s.receive(input, cause: .r3(true), at: 0.1, generation: token)
        XCTAssertTrue(right.contains(.wall(.right, true)))
        input.l2 = 1
        let off = s.receive(input, cause: .tick, at: 0.4, generation: token)
        XCTAssertFalse(off.contains(.mouse(.left, false)))
        XCTAssertTrue(off.contains(.key(.backspace)))
        input.buttons.remove(.l3)
        input.l2 = 0
        let clear = s.receive(input, cause: .input, at: 0.45, generation: token)
        XCTAssertTrue(clear.contains(.wall(.left, false)))
        XCTAssertFalse(clear.contains(.wall(.right, false)))
    }
}
final class ConfiguredDesktopTests: XCTestCase {
    func testDefaultAndExplicitShiftReturnPathsProduceIdenticalEventsAndActualSources() throws {
        let example=try Data(contentsOf:Repository.root.appendingPathComponent("config/ds-pad.example.json"))
        let configs=[Configuration.builtIn,ConfigFixture.resolve(#"{"schemaVersion":1}"#).configuration,
                     Configuration.resolve(data:example,arguments:[]).configuration,
                     ConfigFixture.value(#""base":{"square":"shift_return"}"#),
                     ConfigFixture.value(#""base":{"options":"shift_return"}"#),
                     ConfigFixture.value(#""base":{"square":"return"}"#)]
        for (index,config) in configs.enumerated() {
            var events:[SentEvent]=[],outputs:[DesktopInput.Output]=[],logs:[UsageEvent]=[]
            var tracker=UsageTracker()
            let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(configuration:config,post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
            c.observe={sample,out,now in
                outputs += out
                logs += tracker.observe(Set(sample.buttons.map(DesktopInput.Engine.slot)),now:now,outputs:out)
            }
            c.begin(.init(),at:0)
            let button:DesktopInput.Button=index==4 ? .options:.square
            c.receive(.init(buttons:[button]),cause:.input,at:0.1)
            // Keep the configured slot timing while observing the same key transaction.
            if index==4 {c.receive(.init(),cause:.input,at:0.3)}
            else {
                c.receive(.init(buttons:[button]),cause:.tick,at:0.3)
                c.receive(.init(buttons:[button]),cause:.tick,at:1)
                c.receive(.init(),cause:.input,at:1.1)
            }
            XCTAssertEqual(events.map(KeyboardEventObservation.code),[36,36],"config \(index)")
            XCTAssertEqual(events.map(\.type),[.keyDown,.keyUp])
            XCTAssertEqual(events.map(\.flags),[index==5 ? []:.shift,[]])
            if index==4 {XCTAssertTrue(logs.contains{$0.input == "options" && $0.action == "shift_return" && $0.executed})}
            if index==5 {XCTAssertTrue(outputs.contains(.configured("square",.return,nil)))}
            c.end(at:1.2)
        }
    }
    func testDirectExecutionUsesSameShiftReturnPlan() {
        let r=ConnectionRig();r.connect();defer {r.close()}
        Desk.control.execute([.key(.lineBreak)])
        let events=r.events.filter {$0.type == .keyDown || $0.type == .keyUp}
        XCTAssertEqual(events.map(KeyboardEventObservation.code),[36,36])
        XCTAssertEqual(events.map(\.flags),[.shift,[]])
    }
    func testOrdinaryR2MultiplierStillAppliesToBothCursorAndRightStickScroll() {
        for inverse in [false,true] {
            let config=ConfigFixture.value("\"parameters\":{\"cursorSpeed\":200,\"scrollSpeed\":200,\"invertScroll\":\(inverse)}")
            var s=DesktopSession(configuration:config);_=s.begin(.init(),at:0)
            let plain=s.receive(.init(leftX:1,rightY:1),cause:.tick,at:0.05,generation:s.generation)
            let fast=s.receive(.init(r2:1,leftX:1,rightY:1),cause:.tick,at:0.1,generation:s.generation)
            func amounts(_ events:[DesktopInput.Output])->(Double,Double) {
                var move=0.0,scroll=0.0
                for e in events {
                    if case .move(let x,_)=e {move += x}
                    if case .scroll(_,let y)=e {scroll += Double(y)}
                }
                return (move,scroll)
            }
            let a=amounts(plain),b=amounts(fast)
            XCTAssertEqual(b.0/a.0,2.5,accuracy:0.001)
            XCTAssertGreaterThan(abs(b.1),abs(a.1));XCTAssertEqual(a.1*Double(inverse ? -1:1),10)
        }
    }
    func testDefaultEquivalentLastOwnerFailureBlocksBusinessAndRetriesOnlyRelease() {
        enum Fault:Error {case injected}
        let oldPost=Desk.post,oldDry=Desk.dryRun
        defer {Desk.post={_ in};Desk.control.releaseMouseButtons();Desk.post=oldPost;Desk.dryRun=oldDry}
        Desk.dryRun=false
        for layered in [false,true] {
            for delivered in [false,true] {
                var mouse:[SentEvent.Kind]=[],keys:[SentEvent]=[],fail=false,hits=0
                Desk.post={e in
                    if e.type == .rightMouseUp && fail {hits += 1;if delivered {mouse.append(e.type)};throw Fault.injected}
                    mouse.append(e.type)
                }
                let config=ConfigFixture.value(#""base":{"cross":"mouse_right"}"#)
                let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(post:{keys.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
                c.begin(.init(),at:0)
                c.receive(.init(buttons:[.cross]),cause:.input,at:0.1)
                c.receive(.init(buttons:[.cross,.circle]),cause:.input,at:0.2)
                c.receive(.init(buttons:[.circle]),cause:.input,at:0.3)
                XCTAssertEqual(mouse,[.rightMouseDown]);fail=true
                if layered {
                    c.receive(.init(buttons:[.circle,.l1]),cause:.input,at:0.4)
                    c.receive(.init(buttons:[.circle,.l1]),cause:.tick,at:0.7)
                } else {c.receive(.init(),cause:.input,at:0.4)}
                XCTAssertGreaterThan(hits,0);XCTAssertTrue(Desk.control.pointer.rightHeld)
                c.receive(.init(buttons:[.square]),cause:.input,at:0.8)
                XCTAssertTrue(keys.isEmpty)
                fail=false;c.receive(.init(buttons:[.square]),cause:.tick,at:0.9)
                XCTAssertTrue(Desk.control.mouseReady);XCTAssertEqual(mouse.last,.rightMouseUp)
                XCTAssertTrue(keys.isEmpty)
                XCTAssertEqual(mouse.filter {$0 == .rightMouseDown}.count,1)
                c.receive(.init(),cause:.input,at:1)
                c.receive(.init(buttons:[.square]),cause:.input,at:1.1)
                XCTAssertEqual(keys.filter {$0.type == .keyDown}.map {KeyboardEventObservation.code($0)},[36])
                c.end(at:1.2)
            }
        }
    }
    func testSingleConfiguredOwnerReleaseSurvivesKeyboardBatchFailure() {
        enum Fault:Error {case injected}
        let oldPost=Desk.post,oldDry=Desk.dryRun
        defer {Desk.post={_ in};Desk.control.releaseMouseButtons();Desk.post=oldPost;Desk.dryRun=oldDry}
        Desk.dryRun=false
        var mouse:[SentEvent.Kind]=[]
        Desk.post={mouse.append($0.type)}
        let config=ConfigFixture.value(#""base":{"cross":"mouse_right","square":"tab"}"#)
        let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(post:{_ in throw Fault.injected}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        c.begin(.init(),at:0)
        c.receive(.init(buttons:[.cross]),cause:.input,at:0.1)
        XCTAssertEqual(mouse,[.rightMouseDown])
        c.receive(.init(buttons:[.cross,.square]),cause:.input,at:0.2)
        XCTAssertEqual(mouse,[.rightMouseDown,.rightMouseUp])
        XCTAssertTrue(Desk.control.mouseReady)
        c.receive(.init(buttons:[.cross,.square]),cause:.tick,at:0.3)
        XCTAssertEqual(mouse,[.rightMouseDown,.rightMouseUp])
        c.end(at:0.4)
    }
    func testFallbackDrivesDefaultMouseKeyboardAndMotion() {
        let c=ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"cross":"mouse_right","square":"tab"},"macros":{"copy":{"keyCodes":[12]}},"parameters":{"cursorSpeed":2500}}"#,["--scroll-speed","NaN"]).configuration
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        let out=e.handle(.init(buttons:[.cross,.square]),at:0.1)
        XCTAssertTrue(out.contains(.mouse(.left,true)));XCTAssertTrue(out.contains(.key(.lineBreak)))
        var events:[SentEvent]=[]
        let k=Desk.keyboard(configuration:c,post:{events.append($0)})
        XCTAssertEqual(k.send(.copy),.success);XCTAssertEqual(KeyboardEventObservation.code(events[1]),8)
        XCTAssertEqual(events[1].flags,.primary)
        var s=DesktopSession(configuration:c);_=s.begin(.init(),at:0)
        XCTAssertTrue(s.receive(.init(leftX:1),cause:.tick,at:0.05,generation:s.generation).contains(.move(80,0)))
    }
    func testConfiguredR1RetainsCapturedTargetGuardAndClickIsComplete() {
        for valid in [true,false] {
            var events:[SentEvent]=[],target:InputCoordinator.Target? = .init(pid:1,launch:1)
            let config=ConfigFixture.value(#""base":{"r1":"tab"}"#)
            let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(configuration:config,post:{events.append($0)}),target:{target},sessionAvailable:{true})
            c.begin(.init(),at:0);c.receive(.init(buttons:[.r1]),cause:.input,at:0.1)
            if !valid {target = .init(pid:2,launch:2)}
            c.receive(.init(),cause:.input,at:0.2)
            XCTAssertEqual(events.filter {$0.type == .keyDown}.count,valid ? 1:0)
            XCTAssertEqual(events.filter {$0.type == .keyUp}.count,valid ? 1:0)
            c.end(at:1)
        }
    }
    func testConfigurationSurvivesRealConnectionRemovalAndRearm() {
        let original=Desk.control.coordinator,oldHID=Desk.connection,oldPost=Desk.post,oldDry=Desk.dryRun
        Desk.control.shutdown();Desk.control.installed=false
        let config=ConfigFixture.value(#""base":{"cross":"mouse_right","circle":"mouse_right"}"#)
        let clock=ConnectionClock(),hardware=FakeHIDSystem()
        let pad=FakePad();pad.deliver={hardware.deliver(nil,$0)}
        var mouse:[SentEvent.Kind]=[]
        Desk.control.coordinator=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(configuration:config,post:{_ in}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        Desk.dryRun=false;Desk.post={mouse.append($0.type)}
        let life=UsageInputLifecycle(schedule:{delay,action in _=clock.scheduler.schedule(Double(delay)/1000,nil,action)})
        let voice=DictationInput(coordinator:Desk.control.coordinator,lifecycle:life,gap:10,sendDelay:20,postFn:{_ in})
        let hid=HIDConnection(system:hardware.system);Desk.connection=hid
        let runtime=Desk.runtime(hid:hid,scheduler:clock.scheduler,voice:voice,voiceButtonName:"menu",autoSend:true,desktop:true,onFeedback:{_ in},notice:{_ in})
        defer {runtime.stop();Desk.control.shutdown();Desk.control.coordinator=original;Desk.connection=oldHID;Desk.post=oldPost;Desk.dryRun=oldDry}
        runtime.start();hardware.match?(hardware.endpoint(1))
        pad.set(.init(),r3:false)
        pad.set(.init(buttons:[.cross,.circle]),r3:false)
        XCTAssertEqual(mouse.filter {$0 == .rightMouseDown}.count,1)
        XCTAssertTrue(runtime.startVoice())
        XCTAssertTrue(Desk.control.pointer.rightHeld)
        XCTAssertEqual(mouse.filter {$0 == .rightMouseUp}.count,0)
        hardware.remove?(1)
        XCTAssertEqual(mouse.filter {$0 == .rightMouseUp}.count,1)
        hardware.match?(hardware.endpoint(1))
        pad.set(.init(),r3:false)
        pad.set(.init(buttons:[.cross]),r3:false)
        XCTAssertEqual(mouse.filter {$0 == .rightMouseDown}.count,2)
        runtime.stop();XCTAssertTrue(Desk.control.mouseReady)
    }
    func testOrdinaryCmdTabAndConfiguredMacroReachRealSender() {
        let config=ConfigFixture.value(#""base":{"square":"cmd_tab"},"macro":{"cross":"copy"},"macros":{"copy":{"keyCodes":[12]}}"#)
        var events:[SentEvent]=[],observed:[DesktopInput.Output]=[]
        let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(configuration:config,post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        c.observe={_,out,_ in observed += out}
        c.begin(.init(),at:0)
        c.receive(.init(buttons:[.square]),cause:.input,at:0.1)
        XCTAssertEqual(events.filter {$0.type == .keyDown}.map {KeyboardEventObservation.code($0)},[48])
        c.receive(.init(),cause:.input,at:0.2)
        c.receive(.init(buttons:[.l1]),cause:.input,at:1)
        c.receive(.init(buttons:[.l1,.cross]),cause:.input,at:1.01)
        c.receive(.init(),cause:.input,at:1.02)
        XCTAssertEqual(events.filter {$0.type == .keyDown}.map {KeyboardEventObservation.code($0)},[48,12])
        XCTAssertTrue(observed.contains(.configured("cross",.copy,nil)))
        c.end(at:2)
    }
    func testEditedWindowSwitchMacroReplacesL1KeyPlan() {
        let config=ConfigFixture.value(#""base":{"square":"cmd_grave"},"macros":{"cmd_grave":{"keyCodes":[58,0]}}"#)
        var events:[SentEvent]=[]
        let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(configuration:config,post:{events.append($0)}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        c.begin(.init(),at:0)
        c.receive(.init(buttons:[.l1]),cause:.input,at:0.1)
        c.receive(.init(),cause:.input,at:0.2)
        c.receive(.init(buttons:[.square]),cause:.input,at:0.25)
        XCTAssertEqual(events.map {KeyboardEventObservation.code($0)},[58,0,0,58,58,0,0,58])
        XCTAssertEqual(events.map(\.flags),[.alt,.alt,.alt,[],.alt,.alt,.alt,[]])
        c.end(at:0.3)
    }
    func testConfiguredMouseEndAndFailedKeyboardBatchKeepRelease() {
        enum Fault:Error {case injected}
        let oldPost=Desk.post,oldDry=Desk.dryRun
        defer {Desk.post={_ in};Desk.control.releaseMouseButtons();Desk.post=oldPost;Desk.dryRun=oldDry}
        Desk.dryRun=false
        var mouse:[SentEvent.Kind]=[],fail=false,hits=0
        Desk.post={e in mouse.append(e.type);if fail && e.type == .rightMouseUp {hits += 1;throw Fault.injected}}
        let config=ConfigFixture.value(#""base":{"cross":"mouse_right","circle":"mouse_right","square":"tab"}"#)
        let c=Desk.coordinator(configuration:config,keyboard:Desk.keyboard(post:{_ in throw Fault.injected}),target:{.init(pid:1,launch:1)},sessionAvailable:{true})
        c.begin(.init(),at:0)
        c.receive(.init(buttons:[.cross]),cause:.input,at:0.1)
        c.receive(.init(buttons:[.cross,.circle]),cause:.input,at:0.2)
        XCTAssertEqual(mouse,[.rightMouseDown])
        fail=true
        c.receive(.init(buttons:[.cross,.circle,.square]),cause:.input,at:0.3)
        XCTAssertGreaterThan(hits,0);XCTAssertFalse(Desk.control.mouseReady)
        fail=false;c.end(at:0.4);Desk.control.releaseMouseButtons()
        XCTAssertTrue(Desk.control.mouseReady);XCTAssertEqual(mouse.last,.rightMouseUp)
        XCTAssertEqual(mouse.filter {$0 == .rightMouseDown}.count,1)
    }
    func testSessionUsesMotionAndTouchParametersAfterReconnect() {
        let config=ConfigFixture.value(#""parameters":{"cursorSpeed":100,"scrollSpeed":100,"invertScroll":true,"touchpadSensitivity":2,"touchpadDeadzone":0}"#)
        var s=DesktopSession(configuration:config)
        for t in [0.0,1.0] {
            _=s.begin(.init(),at:t)
            let out=s.receive(.init(leftX:1,rightY:1),cause:.tick,at:t+0.05,generation:s.generation)
            XCTAssertTrue(out.contains(.move(5,0)))
            XCTAssertTrue(out.contains(.scroll(0,-5)))
            _=s.receive(.init(),cause:.input,at:t+0.06,generation:s.generation)
            _=s.receiveTouch(.contacts([.init(id:1,x:100,y:100)]),at:t+0.07)
            XCTAssertEqual(s.receiveTouch(.contacts([.init(id:1,x:110,y:100)]),at:t+0.08),[.move(20,0)])
            _=s.end(at:t+0.1)
        }
    }
}

/// TSK-INPUT R3/R4: through the real coordinator.
final class AppHoldCoordinatorTests: XCTestCase {
    private func rig() -> (InputCoordinator, () -> [Int64], () -> Int) {
        var keys: [SentEvent] = [], summoned = 0
        let config = ConfigFixture.value(#""base":{"home":"tab"}"#)
        let c = Desk.coordinator(configuration: config, keyboard: Desk.keyboard(configuration: config, post: { keys.append($0) }),
                                         target: { .init(pid: 1, launch: 1) }, sessionAvailable: { true })
        c.showApp = { summoned += 1 }
        c.begin(.init(), at: 0)
        return (c, { keys.filter { KeyboardEventObservation.isDown($0) }.map { KeyboardEventObservation.code($0) } }, { summoned })
    }

    func testShortPSRunsItsMappingOnReleaseAndAHoldOnlySummons() {
        let (c, downs, summoned) = rig()
        c.receive(.init(buttons: [.home]), cause: .input, at: 0.1)
        XCTAssertEqual(downs(), [])
        c.receive(.init(), cause: .input, at: 0.3)
        XCTAssertEqual(downs(), [48]); XCTAssertEqual(summoned(), 0)
        c.receive(.init(buttons: [.home]), cause: .input, at: 1)
        c.receive(.init(buttons: [.home]), cause: .tick, at: 1.59)
        XCTAssertEqual(summoned(), 0)
        c.receive(.init(buttons: [.home]), cause: .tick, at: 1.6)
        XCTAssertEqual(summoned(), 1)
        c.receive(.init(), cause: .input, at: 1.7)
        XCTAssertEqual(downs(), [48]); XCTAssertEqual(summoned(), 1)
        c.end(at: 2)
    }

    func testLockedNeverSummons() {
        let (c, _, summoned) = rig()
        c.receive(.init(r2: 1), cause: .r3(true), at: 0.1)
        c.receive(.init(r2: 1), cause: .tick, at: 0.2)
        XCTAssertFalse(c.session.state.enabled)
        c.receive(.init(), cause: .r3(false), at: 0.3)
        c.receive(.init(buttons: [.home]), cause: .input, at: 1)
        c.receive(.init(buttons: [.home]), cause: .tick, at: 2)
        c.receive(.init(), cause: .input, at: 2.1)
        XCTAssertEqual(summoned(), 0)
        c.end(at: 3)
    }
}
