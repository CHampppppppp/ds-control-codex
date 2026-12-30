import XCTest
@testable import DSTesting
@testable import DSRuntime
import DSConfig
import DSProtocol
import PAL

final class ConfirmationInputTests: XCTestCase {
    func testSquareBackspaceRepeatsOnlyUntilRelease() {
        var config = Configuration.builtIn
        config.base["square"] = .backspace
        var rig = Rig(configuration: config)
        let held = DesktopInput.Snapshot(buttons: [.square])
        func count(_ events: [DesktopInput.Output]) -> Int {
            events.filter { if case .configured("square", .backspace, _) = $0 { return true }; return false }.count
        }
        XCTAssertEqual(count(rig.send(held, at: 1)), 1)
        XCTAssertEqual(count(rig.send(held, at: 1.3, cause: .tick)), 0)
        XCTAssertEqual(count(rig.send(held, at: 1.41, cause: .tick)), 1)
        XCTAssertEqual(count(rig.send(held, at: 1.42, cause: .tick)), 0)
        XCTAssertEqual(count(rig.send(held, at: 1.48, cause: .tick)), 0)
        XCTAssertEqual(count(rig.send(held, at: 1.51, cause: .tick)), 1)
        XCTAssertEqual(count(rig.send(.init(), at: 1.52)), 0)
        XCTAssertEqual(count(rig.send(.init(), at: 2, cause: .tick)), 0)
        XCTAssertEqual(count(rig.send(held, at: 2.1)), 1)
    }
    private struct Rig {
        var engine: DesktopInput.Engine
        var sample = DesktopInput.Snapshot()
        var out: [DesktopInput.Output] = []
        var time = 1.0
        init(configuration: Configuration = .builtIn) {
            engine = DesktopInput.Engine(configuration: configuration)
            _ = engine.handle(sample, cause: .install, at: 0)
        }
        @discardableResult mutating func send(_ input: DesktopInput.Snapshot, at now: Double,
                                             cause: DesktopInput.Cause = .input) -> [DesktopInput.Output] {
            sample=input; time=now
            let events=engine.handle(input,cause:cause,at:now); out += events; return events
        }
        mutating func depth(_ value: Float) {
            sample.r2=value; _=send(sample,at:time+0.01)
        }
        var tokens: [PressureInteraction.Token] {
            out.compactMap { if case .interaction(let demand)=$0 {return demand.token};return nil }
        }
        mutating func receipt(_ token: PressureInteraction.Token, success: Bool = true) {
            out += engine.wallReceipt(token,success:success)
        }
        mutating func approve() { if let token=tokens.last {receipt(token)};depth(0.5);depth(0.92) }
        var returns: Int {out.filter {if case .confirmReturn = $0 {return true};return false}.count}
        var ats: Int {out.filter {if case .symbol(.at)=$0 {return true};if case .configured(_,let a,_)=$0 {return a == .at};return false}.count}
        var armedNotices: Int {out.filter {$0 == .notice(L10n.t("app.desktopInput.confirmArmed.status"))}.count}
    }
    func testClockMatrixArmsWithoutLayerDeadlineOrIntermediateTick() {
        for milliseconds in [0,100,249,251,400] {
            for advanceLayer in [false,true] {
                for simultaneous in milliseconds == 0 ? [false,true]:[false] {
                    var r=Rig()
                    if !simultaneous {r.send(.init(buttons:[.l1]),at:1)}
                    if advanceLayer && milliseconds>250 {r.send(r.sample,at:1.2505,cause:.tick)}
                    r.send(.init(buttons:[.l1,.down]),at:1+Double(milliseconds)/1000)
                    let requested=r.tokens.count
                    r.approve();r.send(.init(),at:r.time+0.01)
                    print("clock-ms=\(milliseconds) tick=\(advanceLayer) simultaneous=\(simultaneous) requests=\(requested) returns=\(r.returns) ats=\(r.ats)")
                    XCTAssertEqual(requested,1);XCTAssertEqual(r.returns,1);XCTAssertEqual(r.ats,0)
                    XCTAssertFalse(r.out.contains(.key(.window)))
                }
            }
        }
    }
    func testLightTouchRecoversAfterArrowReleaseAtPhysicalLowBoundary() {
        for touch:Float in [0.2,0.3,0.4999] {
            var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
            r.depth(touch);r.sample.buttons.insert(.down);r.send(r.sample,at:1.32)
            XCTAssertTrue(r.tokens.isEmpty);XCTAssertEqual(r.armedNotices,0)
            r.sample.buttons.remove(.down);r.send(r.sample,at:1.33)
            r.depth(0.2);XCTAssertTrue(r.tokens.isEmpty)
            r.depth(0.1999)
            print("light=\(touch) requests-after-low=\(r.tokens.count)")
            XCTAssertEqual(r.tokens.count,1);r.approve();XCTAssertEqual(r.returns,1);XCTAssertEqual(r.ats,0)
        }
    }
    func testColdControlSeparatesPhysicalTouchFromLayerTiming() {
        for depth:Float in [0,0.1999,0.2,0.3,0.4999] {
            var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
            r.depth(depth);r.sample.buttons.insert(.down);r.send(r.sample,at:1.32)
            print("macro-control depth=\(depth) requests=\(r.tokens.count) layer=\(r.engine.state.layer)")
            XCTAssertEqual(r.tokens.count,depth<0.2 ? 1:0)
        }
    }
    func testOnlyRealActionsOccupyHistoryAcrossCommitRemovalAndOverflow() {
        for prior in ["cached","output","pendingZoom","outputZoom","removedAt","overflow","none"] {
            var r=Rig(configuration:prior == "none" ? ConfigFixture.value(#""macro":{"cross":"none"}"#):.builtIn)
            r.send(.init(buttons:[.l1]),at:1)
            switch prior {
            case "cached","output":r.send(.init(buttons:[.l1,.square]),at:1.01);r.send(.init(buttons:[.l1]),at:1.02)
            case "pendingZoom":r.send(.init(buttons:[.l1],rightY:1),at:1.01);r.send(.init(buttons:[.l1]),at:1.02)
            case "outputZoom":r.send(r.sample,at:1.3,cause:.tick);r.send(.init(buttons:[.l1],rightY:1),at:1.31);r.send(.init(buttons:[.l1]),at:1.32)
            case "removedAt":r.depth(0.6);r.depth(0)
            case "overflow":
                for i in 0..<18 {r.send(.init(buttons:[.l1,.square]),at:1+Double(i*2+1)/1000);r.send(.init(buttons:[.l1]),at:1+Double(i*2+2)/1000)}
            case "none":r.send(.init(buttons:[.l1,.cross]),at:1.01);r.send(.init(buttons:[.l1]),at:1.02)
            default:break
            }
            if prior == "output" || prior == "none" {r.send(r.sample,at:1.3,cause:.tick)}
            r.sample.buttons.insert(.down);r.send(r.sample,at:r.time+0.01)
            XCTAssertEqual(r.tokens.count,prior == "none" ? 1:0,prior)
            r.depth(0.6);r.depth(0);r.depth(0.7);r.send(.init(),at:r.time+0.01)
            XCTAssertEqual(r.ats,0,prior)
        }
    }
    func testEarlierAtCannotBeRetractedButArrowPreventsEveryLaterAt() {
        var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
        r.depth(0.6);XCTAssertEqual(r.ats,1);r.depth(0)
        r.sample.buttons.insert(.down);r.send(r.sample,at:r.time+0.01)
        for _ in 0..<4 {r.depth(0.7);r.depth(0)}
        r.send(.init(),at:r.time+0.01)
        XCTAssertEqual(r.ats,1);XCTAssertTrue(r.tokens.isEmpty);XCTAssertEqual(r.returns,0)
    }
    func testSameSampleOtherActionsKeepTheirOrdinaryMeaning() {
        for macro in [false,true] {
            for button:DesktopInput.Button in [.cross,.square,.options,.create] {
                var ordinary=Rig(),withArrow=Rig()
                for useArrow in [false,true] {
                    var r=useArrow ? withArrow:ordinary
                    r.send(.init(buttons:[.l1]),at:1)
                    if macro {r.send(r.sample,at:1.3,cause:.tick)}
                    r.send(.init(buttons:useArrow ? [.l1,.down,button]:[.l1,button]),at:macro ? 1.31:1.1)
                    r.send(.init(),at:macro ? 1.32:1.11)
                    if useArrow {withArrow=r}else{ordinary=r}
                }
                func actions(_ r:Rig)->[DesktopInput.Output] {r.out.filter {if case .shortcut=$0{return true};if case .configured=$0{return true};if case .symbol=$0{return true};return false}}
                XCTAssertFalse(actions(ordinary).isEmpty)
                XCTAssertEqual(actions(withArrow),actions(ordinary),"\(button), macro=\(macro)")
                XCTAssertTrue(withArrow.tokens.isEmpty)
            }
        }
        var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
        r.send(.init(buttons:[.l1,.down],rightY:1),at:1.31)
        XCTAssertTrue(r.tokens.isEmpty);XCTAssertTrue(r.out.contains(.shortcut(.zoomIn)))
    }
    func testSimultaneousDepthAndNearAdjacentSamplesNeverFallBack() {
        for depth:Float in [0,0.1999,0.2,0.4999,0.5,0.92,1] {
            for order in ["same","r2First","arrowFirst"] {
                var r=Rig();r.send(.init(buttons:[.l1]),at:1)
                if order == "r2First" {r.send(.init(buttons:[.l1],r2:depth),at:1.001)}
                if order == "arrowFirst" {r.send(.init(buttons:[.l1,.down]),at:1.001)}
                r.send(.init(buttons:[.l1,.down],r2:depth),at:1.001001)
                r.depth(0);r.depth(0.6);r.depth(0.95);r.send(.init(),at:r.time+0.01)
                XCTAssertEqual(r.ats,0,"\(depth) \(order)")
                XCTAssertLessThanOrEqual(r.returns,1)
                if depth>=0.5 && order != "arrowFirst" {XCTAssertTrue(r.tokens.isEmpty)}
            }
        }
    }
    func testWaitingCancellationNeverRevivesAndNewGestureStillWorks() {
        for reason in ["deep","square","l1Up","r3","voice","output","badDepth","badTime","external"] {
            var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
            r.send(.init(buttons:[.l1,.down],r2:0.3),at:1.31)
            XCTAssertTrue(r.engine.interacting,reason)
            var s=r.sample
            switch reason {
            case "deep":s.r2=0.5
            case "square":s.buttons.insert(.square)
            case "l1Up":s.buttons.remove(.l1)
            case "r3":r.send(s,at:1.32,cause:.r3(true))
            case "voice":r.engine.voiceBlocked=true
            case "output":r.engine.outputBlocked=true
            case "badDepth":s.r2 = .nan
            case "badTime":r.send(s,at:1.2)
            case "external":r.out += r.engine.cancelInteractions()
            default:break
            }
            r.send(s,at:1.33);r.engine.voiceBlocked=false;r.engine.outputBlocked=false
            if reason == "r3" {r.send(s,at:1.34,cause:.r3(false))}
            r.send(.init(buttons:reason == "l1Up" ? []:[.l1]),at:1.4);r.depth(0);r.depth(0.6);r.depth(0.95)
            XCTAssertTrue(r.tokens.isEmpty,reason);XCTAssertEqual(r.ats,0,reason);XCTAssertEqual(r.returns,0,reason)
            r.send(.init(),at:2);r.send(.init(buttons:[.l1]),at:2.01);r.send(.init(buttons:[.l1,.down]),at:2.02);r.approve()
            XCTAssertEqual(r.returns,1,reason)
        }
    }
    func testArrowMemorySurvivesRejectedAndBlockedFramesThenResetsOnPhysicalRelease() {
        for reason in ["voice","output","r3","recovery"] {
            var r=Rig();r.send(.init(buttons:[.l1]),at:1)
            if reason == "voice" {r.engine.voiceBlocked=true}
            if reason == "output" {r.engine.outputBlocked=true}
            var s=DesktopInput.Snapshot(buttons:[.l1,.down])
            if reason == "recovery" {s.recoveryReady=false}
            r.send(s,at:1.1,cause:reason == "r3" ? .r3(true):.input)
            r.engine.voiceBlocked=false;r.engine.outputBlocked=false
            r.send(.init(buttons:[.l1]),at:1.2,cause:reason == "r3" ? .r3(false):.input)
            for _ in 0..<3 {r.depth(0);r.depth(0.7)}
            r.send(.init(buttons:[.l1]),at:1.6,cause:.tick);r.send(.init(),at:1.7)
            XCTAssertEqual(r.ats,0,reason);XCTAssertEqual(r.returns,0,reason)
            r.send(.init(buttons:[.l1]),at:2);r.depth(0.6);r.send(.init(),at:r.time+0.01)
            XCTAssertEqual(r.ats,1,reason)
        }
    }
    func testPhysicalSampleCannotFakeReleaseOrColdTrigger() {
        var r=Rig();r.send(.init(buttons:[.l1]),at:1)
        r.send(.init(buttons:[.l1,.down],physicalR2:0.6),at:1.1)
        r.send(.init(buttons:[.l1],physicalButtons:[.l1,.down],physicalR2:0.6),at:1.2)
        r.depth(0);r.depth(0.7);r.send(.init(),at:1.4)
        XCTAssertTrue(r.tokens.isEmpty);XCTAssertEqual(r.ats,0)
        var preheld=Rig();preheld.send(.init(buttons:[.down]),at:1)
        preheld.send(.init(buttons:[.l1,.down]),at:1.1);preheld.send(preheld.sample,at:1.5,cause:.tick)
        XCTAssertTrue(preheld.tokens.isEmpty)
    }
    func testOldAndDuplicateReceiptsCannotCancelOrRearmCurrentInteraction() throws {
        for phase in ["waiting","armed","observed"] {
            var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
            r.send(.init(buttons:[.l1,.down]),at:1.31);let old=try XCTUnwrap(r.tokens.last)
            r.out += r.engine.cancelInteractions();r.send(.init(),at:2)
            r.send(.init(buttons:[.l1]),at:2.01);r.send(r.sample,at:2.3,cause:.tick)
            r.send(.init(buttons:[.l1,.down]),at:2.31);let current=try XCTUnwrap(r.tokens.last)
            XCTAssertNotEqual(current,old)
            if phase != "waiting" {r.receipt(current)}
            if phase == "observed" {r.depth(0.5)}
            r.receipt(old);r.receipt(old,success:false);XCTAssertTrue(r.engine.owns(current))
            if phase == "waiting" {r.receipt(current)}
            r.receipt(current);r.receipt(current,success:false)
            XCTAssertTrue(r.engine.owns(current));XCTAssertEqual(r.armedNotices,1)
            if phase != "observed" {r.depth(0.5)}
            r.depth(0.92);XCTAssertEqual(r.returns,1)
        }
    }
    func testLateSuccessAfterPreReceiptTouchCannotApprove() throws {
        var r=Rig();r.send(.init(buttons:[.l1]),at:1);r.send(r.sample,at:1.3,cause:.tick)
        r.send(.init(buttons:[.l1,.down]),at:1.31);let token=try XCTUnwrap(r.tokens.last)
        r.depth(0.2);r.receipt(token);r.depth(0.5);r.depth(0.92)
        XCTAssertEqual(r.armedNotices,0);XCTAssertEqual(r.returns,0);XCTAssertEqual(r.ats,0)
    }
    func testHundredFastGesturesDoNotContaminateFollowingOrdinaryAt() {
        var r=Rig()
        for i in 0..<100 {
            let t=Double(i)+1
            r.send(.init(),at:t);r.send(.init(buttons:[.l1]),at:t+0.001)
            r.send(.init(buttons:[.l1,.down],r2:i%3 == 1 ? 0.3:0),at:t+0.002)
            if i%3 == 1 {r.depth(0)}
            if i%3 == 2 {r.out += r.engine.cancelInteractions()}else{r.approve()}
            r.depth(0);r.depth(0.6);r.depth(0.92)
            XCTAssertEqual(r.ats,0)
        }
        XCTAssertEqual(r.returns,67)
        r.send(.init(),at:102);r.send(.init(buttons:[.l1]),at:102.01);r.depth(0.6);r.send(.init(),at:102.03)
        XCTAssertEqual(r.ats,1)
    }
}

final class OptionsInputTests: XCTestCase {
    func testRecordedOptionsUsesPressIdentityAndFiresOnce() throws {
        let config=ConfigFixture.value(#""base":{"options":"custom_key","optionsHold":"custom_key"},"recordedKeys":{"base":{"options":{"keyCode":48,"modifiers":[]},"optionsHold":{"keyCode":53,"modifiers":[]}}}"#)
        var e=DesktopInput.Engine(configuration:config)
        _=e.handle(.init(),cause:.install,at:0)
        _=e.handle(.init(buttons:[.options]),at:0.1)
        let shortID=try XCTUnwrap(e.optionsPending).id
        let short=e.handle(.init(),at:0.2)
        XCTAssertTrue(short.contains {if case .optionsAction(let id,let action) = $0 {return id == shortID && config.macros[action.rawValue]?.code == 48};return false})
        _=e.handle(.init(buttons:[.options]),at:1)
        let longID=try XCTUnwrap(e.optionsPending).id
        let long=e.handle(.init(buttons:[.options]),cause:.optionsDeadline(longID),at:1.5)
        XCTAssertTrue(long.contains {if case .optionsAction(let id,let action) = $0 {return id == longID && config.macros[action.rawValue]?.code == 53};return false})
        XCTAssertFalse(e.handle(.init(buttons:[.options]),cause:.tick,at:1.6).contains {if case .optionsAction = $0 {return true};return false})
    }
    private func actions(_ out:[DesktopInput.Output])->[Configuration.Action] {
        out.compactMap {if case .optionsAction(_,let action)=$0 {return action};return nil}
    }
    func testCancellationMatrixAndReleaseBarrier() throws {
        for reason in ["l1","switcher","voice","output","insurance","total","cancel","install"] {
            var e=DesktopInput.Engine()
            _=e.handle(.init(),cause:.install,at:0)
            _=e.handle(.init(buttons:[.options]),at:0)
            let old=try XCTUnwrap(e.optionsPending).id
            var sample=DesktopInput.Snapshot(buttons:[.options])
            var cause=DesktopInput.Cause.input
            switch reason {
            case "l1":sample.buttons.insert(.l1)
            case "switcher":sample.buttons.insert(.r1)
            case "voice":e.voiceBlocked=true
            case "output":e.outputBlocked=true
            case "insurance":
                _=e.handle(.init(buttons:[.options,.l3]),at:0.1)
                sample.buttons.insert(.l3);sample.l2=1
            case "total":_=e.handle(sample,cause:.r3(true),at:0.1);sample.r2=1;cause = .tick
            case "cancel":cause = .cancel
            case "install":cause = .install
            default:break
            }
            XCTAssertTrue(actions(e.handle(sample,cause:cause,at:0.4)).isEmpty,reason)
            XCTAssertNil(e.optionsPending,reason)
            XCTAssertTrue(actions(e.handle(.init(buttons:[.options]),cause:.optionsDeadline(old),at:1)).isEmpty,reason)
            e.voiceBlocked=false;e.outputBlocked=false
            if reason == "cancel" || reason == "total" {
                e=DesktopInput.Engine();_=e.handle(.init(buttons:[.options]),cause:.install,at:1)
            }
            XCTAssertTrue(actions(e.handle(.init(buttons:[.options]),at:2)).isEmpty,reason)
            XCTAssertTrue(actions(e.handle(.init(),at:3)).isEmpty,reason)
            _=e.handle(.init(buttons:[.options]),at:4)
            XCTAssertEqual(actions(e.handle(.init(),at:4.1)),[.tab],reason)
        }
    }
    func testDeadlineDoesNotAdvanceRepeatsLayersOrTotalLockAndDoesNotEatEdges() throws {
        var e=DesktopInput.Engine()
        _=e.handle(.init(),cause:.install,at:0)
        _=e.handle(.init(buttons:[.options,.triangle,.up]),cause:.tick,at:0)
        let id=try XCTUnwrap(e.optionsPending).id
        let wake=e.handle(.init(buttons:[.options,.triangle,.up]),cause:.optionsDeadline(id),at:0.4)
        XCTAssertEqual(actions(wake),[.escape])
        XCTAssertFalse(wake.contains(.key(.backspace)));XCTAssertFalse(wake.contains(.key(.up)))
        XCTAssertTrue(e.handle(.init(buttons:[.options,.triangle,.up]),cause:.tick,at:0.41).contains(.key(.backspace)))
        for kind in ["l1","r1","total"] {
            var engine=DesktopInput.Engine();_=engine.handle(.init(),cause:.install,at:0)
            _=engine.handle(.init(buttons:[.options]),at:0)
            let token=try XCTUnwrap(engine.optionsPending).id
            var sample=DesktopInput.Snapshot(buttons:[.options])
            if kind == "total" {_=engine.handle(sample,cause:.r3(true),at:0.1);sample.r2=1;sample.actualR3=true}
            else {sample.buttons.insert(kind == "l1" ? .l1:.r1)}
            let out=engine.handle(sample,cause:.optionsDeadline(token),at:1)
            XCTAssertTrue(actions(out).isEmpty,kind)
            XCTAssertFalse(out.contains{if case .layer = $0 {return true};if case .switcher = $0 {return true};return false},kind)
            XCTAssertEqual(engine.state.layer,.base);XCTAssertTrue(engine.state.enabled)
            let next=engine.handle(sample,cause:kind == "total" ? .tick:.input,at:1.1)
            if kind == "total" {XCTAssertFalse(engine.state.enabled)}
            else if kind == "l1" {
                XCTAssertTrue(engine.l1Pending)
                _=engine.handle(sample,cause:.tick,at:1.4);XCTAssertEqual(engine.state.layer,.macro)
            } else {XCTAssertTrue(engine.switching);XCTAssertTrue(actions(next).isEmpty)}
        }
    }
    func testL1FirstOrSimultaneousKeepsSaveAndExistingCreate() {
        for simultaneous in [false,true] {
            var e=DesktopInput.Engine();_=e.handle(.init(),cause:.install,at:0)
            if !simultaneous {_=e.handle(.init(buttons:[.l1]),at:0)}
            _=e.handle(.init(buttons:[.l1,.options]),at:0.1)
            let commit=e.handle(.init(buttons:[.l1,.options]),cause:.tick,at:0.4)
            XCTAssertTrue(commit.contains(.shortcut(.save)))
            XCTAssertTrue(actions(commit).isEmpty);XCTAssertNil(e.optionsPending)
        }
        var e=DesktopInput.Engine();_=e.handle(.init(),cause:.install,at:0)
        XCTAssertTrue(e.handle(.init(buttons:[.create]),at:0).contains(.key(.backTab)))
    }
}

final class DesktopInputTests: XCTestCase {
    func testDeepL2OnlySlowsAndNeverLeavesTheBaseLayer() {
        var engine = DesktopInput.Engine()
        _ = engine.handle(.init(), cause: .install, at: 0)
        for depth: Float in [0.3, 0.6, 1] {
            let moved = engine.handle(.init(l2: depth, leftX: 1), at: Double(depth))
            XCTAssertEqual(engine.state.layer, .base)
            XCTAssertTrue(engine.cursorAllowed)
            XCTAssertFalse(moved.contains { if case .layer = $0 { return true }; return false })
        }
        XCTAssertTrue(engine.handle(.init(buttons: [.cross], l2: 1), at: 2).contains(.mouse(.left, true)))
        XCTAssertTrue(engine.handle(.init(l2: 1), at: 3).contains(.mouse(.left, false)))
        let arrow = engine.handle(.init(buttons: [.down], l2: 1), cause: .tick, at: 4)
        XCTAssertTrue(arrow.contains(.key(.down)), "\(arrow)")
    }
    private typealias Input = DesktopInput.DeleteRepeater.Input
    private typealias Step = (time: Double, input: Input, emits: Bool)

    private func check(_ steps: [Step], file: StaticString = #filePath, line: UInt = #line) {
        var repeater = DesktopInput.DeleteRepeater()
        for (index, step) in steps.enumerated() {
            XCTAssertEqual(repeater.handle(step.input, at: step.time), step.emits,
                           "step \(index), time \(step.time)", file: file, line: line)
        }
    }

    func testShortPressAndRepeatedCallbacksEmitOnlyOnce() {
        check([
            (0, .activate(pressed: false), false),
            (0, .button(pressed: true), true),
            (0, .button(pressed: true), false),
            (0, .tick(pressed: true), false),
            (0.001, .button(pressed: false), false),
            (0.008, .tick(pressed: false), false),
            (1, .tick(pressed: false), false),
            (2, .button(pressed: true), true),
            (2.001, .button(pressed: false), false),
            (3, .tick(pressed: false), false)
        ])
    }

    func testTickCanObservePressWithoutDuplicatingLaterCallback() {
        check([
            (0, .activate(pressed: false), false),
            (0, .tick(pressed: true), true),
            (0, .button(pressed: true), false),
            (0.4, .tick(pressed: true), true)
        ])
    }

    func testRepeatStartsAtDelayAndUsesFiftyMillisecondIntervals() {
        check([
            (0, .activate(pressed: false), false),
            (0, .button(pressed: true), true),
            (0.399999, .tick(pressed: true), false),
            (0.4, .button(pressed: true), false),
            (0.4, .tick(pressed: true), true),
            (0.4, .tick(pressed: true), false),
            (0.449999, .tick(pressed: true), false),
            (0.45, .button(pressed: true), false),
            (0.45, .tick(pressed: true), true),
            (0.499999, .tick(pressed: true), false),
            (0.5, .tick(pressed: true), true),
            (0.500001, .tick(pressed: true), false)
        ])
    }

    func testStallDoesNotCatchUpMissedDeletes() {
        check([
            (0, .activate(pressed: false), false),
            (0, .button(pressed: true), true),
            (0.8, .button(pressed: true), false),
            (0.8, .tick(pressed: true), true),
            (0.8, .tick(pressed: true), false),
            (1.2, .tick(pressed: true), true),
            (1.2, .tick(pressed: true), false),
            (1.208, .tick(pressed: true), false),
            (1.249999, .tick(pressed: true), false),
            (1.25, .tick(pressed: true), true)
        ])
    }

    func testReleaseCancelsWaitingAndRepeatingWithoutAnotherDelete() {
        for releaseTime in [0.1, 0.4, 0.45] {
            var steps: [Step] = [
                (0, .activate(pressed: false), false),
                (0, .button(pressed: true), true)
            ]
            if releaseTime > 0.4 { steps.append((0.4, .tick(pressed: true), true)) }
            steps += [
                (releaseTime, .button(pressed: false), false),
                (releaseTime, .tick(pressed: false), false),
                (2, .tick(pressed: false), false),
                (3, .button(pressed: true), true),
                (3.399999, .tick(pressed: true), false),
                (3.4, .tick(pressed: true), true)
            ]
            check(steps)
        }
    }

    func testSampledReleaseAlsoAllowsAFreshPress() {
        check([
            (0, .activate(pressed: false), false),
            (0, .button(pressed: true), true),
            (0.4, .tick(pressed: false), false),
            (1, .button(pressed: true), true),
            (1.399999, .tick(pressed: true), false),
            (1.4, .tick(pressed: true), true)
        ])
    }

    func testInactiveInputsCannotEmitOrPreArmRecovery() {
        check([
            (0, .button(pressed: true), false),
            (0, .tick(pressed: false), false),
            (1, .tick(pressed: true), false),
            (2, .suspend, false),
            (3, .button(pressed: false), false),
            (4, .button(pressed: true), false),
            (5, .activate(pressed: true), false),
            (6, .button(pressed: true), false),
            (7, .tick(pressed: true), false),
            (8, .button(pressed: false), false),
            (9, .button(pressed: true), true)
        ])
    }

    func testRecoveryRequiresReleaseAfterActivation() {
        // 停用与断连共用取消/激活接口；真实生命周期接线另作静态审查。
        for cancelTime in [0.1, 0.45] {
            for releasedWhileInactive in [false, true] {
                var steps: [Step] = [
                    (0, .activate(pressed: false), false),
                    (0, .button(pressed: true), true)
                ]
                if cancelTime > 0.4 { steps.append((0.4, .tick(pressed: true), true)) }
                steps += [(cancelTime, .suspend, false), (0.5, .suspend, false)]
                if releasedWhileInactive {
                    steps += [(1, .button(pressed: false), false), (2, .button(pressed: true), false)]
                }
                steps += [
                    (3, .tick(pressed: true), false),
                    (4, .activate(pressed: true), false),
                    (4, .button(pressed: true), false),
                    (4.4, .tick(pressed: true), false),
                    (5, .tick(pressed: true), false),
                    (6, .tick(pressed: false), false),
                    (7, .button(pressed: true), true),
                    (7.399999, .tick(pressed: true), false),
                    (7.4, .tick(pressed: true), true)
                ]
                check(steps)
            }
        }
    }

    func testActivationSnapshotDoesNotInheritOldPress() {
        for initiallyPressed in [false, true] {
            check([
                (0, .activate(pressed: initiallyPressed), false),
                (1, .tick(pressed: initiallyPressed), false),
                (2, .button(pressed: false), false),
                (3, .button(pressed: true), true),
                (3.4, .tick(pressed: true), true),
                (4, .suspend, false),
                (5, .activate(pressed: false), false),
                (5, .tick(pressed: false), false),
                (6, .button(pressed: true), true),
                (6.399999, .tick(pressed: true), false),
                (6.4, .tick(pressed: true), true)
            ])
        }
        check([
            (0, .activate(pressed: false), false),
            (0, .button(pressed: true), true),
            (1, .activate(pressed: true), false),
            (2, .tick(pressed: true), false),
            (3, .button(pressed: false), false),
            (4, .button(pressed: true), true)
        ])
    }

    func testSuspendStopsAllLaterSamples() {
        check([
            (0, .activate(pressed: false), false),
            (0, .button(pressed: true), true),
            (0.4, .tick(pressed: true), true),
            (0.45, .suspend, false),
            (1, .tick(pressed: true), false),
            (2, .button(pressed: true), false),
            (3, .tick(pressed: false), false),
            (4, .button(pressed: true), false)
        ])
    }

    func testSpeedMultiplierMatchesExistingTriggerRules() {
        let cases: [(Float, Float, Bool, Double)] = [
            (0, 0, false, 1), (1, 0, false, 0.2),
            (0, 1, false, 2.5), (1, 1, false, 0.5),
            (0.5, 0.5, false, 1.05), (0.25, 0.75, false, 1.7),
            (0, 1, true, 1), (1, 1, true, 0.2),
            (0.5, 0.5, true, 0.6)
        ]
        for (l2, r2, r3, expected) in cases {
            XCTAssertEqual(DesktopInput.speedMultiplier(l2: l2, r2: r2, r3Held: r3),
                           expected, accuracy: 1e-6, "l2=\(l2) r2=\(r2) r3=\(r3)")
        }
    }

    func testTriggerTravelRemainsContinuousAndR3OnlySuppressesR2() {
        let travel: [Float] = [0, 0.25, 0.5, 0.75, 1]
        for l2 in travel {
            var previous = 0.0
            for r2 in travel {
                let normal = DesktopInput.speedMultiplier(l2: l2, r2: r2, r3Held: false)
                XCTAssertGreaterThan(normal, previous)
                previous = normal
                XCTAssertEqual(DesktopInput.speedMultiplier(l2: l2, r2: r2, r3Held: true),
                               DesktopInput.speedMultiplier(l2: l2, r2: 0, r3Held: false), accuracy: 1e-6)
            }
        }
        for r2 in travel {
            for r3 in [false, true] {
                var previous = Double.infinity
                for l2 in travel {
                    let speed = DesktopInput.speedMultiplier(l2: l2, r2: r2, r3Held: r3)
                    XCTAssertLessThan(speed, previous)
                    previous = speed
                }
            }
        }
    }
}

final class LayerInputTests: XCTestCase {
    func testLongAppBoundaryMissedTickAndConfirm() {
        for duration in [0.250001, 2.0] {
            for sampled in [false,true] {
                var e=ready(); var out=e.handle(Snapshot(buttons:[.r1]),at:0)
                if sampled { out += e.handle(Snapshot(buttons:[.r1]),cause:.tick,at:duration) }
                out += e.handle(Snapshot(),at:duration)
                XCTAssertEqual(out.filter { if case .switcher = $0 { return true }; return false },[.switcher(.begin),.switcher(.confirm)])
                XCTAssertFalse(out.contains(.key(.app)))
            }
        }
    }

    func testCancelBeatsSameFrameReleaseAndConsumesHeldR1() {
        for release in [false,true] {
            var e=ready(); _=e.handle(Snapshot(buttons:[.r1]),at:0)
            _=e.handle(Snapshot(buttons:[.r1]),cause:.tick,at:0.3)
            let cancelled=e.handle(Snapshot(buttons:release ? [.circle,.right]:[.r1,.circle,.right]),at:0.4)
            XCTAssertTrue(cancelled.contains(.switcher(.cancel)))
            XCTAssertFalse(cancelled.contains(.switcher(.confirm)))
            XCTAssertFalse(cancelled.contains(.switcher(.right)))
            for t in [0.5,1,2] {
                let out=e.handle(Snapshot(buttons:release ? [.circle]:[.r1]),cause:.tick,at:t)
                XCTAssertFalse(out.contains(.switcher(.begin)))
                XCTAssertFalse(out.contains(.key(.app)))
            }
            _=e.handle(Snapshot(),at:3)
            _=e.handle(Snapshot(buttons:[.r1]),at:4)
            XCTAssertTrue(e.handle(Snapshot(),at:4.1).contains(.key(.app)))
        }
    }

    func testSelectionFreshEdgesConflictAndBoundedRepeat() {
        var e=ready(); _=e.handle(Snapshot(buttons:[.r1]),at:0)
        _=e.handle(Snapshot(buttons:[.r1,.left,.circle]),at:0.1)
        let begin=e.handle(Snapshot(buttons:[.r1,.left,.circle]),cause:.tick,at:0.3)
        XCTAssertEqual(begin.filter { if case .switcher = $0 { return true };return false },[.switcher(.begin)])
        _=e.handle(Snapshot(buttons:[.r1]),at:0.4)
        XCTAssertTrue(e.handle(Snapshot(buttons:[.r1,.left]),at:1).contains(.switcher(.left)))
        XCTAssertFalse(e.handle(Snapshot(buttons:[.r1,.left]),cause:.tick,at:1.399999).contains(.switcher(.left)))
        XCTAssertTrue(e.handle(Snapshot(buttons:[.r1,.left]),cause:.tick,at:1.4).contains(.switcher(.left)))
        XCTAssertFalse(e.handle(Snapshot(buttons:[.r1,.left]),cause:.tick,at:1.449999).contains(.switcher(.left)))
        XCTAssertEqual(e.handle(Snapshot(buttons:[.r1,.left]),cause:.tick,at:10).filter { $0 == .switcher(.left) }.count,1)
        XCTAssertFalse(e.handle(Snapshot(buttons:[.r1,.left]),cause:.tick,at:10).contains(.switcher(.left)))
        XCTAssertFalse(e.handle(Snapshot(buttons:[.r1,.left,.right]),at:11).contains(.switcher(.right)))
        XCTAssertFalse(e.handle(Snapshot(buttons:[.r1,.right]),cause:.tick,at:12).contains(.switcher(.right)))
        _=e.handle(Snapshot(buttons:[.r1]),at:13)
        XCTAssertTrue(e.handle(Snapshot(buttons:[.r1,.right]),at:14).contains(.switcher(.right)))
    }

    func testSwitcherFreezesActionsAndKeepsLeftInsuranceArmed() {
        var e=ready()
        _=e.handle(Snapshot(buttons:[.cross,.triangle,.l3]),at:0)
        let start=e.handle(Snapshot(buttons:[.cross,.triangle,.l3,.r1],leftX:1,rightY:1),at:0.01)
        XCTAssertTrue(start.contains(.mouse(.left,false)))
        XCTAssertFalse(e.cursorAllowed);XCTAssertFalse(e.scrollAllowed)
        _=e.handle(Snapshot(buttons:[.l3,.r1],l2:1),at:0.1)
        XCTAssertFalse(e.state.sticksEnabled)
        _=e.handle(Snapshot(buttons:[.l3,.r1]),at:0.2)
        _=e.handle(Snapshot(buttons:[.l3,.r1],l2:1),at:0.3)
        XCTAssertTrue(e.state.sticksEnabled)
        let frozen=e.handle(Snapshot(buttons:[.r1,.cross,.square,.triangle,.options,.create,.up],leftX:1,rightY:1),cause:.tick,at:1)
        XCTAssertTrue(keys(frozen).isEmpty)
        XCTAssertFalse(frozen.contains(.mouse(.left,true)))
        XCTAssertFalse(e.cursorAllowed);XCTAssertFalse(e.scrollAllowed)
        _=e.handle(Snapshot(buttons:[.cross,.triangle],leftX:1,rightY:1),at:2)
        XCTAssertTrue(keys(e.handle(Snapshot(buttons:[.cross,.triangle],leftX:1,rightY:1),cause:.tick,at:3)).isEmpty)
        XCTAssertFalse(e.cursorAllowed);XCTAssertFalse(e.scrollAllowed)
        _=e.handle(Snapshot(rightY:1),at:4)
        XCTAssertTrue(e.cursorAllowed);XCTAssertFalse(e.scrollAllowed)
    }

    func testSwitcherLayerInterruptNeverConvertsHeldR1IntoSymbol() {
        for l1 in [true] {
            var e=ready(); _=e.handle(Snapshot(buttons:[.r1]),at:0)
            _=e.handle(Snapshot(buttons:[.r1]),cause:.tick,at:0.3)
            var s=Snapshot(buttons:l1 ? [.r1,.l1]:[.r1],l2:l1 ? 0:1)
            var out=e.handle(s,at:0.4)
            XCTAssertTrue(out.contains(.switcher(.cancel)))
            out += e.handle(s,cause:.tick,at:1)
            s.buttons=[];s.l2=0;out += e.handle(s,at:2)
            XCTAssertFalse(out.contains(.symbol(.slash)));XCTAssertFalse(out.contains(.key(.app)))
        }
    }

    func testSymbolsStrictTriggerThresholdsAndR3CandidateSuppression() {
        for value: Float in [0.2,0.199999] {
            var e=ready();var s=Snapshot(buttons:[.l1],r2:1)
            _=e.handle(s,at:0);s.r2=value;_=e.handle(s,at:0.01)
            s.r2=0.5;XCTAssertFalse(e.handle(s,at:0.02).contains(.symbol(.at)))
            s.r2=0.500001;var out=e.handle(s,at:0.03)
            s.buttons=[];out += e.handle(s,at:0.1)
            XCTAssertEqual(out.filter { $0 == .symbol(.at) }.count,value<0.2 ? 1:0)
        }
        for symbolButton in [true,false] {
            var e=ready();_=e.handle(Snapshot(buttons:[.l1]),at:0)
            _=e.handle(Snapshot(buttons:symbolButton ? [.l1,.r1]:[.l1],r2:symbolButton ? 0:0.8),at:0.01)
            _=e.handle(Snapshot(buttons:[.l1]),cause:.r3(true),at:0.02)
            let out=e.handle(Snapshot(),at:0.1)
            XCTAssertFalse(out.contains(.symbol(symbolButton ? .slash:.at)))
        }
    }
    func testAppTapWaitsForReleaseAndNeverEmitsOnPress() {
        for duration in [0.249999, 0.25] {
            var e = ready()
            XCTAssertFalse(e.handle(Snapshot(buttons: [.r1]), at: 0).contains(.key(.app)))
            XCTAssertEqual(keys(e.handle(Snapshot(), at: duration)), [.app])
            XCTAssertTrue(keys(e.handle(Snapshot(), cause: .tick, at: 1)).isEmpty)
        }
    }

    func testUndoAndSelectAllUseDpadLeftAndCreate() {
        for (button, shortcut): (DesktopInput.Button, KeyTable.Shortcut) in [(.left,.undo),(.create,.selectAll)] {
            var e = ready()
            var out = e.handle(Snapshot(buttons: [.l1,button]), at: 0)
            out += e.handle(Snapshot(), at: 0.1)
            XCTAssertEqual(out.filter { if case .shortcut = $0 { return true }; return false }, [.shortcut(shortcut)])
        }
    }

    func testL1TriangleAsksForTheOtherMacExactlyOnceAndNeverTypesAnything() {
        var e = ready()
        var out = e.handle(Snapshot(buttons: [.l1,.triangle]), at: 0)
        out += e.handle(Snapshot(buttons: [.l1,.triangle]), cause: .tick, at: 0.5) // held: no repeat
        out += e.handle(Snapshot(), at: 0.6)
        XCTAssertEqual(out.filter { if case .configured = $0 { return true }; return false }, [.configured("triangle",.handoff,nil)])
        XCTAssertFalse(out.contains { switch $0 { case .key,.shortcut,.symbol,.mouse:return true; default:return false } })
    }

    func testL1L3NeverFallsThroughToMiddleClickOrWindow() {
        for l1First in [false, true] {
            var e = ready(); var out: [Output] = []
            out += e.handle(Snapshot(buttons: [l1First ? .l1 : .l3]), at: 0)
            out += e.handle(Snapshot(buttons: [.l1,.l3]), at: 0.01)
            out += e.handle(Snapshot(), at: 0.1)
            XCTAssertFalse(out.contains(.mouse(.center,true)))
            XCTAssertFalse(out.contains(.key(.window)))
            XCTAssertFalse(out.contains { if case .shortcut = $0 { return true }; return false })
        }
    }
    private typealias Engine = DesktopInput.Engine
    private typealias Snapshot = DesktopInput.Snapshot
    private typealias Output = DesktopInput.Output

    private func ready(enabled: Bool = true, sticks: Bool = true) -> Engine {
        var e = Engine(enabled: enabled, sticksEnabled: sticks)
        _ = e.handle(Snapshot(), cause: .install, at: 0)
        return e
    }

    private func keys(_ events: [Output]) -> [DesktopInput.Key] {
        events.compactMap { if case .key(let key) = $0 { return key }; return nil }
    }

    func testL1ReleaseBoundaryIncludingMissedTicks() {
        for duration in [0.249999, 0.25, 0.250001, 2.0] {
            for sampled in [false, true] {
                var e = ready()
                XCTAssertTrue(keys(e.handle(Snapshot(buttons: [.l1]), at: 0)).isEmpty)
                if sampled { _ = e.handle(Snapshot(buttons: [.l1]), cause: .tick, at: duration) }
                let result = e.handle(Snapshot(), at: duration)
                XCTAssertEqual(keys(result), duration <= 0.25 ? [.window] : [])
                XCTAssertTrue(keys(e.handle(Snapshot(), cause: .tick, at: 3)).isEmpty)
            }
        }
    }

    func testPendingBuffersAndTransitionConsumesWithoutBaseActions() {
        var e = ready()
        _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
        XCTAssertFalse(e.handle(Snapshot(buttons: [.l1, .cross]), at: 0.1).contains(.mouse(.left, true)))
        let transition = e.handle(Snapshot(buttons: [.l1, .cross, .triangle, .square, .up]), cause: .tick, at: 0.251)
        XCTAssertFalse(transition.contains(.mouse(.left, false)))
        XCTAssertTrue(keys(transition).isEmpty)
        XCTAssertEqual(e.state.layer, .macro)
        XCTAssertTrue(keys(e.handle(Snapshot(buttons: [.cross, .triangle, .square, .up]), at: 0.3)).isEmpty)
        XCTAssertTrue(keys(e.handle(Snapshot(buttons: [.cross, .triangle, .square, .up]), cause: .tick, at: 4)).isEmpty)
        _ = e.handle(Snapshot(), at: 5)
        XCTAssertEqual(keys(e.handle(Snapshot(buttons: [.triangle]), at: 6)), [.backspace])
    }

    func testReservedLayersConsumeDiscreteActionsAndPriority() {
        let actions: Set<DesktopInput.Button> = [.cross, .circle, .square, .triangle, .up, .down, .left, .right, .r1, .options, .create]
        do {
            var e = ready()
            _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
            _ = e.handle(Snapshot(buttons: [.l1]), cause: .tick, at: 0.3)
            var input = Snapshot(buttons: actions.union([.l1]), l2: 0.6)
            let result = e.handle(input, at: 0.4)
            XCTAssertTrue(keys(result).isEmpty)
            XCTAssertFalse(result.contains(.mouse(.left, true)))
            XCTAssertFalse(result.contains(.mouse(.right, true)))
            XCTAssertEqual(e.state.layer, .macro)
            input.buttons.insert(.l3)
            _ = e.handle(input, at: 0.5)
            XCTAssertEqual(e.state.layer, .macro)
        }
        var e = ready(sticks: false)
        _ = e.handle(Snapshot(l2: 0.5), at: 0)
        XCTAssertEqual(e.state.layer, .base)
        _ = e.handle(Snapshot(l2: 0.500001), at: 0.1)
        XCTAssertEqual(e.state.layer, .base)
    }

    func testChordBoundariesConsumeExactlyOnceAndNeverSwitchWindows() {
        let mappings: [(DesktopInput.Button, KeyTable.Shortcut?)] = [
            (.cross, .paste), (.square, .copy), (.circle, .cut), (.triangle, nil),
            (.options, .save), (.create, .selectAll), (.l3, nil), (.up, .interrupt), (.left, .undo), (.right, .redo), (.down, nil)]
        for (button, shortcut) in mappings {
            for duration in [0.249999, 0.25, 0.250001, 1] {
                for sampled in [false, true] {
                    var e = ready()
                    var result = e.handle(Snapshot(buttons: [.l1, button]), at: 0)
                    result += e.handle(Snapshot(buttons: [.l1]), at: 0.01)
                    if sampled { result += e.handle(Snapshot(buttons: [.l1]), cause: .tick, at: duration) }
                    result += e.handle(Snapshot(), at: duration)
                    result += e.handle(Snapshot(), cause: .tick, at: 3)
                    XCTAssertEqual(result.compactMap { if case .shortcut(let s) = $0 { return s }; return nil }, shortcut.map { [$0] } ?? [])
                    XCTAssertTrue(keys(result).isEmpty)
                    XCTAssertFalse(result.contains { if case .mouse(_, true) = $0 { return true }; return false })
                }
            }
        }
    }

    func testCandidateOrderOverflowAndSymbolsPreserveBatch() {
        for count in [16, 17] {
            var e = ready(); var result: [Output] = []
            _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
            for i in 0..<count {
                result += e.handle(Snapshot(buttons: [.l1, .cross]), at: Double(i) / 1000)
                result += e.handle(Snapshot(buttons: [.l1]), at: Double(i) / 1000 + 0.0001)
            }
            result += e.handle(Snapshot(), at: 0.1)
            XCTAssertEqual(result.filter { $0 == .shortcut(.paste) }.count, count == 16 ? 16 : 0)
        }
        var e = ready()
        _ = e.handle(Snapshot(buttons: [.l1, .r1]), at: 0)
        _ = e.handle(Snapshot(buttons: [.l1, .cross]), at: 0.1)
        let out = e.handle(Snapshot(buttons: [.cross]), at: 0.2)
        XCTAssertTrue(out.contains(.symbol(.slash)))
        XCTAssertTrue(out.contains(.shortcut(.paste)))
        XCTAssertFalse(out.contains(.mouse(.left,true)))
    }

    func testResetReleaseAndSafetyMutualExclusion() {
        for duration in [0.249999, 0.25, 0.250001] {
            for releaseL1First in [false, true] {
                var e = ready(); var result: [Output] = []
                _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
                result += e.handle(Snapshot(buttons: [.l1]), cause: .r3(true), at: 0)
                XCTAssertFalse(result.contains(.shortcut(.reset)))
                if releaseL1First { result += e.handle(Snapshot(), at: 0.01) }
                result += e.handle(Snapshot(buttons: releaseL1First ? [] : [.l1]), cause: .r3(false), at: duration)
                result += e.handle(Snapshot(), at: duration)
                XCTAssertEqual(result.filter { $0 == .shortcut(.reset) }.count, duration <= 0.25 ? 1 : 0)
                XCTAssertFalse(result.contains(.key(.window)))
            }
        }
        var e = ready(); var result: [Output] = []
        _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
        result += e.handle(Snapshot(buttons: [.l1]), cause: .r3(true), at: 0.01)
        result += e.handle(Snapshot(buttons: [.l1], r2: 1), at: 0.02)
        result += e.handle(Snapshot(buttons: [.l1], r2: 1), cause: .tick, at: 0.03)
        result += e.handle(Snapshot(), cause: .r3(false), at: 0.04)
        XCTAssertFalse(e.state.enabled)
        XCTAssertFalse(result.contains(.shortcut(.reset)))
        XCTAssertFalse(result.contains(.symbol(.at)))
    }

    func testReleaseObservedSafetyDiscardsReset() {
        var e = ready()
        var out: [DesktopInput.Output] = []
        _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
        _ = e.handle(Snapshot(buttons: [.l1]), cause: .r3(true), at: 0.01)
        out = e.handle(Snapshot(buttons: [.l1], r2: 1), cause: .r3(false), at: 0.02)
        out += e.handle(Snapshot(), at: 0.03)
        XCTAssertFalse(out.contains(.shortcut(.reset)))
        XCTAssertFalse(out.contains(.key(.window)))
        XCTAssertFalse(out.contains(.symbol(.at)))
    }

    func testZoomThrottleDirectionChangesAndNoScrolling() {
        var e = ready(); _ = e.handle(Snapshot(buttons: [.l1]), at: 0)
        _ = e.handle(Snapshot(buttons: [.l1]), cause: .tick, at: 0.3)
        _ = e.handle(Snapshot(buttons: [.l1]), cause: .tick, at: 0.31)
        for (time, y, expected): (Double, Float, KeyTable.Shortcut?) in [
            (1, 0.35, nil), (2, 0.36, .zoomIn), (2.199999, -1, nil),
            (2.2, -1, .zoomOut), (10, 1, .zoomIn), (10, 1, nil)] {
            let out = e.handle(Snapshot(buttons: [.l1], rightY: y), cause: .tick, at: time)
            XCTAssertEqual(out.compactMap { if case .shortcut(let s) = $0 { return s }; return nil }, expected.map { [$0] } ?? [])
            XCTAssertFalse(e.scrollAllowed)
        }
    }

    func testR2ObservedReleaseAndVoiceOwnership() {
        for voice in [false,true] {
            for preheld in [false,true] {
                var e=ready(); var s=Snapshot(buttons:[.l1],r2:preheld ? 0.8:0,r2IsVoice:voice)
                _=e.handle(s,at:0); s.r2=0.8
                var out=e.handle(s,at:0.1); s.buttons=[]; out += e.handle(s,at:0.2)
                XCTAssertEqual(out.contains(.symbol(.at)),!voice && !preheld)
            }
        }
    }

    func testPredatingActionDoesNotBecomeChordAndCancelDiscardsCandidates() {
        var e=ready()
        XCTAssertTrue(e.handle(Snapshot(buttons:[.cross]),at:0).contains(.mouse(.left,true)))
        _=e.handle(Snapshot(buttons:[.cross,.l1]),at:0.01)
        let out=e.handle(Snapshot(buttons:[.cross]),at:0.1)
        XCTAssertFalse(out.contains(.shortcut(.paste)))
        var cancelled=ready(); _=cancelled.handle(Snapshot(buttons:[.l1,.square]),at:0)
        _=cancelled.handle(Snapshot(buttons:[.l1,.square]),cause:.cancel,at:0.1)
        XCTAssertTrue(cancelled.handle(Snapshot(),at:0.2).isEmpty)
    }

    func testL3TapAndAllCancellationConditions() {
        for duration in [0.1, 0.25, 0.250001, 2.0] {
            var e = ready()
            XCTAssertFalse(e.handle(Snapshot(buttons: [.l3]), at: 0).contains(.mouse(.center, true)))
            let result = e.handle(Snapshot(), at: duration)
            let clicks = result.filter { if case .mouse(.center, _) = $0 { return true }; return false }
            XCTAssertEqual(clicks, duration <= 0.25 ? [.mouse(.center, true), .mouse(.center, false)] : [])
        }
        for preloaded in [false, true] {
            for value: Float in [0.2, 0.5, 0.92] {
                var e = ready()
                _ = e.handle(Snapshot(buttons: [.l3], l2: preloaded ? value : 0), at: 0)
                _ = e.handle(Snapshot(buttons: [.l3], l2: value), at: 0.05)
                _ = e.handle(Snapshot(buttons: [.l3]), at: 0.1)
                XCTAssertFalse(e.handle(Snapshot(), at: 0.2).contains(.mouse(.center, true)))
            }
        }
        for cause: DesktopInput.Cause in [.cancel, .tick] {
            var e = ready()
            _ = e.handle(Snapshot(buttons: [.l3]), at: 0)
            if cause == .cancel { _ = e.handle(Snapshot(), cause: cause, at: 0.1) }
            else {
                _ = e.handle(Snapshot(buttons: [.l3], r2: 1), cause: .r3(true), at: 0.1)
                _ = e.handle(Snapshot(buttons: [.l3], r2: 1), cause: .tick, at: 0.11)
            }
            XCTAssertFalse(e.handle(Snapshot(), at: 0.2).contains(.mouse(.center, true)))
        }
    }

    func testLeftSafetyNeedsObservedReleaseAndCanRearmWithoutReleasingL3() {
        var e = ready()
        _ = e.handle(Snapshot(buttons: [.l3], l2: 1), at: 0)
        XCTAssertTrue(e.state.sticksEnabled)
        _ = e.handle(Snapshot(buttons: [.l3], l2: 0.2), at: 0.1)
        _ = e.handle(Snapshot(buttons: [.l3], l2: 0.92), at: 0.2)
        XCTAssertTrue(e.state.sticksEnabled)
        _ = e.handle(Snapshot(buttons: [.l3], l2: 0.199999), at: 0.3)
        _ = e.handle(Snapshot(buttons: [.l3], l2: 0.919999), at: 0.4)
        XCTAssertTrue(e.state.sticksEnabled)
        _ = e.handle(Snapshot(buttons: [.l3], l2: 0.92), at: 0.5)
        XCTAssertFalse(e.state.sticksEnabled)
        for t in [0.6, 1.0, 3.0] { _ = e.handle(Snapshot(buttons: [.l3], l2: 1), cause: .tick, at: t) }
        XCTAssertFalse(e.state.sticksEnabled)
        _ = e.handle(Snapshot(buttons: [.l3]), at: 4)
        _ = e.handle(Snapshot(buttons: [.l3], l2: 1), at: 5)
        XCTAssertTrue(e.state.sticksEnabled)
        XCTAssertFalse(e.handle(Snapshot(), at: 5.1).contains(.mouse(.center, true)))
    }

    func testRightSafetyMatchesOriginalCallbackAndTickRules() {
        var e = ready()
        let high = Snapshot(r2: 1)
        _ = e.handle(high, cause: .r3(true), at: 0)
        XCTAssertTrue(e.state.enabled)
        _ = e.handle(high, cause: .tick, at: 0.1)
        XCTAssertFalse(e.state.enabled)
        _ = e.handle(high, cause: .tick, at: 0.2)
        XCTAssertFalse(e.state.enabled)
        _ = e.handle(high, cause: .r3(false), at: 0.3)
        _ = e.handle(high, cause: .r3(true), at: 0.4)
        _ = e.handle(high, cause: .tick, at: 0.5)
        XCTAssertTrue(e.state.enabled)
        _ = e.handle(Snapshot(r2: 0.2), cause: .tick, at: 0.6)
        _ = e.handle(high, cause: .tick, at: 0.7)
        XCTAssertTrue(e.state.enabled)
        _ = e.handle(Snapshot(r2: 0.199999), cause: .tick, at: 0.8)
        _ = e.handle(high, cause: .tick, at: 0.9)
        XCTAssertFalse(e.state.enabled)
        var custom = Engine(rightThreshold: 0.75)
        _ = custom.handle(Snapshot(), cause: .install, at: 0)
        _ = custom.handle(Snapshot(r2: 0.75), cause: .r3(true), at: 1)
        _ = custom.handle(Snapshot(r2: 0.75), cause: .tick, at: 2)
        XCTAssertFalse(custom.state.enabled)
    }

    func testSimultaneousSafetiesPrioritizeRightAndRequireFreshLeftGesture() {
        for initiallyEnabled in [false, true] {
            var e = ready(enabled: initiallyEnabled)
            _ = e.handle(Snapshot(buttons: [.l3]), at: 0)
            let both = Snapshot(buttons: [.l3, .cross, .triangle], l2: 1, r2: 1)
            _ = e.handle(both, cause: .r3(true), at: 0.1)
            let events = e.handle(both, cause: .tick, at: 0.2)
            XCTAssertEqual(e.state.enabled, !initiallyEnabled)
            XCTAssertTrue(e.state.sticksEnabled)
            XCTAssertTrue(keys(events).isEmpty)
            XCTAssertFalse(events.contains(.mouse(.left, true)))
            _ = e.handle(Snapshot(buttons: [.l3]), at: 0.3)
            _ = e.handle(Snapshot(buttons: [.l3], l2: 1), at: 0.4)
            XCTAssertTrue(e.state.sticksEnabled)
        }
    }

    func testCancellationAndReinstallCannotPrearmActions() {
        for button: DesktopInput.Button in [.l1, .l3, .triangle, .up, .cross, .circle] {
            var e = ready()
            _ = e.handle(Snapshot(buttons: [button]), at: 0)
            let release = e.handle(Snapshot(buttons: [button]), cause: .cancel, at: 0.1)
            if button == .cross { XCTAssertTrue(release.contains(.mouse(.left, false))) }
            if button == .circle { XCTAssertTrue(release.contains(.mouse(.right, false))) }
            _ = e.handle(Snapshot(), at: 0.2)
            _ = e.handle(Snapshot(buttons: [button]), cause: .install, at: 1)
            let held = e.handle(Snapshot(buttons: [button]), cause: .tick, at: 3)
            XCTAssertTrue(keys(held).isEmpty)
            XCTAssertFalse(held.contains(.mouse(.left, true)))
            XCTAssertFalse(held.contains(.mouse(.center, true)))
            XCTAssertTrue(keys(e.handle(Snapshot(), at: 4)).isEmpty)
            _ = e.handle(Snapshot(buttons: [button]), at: 5)
            let tapped = e.handle(Snapshot(), at: 5.1)
            if button == .l1 { XCTAssertEqual(keys(tapped), [.window]) }
            if button == .l3 { XCTAssertTrue(tapped.contains(.mouse(.center, true))) }
        }
    }

    func testBaseMappingsAndRepeatSemanticsRemainObservable() {
        let cases: [(DesktopInput.Button, DesktopInput.Key)] = [(.square, .lineBreak), (.create, .backTab), (.up, .up), (.down, .down), (.left, .left), (.right, .right)]
        for (button, key) in cases {
            var e = ready()
            XCTAssertEqual(keys(e.handle(Snapshot(buttons: [button]), cause: .tick, at: 0)), [key])
            XCTAssertTrue(keys(e.handle(Snapshot(buttons: [button]), cause: .tick, at: 0.4)).isEmpty)
            if [.up, .down, .left, .right].contains(button) {
                XCTAssertEqual(keys(e.handle(Snapshot(buttons: [button]), cause: .tick, at: 0.400001)), [key])
            }
        }
        var e = ready()
        XCTAssertEqual(keys(e.handle(Snapshot(buttons: [.triangle]), at: 0)), [.backspace])
        XCTAssertEqual(keys(e.handle(Snapshot(buttons: [.triangle]), cause: .tick, at: 0.4)), [.backspace])
        XCTAssertEqual(keys(e.handle(Snapshot(buttons: [.triangle]), cause: .tick, at: 4)), [.backspace])
        XCTAssertTrue(keys(e.handle(Snapshot(buttons: [.triangle]), cause: .tick, at: 4)).isEmpty)
    }

    func testTriangleEscapeFiresOncePerPressWhileHeld() {
        let config=ConfigFixture.value(#""base":{"triangle":"escape"}"#)
        var engine=DesktopInput.Engine(configuration:config)
        _=engine.handle(.init(),cause:.install,at:0)
        XCTAssertTrue(engine.handle(.init(buttons:[.triangle]),at:0.1).contains(.configured("triangle",.escape,nil)))
        XCTAssertFalse(engine.handle(.init(buttons:[.triangle]),cause:.tick,at:0.6).contains(.configured("triangle",.escape,nil)))
        XCTAssertFalse(engine.handle(.init(buttons:[.triangle]),cause:.tick,at:1).contains(.configured("triangle",.escape,nil)))
        _=engine.handle(.init(),at:1.1)
        XCTAssertTrue(engine.handle(.init(buttons:[.triangle]),at:1.2).contains(.configured("triangle",.escape,nil)))
    }
    func testRecordedBaseButtonsAndTriangleAreOneShot() {
        let config=ConfigFixture.value(#""base":{"cross":"custom_key","triangle":"custom_key","up":"custom_key"},"recordedKeys":{"base":{"cross":{"keyCode":53,"modifiers":[]},"triangle":{"keyCode":48,"modifiers":["shift"]},"up":{"keyCode":0,"modifiers":[]}}}"#)
        var engine=DesktopInput.Engine(configuration:config)
        _=engine.handle(.init(),cause:.install,at:0)
        let first=engine.handle(.init(buttons:[.cross,.triangle,.up]),at:0.1)
        let direction=engine.handle(.init(buttons:[.cross,.triangle,.up]),cause:.tick,at:0.11)
        XCTAssertEqual((first+direction).filter {if case .configured(_,.binding,_) = $0 {return true};return false}.count,3)
        let held=engine.handle(.init(buttons:[.cross,.triangle,.up]),cause:.tick,at:1)
        XCTAssertFalse(held.contains {if case .configured(_,.binding,_) = $0 {return true};return false})
        _=engine.handle(.init(),at:1.1)
        XCTAssertTrue(engine.handle(.init(buttons:[.triangle]),at:1.2).contains {if case .configured("triangle",.binding,_) = $0 {return true};return false})
    }
    func testRecordedRightStickRequiresCenterBeforeAnotherSend() {
        let config=ConfigFixture.value(#""macro":{"rightStickUp":"custom_key"},"recordedKeys":{"macro":{"rightStickUp":{"keyCode":53,"modifiers":[]}}}"#)
        var engine=DesktopInput.Engine(configuration:config)
        _=engine.handle(.init(),cause:.install,at:0)
        _=engine.handle(.init(buttons:[.l1]),at:0.01)
        _=engine.handle(.init(buttons:[.l1]),cause:.tick,at:0.3)
        let first=engine.handle(.init(buttons:[.l1],rightY:1),cause:.tick,at:0.31)
        XCTAssertTrue(first.contains {if case .configured("rightStickUp",.binding,_) = $0 {return true};return false})
        let held=engine.handle(.init(buttons:[.l1],rightY:1),cause:.tick,at:1)
        XCTAssertFalse(held.contains {if case .configured(_,.binding,_) = $0 {return true};return false})
        _=engine.handle(.init(buttons:[.l1]),cause:.tick,at:1.1)
        let second=engine.handle(.init(buttons:[.l1],rightY:1),cause:.tick,at:1.2)
        XCTAssertTrue(second.contains {if case .configured("rightStickUp",.binding,_) = $0 {return true};return false})
    }
}
final class ConfiguredInputTests: XCTestCase {
    func testNewlySelectableBaseActionsEmitDiscreteClicksAndKeys() {
        let c=ConfigFixture.value(#""base":{"cross":"escape","triangle":"mouse_right","l2":"mouse_middle","home":"space"}"#)
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        XCTAssertTrue(e.handle(.init(buttons:[.cross]),at:0.1).contains(.configured("cross",.escape,nil)))
        _=e.handle(.init(),at:0.2)
        let triangle=e.handle(.init(buttons:[.triangle]),at:0.3)
        XCTAssertTrue(triangle.contains(.configured("triangle",.mouse_right,true)))
        XCTAssertTrue(triangle.contains(.configured("triangle",.mouse_right,false)))
        XCTAssertFalse(e.handle(.init(buttons:[.triangle]),cause:.tick,at:1).contains(.configured("triangle",.mouse_right,true)))
        _=e.handle(.init(),at:1.1)
        let trigger=e.handle(.init(l2:0.6),at:1.2)
        XCTAssertTrue(trigger.contains(.configured("l2",.mouse_middle,true)))
        XCTAssertTrue(trigger.contains(.configured("l2",.mouse_middle,false)))
        XCTAssertTrue(e.handle(.init(buttons:[.home]),at:1.3).contains(.configured("home",.space,nil)))
    }
    func testDiscreteMouseClickDoesNotReleaseAHeldCrossButton() {
        let c=ConfigFixture.value(#""base":{"triangle":"mouse_left"}"#)
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        _=e.handle(.init(buttons:[.cross]),at:0.1)
        let whileHeld=e.handle(.init(buttons:[.cross,.triangle]),at:0.2)
        XCTAssertFalse(whileHeld.contains(.configured("triangle",.mouse_left,false)))
        XCTAssertEqual(e.handle(.init(buttons:[.triangle]),at:0.3).compactMap(\.mouseEvent),[.mouse(.left,false)])
    }
    func testNewBaseTriggersFireOnceAndRearmBelowPointTwo() {
        let c=ConfigFixture.value(#""base":{"l2":"custom_key","r2":"custom_key"},"recordedKeys":{"base":{"l2":{"keyCode":53,"modifiers":[]},"r2":{"keyCode":48,"modifiers":[]}}}"#)
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        func sources(_ output:[DesktopInput.Output])->[String] {output.compactMap {if case .configured(let source,.binding,_)=$0 {return source};return nil}}
        XCTAssertEqual(sources(e.handle(.init(l2:0.6,r2:0.6),at:0.1)),["l2","r2"])
        XCTAssertTrue(sources(e.handle(.init(l2:1,r2:1),cause:.tick,at:0.2)).isEmpty)
        _=e.handle(.init(l2:0.1,r2:0.1),at:0.3)
        XCTAssertEqual(sources(e.handle(.init(l2:0.6,r2:0.6),at:0.4)),["l2","r2"])
        _=e.handle(.init(),at:0.5)
        XCTAssertTrue(sources(e.handle(.init(buttons:[.l3],l2:0.6),at:0.6)).isEmpty)
        _=e.handle(.init(),at:0.7)
        XCTAssertTrue(sources(e.handle(.init(l2:0.6,l2IsVoice:true),at:0.8)).isEmpty)
        _=e.handle(.init(buttons:[.l3]),at:0.9)
        XCTAssertTrue(sources(e.handle(.init(l2:0.6),at:1.0)).isEmpty)
        _=e.handle(.init(),at:1.1)
        _=e.handle(.init(),cause:.r3(true),at:1.2)
        XCTAssertTrue(sources(e.handle(.init(r2:0.6),cause:.r3(false),at:1.3)).isEmpty)
        _=e.handle(.init(),at:1.4)
        XCTAssertEqual(sources(e.handle(.init(r2:0.6),at:1.5)),["r2"])
    }
    func testR3AndHomeRecordedKeysDoNotLeakFromSafetyOrMacro() {
        let c=ConfigFixture.value(#""base":{"r3":"custom_key","home":"custom_key"},"recordedKeys":{"base":{"r3":{"keyCode":53,"modifiers":[]},"home":{"keyCode":48,"modifiers":[]}}}"#)
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        let home=e.handle(.init(buttons:[.home]),at:0.1)
        XCTAssertTrue(home.contains {if case .configured("home",.binding,_)=$0 {return true};return false})
        XCTAssertFalse(e.handle(.init(buttons:[.home]),cause:.tick,at:0.2).contains {if case .configured("home",.binding,_)=$0 {return true};return false})
        _=e.handle(.init(),at:0.3)
        _=e.handle(.init(),cause:.r3(true),at:0.4)
        XCTAssertTrue(e.handle(.init(),cause:.r3(false),at:0.5).contains {if case .configured("r3",.binding,_)=$0 {return true};return false})
        _=e.handle(.init(),cause:.r3(true),at:0.6)
        _=e.handle(.init(r2:1),cause:.tick,at:0.7)
        XCTAssertFalse(e.handle(.init(),cause:.r3(false),at:0.8).contains {if case .configured("r3",.binding,_)=$0 {return true};return false})
        _=e.handle(.init(buttons:[.l1]),at:1)
        _=e.handle(.init(buttons:[.l1]),cause:.r3(true),at:1.1)
        XCTAssertFalse(e.handle(.init(buttons:[.l1]),cause:.r3(false),at:1.2).contains {if case .configured("r3",.binding,_)=$0 {return true};return false})
    }
    func testMappedStickSymbolsRemainBlockedByR3DuringPendingAndMacro() {
        let config=ConfigFixture.value(#""macro":{"rightStickUp":"slash"}"#)
        var e=DesktopInput.Engine(configuration:config)
        _=e.handle(.init(),cause:.install,at:0)
        _=e.handle(.init(buttons:[.l1]),at:0.01)
        _=e.handle(.init(buttons:[.l1],rightY:1),at:0.1)
        _=e.handle(.init(buttons:[.l1],rightY:1),cause:.r3(true),at:0.11)
        let blocked=e.handle(.init(buttons:[.l1],rightY:1),cause:.tick,at:0.3)
        XCTAssertFalse(blocked.contains(.configured("rightStickUp",.slash,nil)))
        // Releasing R3 lets the held stick through at once.
        XCTAssertTrue(e.handle(.init(buttons:[.l1],rightY:1),cause:.r3(false),at:0.4).contains(.configured("rightStickUp",.slash,nil)))
    }
    func testMouseOwnershipBothOrdersAndCancellation() {
        let config=ConfigFixture.value(#""base":{"cross":"mouse_right","circle":"mouse_right"}"#)
        for first:DesktopInput.Button in [.cross,.circle] {
            let second:DesktopInput.Button = first == .cross ? .circle:.cross
            var e=DesktopInput.Engine(configuration:config)
            _=e.handle(.init(),cause:.install,at:0)
            let initial=e.handle(.init(buttons:[first]),at:0.1)
            if first == .cross {XCTAssertTrue(initial.contains(.configured("cross",.mouse_right,true)))}
            XCTAssertEqual(initial.compactMap(\.mouseEvent),[.mouse(.right,true)])
            XCTAssertTrue(e.handle(.init(buttons:[first,second]),at:0.2).compactMap(\.mouseEvent).isEmpty)
            XCTAssertTrue(e.handle(.init(buttons:[second]),at:0.3).compactMap(\.mouseEvent).isEmpty)
            XCTAssertEqual(e.handle(.init(),at:0.4).compactMap(\.mouseEvent),[.mouse(.right,false)])
            _=e.handle(.init(buttons:[first]),at:0.5)
            XCTAssertEqual(e.handle(.init(buttons:[first]),cause:.cancel,at:0.6).compactMap(\.mouseEvent),[.mouse(.right,false)])
            XCTAssertTrue(e.handle(.init(buttons:[first]),cause:.tick,at:1).isEmpty)
        }
    }
    func testSlotTimingNoneConsumptionAndSource() {
        let c=ConfigFixture.value(#""base":{"square":"cmd_tab","triangle":"tab","up":"return","l1":"none"},"macro":{"cross":"none","square":"zoomIn","r1":"copy"},"parameters":{"repeatDelay":0.2,"repeatInterval":0.1}"#)
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        XCTAssertTrue(e.handle(.init(buttons:[.square]),at:0.01).contains(.configured("square",.cmd_tab,nil)))
        _=e.handle(.init(),at:0.02)
        XCTAssertTrue(e.handle(.init(buttons:[.triangle]),at:1).contains(.configured("triangle",.tab,nil)))
        XCTAssertFalse(e.handle(.init(buttons:[.triangle]),cause:.tick,at:1.19).contains(.configured("triangle",.tab,nil)))
        XCTAssertTrue(e.handle(.init(buttons:[.triangle]),cause:.tick,at:1.21).contains(.configured("triangle",.tab,nil)))
        _=e.handle(.init(),at:2)
        XCTAssertFalse(e.handle(.init(buttons:[.up]),at:2.1).contains(.configured("up",.return,nil)))
        XCTAssertTrue(e.handle(.init(buttons:[.up]),cause:.tick,at:2.11).contains(.configured("up",.return,nil)))
        _=e.handle(.init(),at:3)
        _=e.handle(.init(buttons:[.l1]),at:3.01)
        _=e.handle(.init(buttons:[.l1,.cross]),at:3.02)
        XCTAssertFalse(e.handle(.init(),at:3.03).contains(.key(.window)))
        _=e.handle(.init(buttons:[.l1]),at:4)
        _=e.handle(.init(buttons:[.l1,.square]),at:4.01)
        XCTAssertTrue(e.handle(.init(),at:4.02).contains(.configured("square",.zoomIn,nil)))
    }
    func testSymbolActionProtectionAndLayerReleases() {
        let c=ConfigFixture.value(#""base":{"cross":"mouse_right"},"macro":{"square":"slash"}"#)
        var e=DesktopInput.Engine(configuration:c)
        _=e.handle(.init(),cause:.install,at:0)
        _=e.handle(.init(buttons:[.cross]),at:0.01)
        _=e.handle(.init(buttons:[.cross,.l1]),at:0.02)
        XCTAssertTrue(e.handle(.init(buttons:[.cross,.l1]),cause:.tick,at:0.3).contains(.configured("cross",.mouse_right,false)))
        _=e.handle(.init(buttons:[.l1]),cause:.r3(true),at:0.31)
        let events=e.handle(.init(buttons:[.l1,.square]),at:0.32)
        XCTAssertFalse(events.contains(.configured("square",.slash,nil)))
    }
    func testEquivalentMappingsKeepOriginalOutputs() {
        let c=ConfigFixture.value(#""base":{"cross":"mouse_left","create":"shift_tab"},"macro":{"square":"copy"}"#)
        var a=DesktopInput.Engine(), b=DesktopInput.Engine(configuration:c)
        for (t,s,cause):(Double,DesktopInput.Snapshot,DesktopInput.Cause) in [(0,.init(),.install),(0.1,.init(buttons:[.cross,.create]),.input),(0.2,.init(),.input),(1,.init(buttons:[.l1]),.input),(1.1,.init(buttons:[.l1,.square]),.input),(1.2,.init(),.input)] {
            XCTAssertEqual(a.handle(s,cause:cause,at:t),b.handle(s,cause:cause,at:t))
        }
    }
}

private extension DesktopInput.Output {
    var mouseEvent:DesktopInput.Output? {
        if case .mouse = self {return self}
        if case .configured(_,let action,let down)=self,let mouse=action.mouse,let down {return .mouse(mouse,down)}
        return nil
    }
}
