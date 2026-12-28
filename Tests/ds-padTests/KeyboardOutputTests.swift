import XCTest
import CoreGraphics
@testable import DSTesting
@testable import ds_pad

// Observe the actual OS event representation, including modifier flagsChanged.
// No project implementation state is used to decide whether a release happened.
enum KeyboardEventObservation {
    static func code(_ event:CGEvent) -> Int64 {event.getIntegerValueField(.keyboardEventKeycode)}
    static func isRelease(_ event:CGEvent) -> Bool {
        if code(event)==55 {return event.type == .flagsChanged && event.flags == []}
        return event.type == .keyUp
    }
    static func isDown(_ event:CGEvent) -> Bool {
        event.type == .keyDown || (event.type == .flagsChanged && code(event)==55 && event.flags.contains(.maskCommand))
    }
    static func commandHeld(_ events:[CGEvent]) -> Bool {
        events.reduce(false) { held,event in
            event.type == .flagsChanged && code(event)==55 ? event.flags.contains(.maskCommand):held
        }
    }
}

final class KeyboardOutputTests: XCTestCase {
    func testArbitraryChordPressesEveryKeyAndReleasesInReverseOrder() {
        var events:[CGEvent]=[]
        let keyboard=KeyboardOutput(post:{events.append($0)})
        XCTAssertEqual(keyboard.send(keys:[55,0,1,2,3]),.success)
        XCTAssertEqual(events.map(KeyboardEventObservation.code),[55,0,1,2,3,3,2,1,0,55])
        XCTAssertEqual(events.map(\.type),[.flagsChanged,.keyDown,.keyDown,.keyDown,.keyDown,
                                           .keyUp,.keyUp,.keyUp,.keyUp,.flagsChanged])
        XCTAssertTrue(events.prefix(9).allSatisfy {$0.flags.contains(.maskCommand)})
        XCTAssertEqual(events.last?.flags,[])
        XCTAssertTrue(keyboard.ready)
    }
    func testChordFailureOnlyReleasesPossiblyPressedKeys() {
        enum Fault:Error {case injected}
        var events:[CGEvent]=[],failed=false
        let keyboard=KeyboardOutput(post:{event in
            events.append(event)
            if !failed,events.count == 3 {failed=true;throw Fault.injected}
        })
        XCTAssertNotEqual(keyboard.send(keys:[55,0,1,2]),.success)
        XCTAssertEqual(events.prefix(3).map(KeyboardEventObservation.code),[55,0,1])
        XCTAssertEqual(events.dropFirst(3).map(KeyboardEventObservation.code),[1,0,55])
        XCTAssertTrue(events.dropFirst(3).allSatisfy { $0.type == .keyUp || $0.type == .flagsChanged })
        XCTAssertTrue(keyboard.ready)
    }
    func testChordPressesModifiersBeforeOrdinaryKeysRegardlessOfSelectionOrder() {
        var events:[CGEvent]=[]
        let keyboard=KeyboardOutput(post:{events.append($0)})
        XCTAssertEqual(keyboard.send(keys:[0,55]),.success)
        XCTAssertEqual(events.map(KeyboardEventObservation.code),[55,0,0,55])
        XCTAssertEqual(events.map(\.flags),[.maskCommand,.maskCommand,.maskCommand,[]])
    }
    func testSingleKeyHoldKeepsDownUntilReleaseAndFlushCleansUp() {
        var events:[CGEvent]=[]
        let keyboard=KeyboardOutput(post:{events.append($0)})
        XCTAssertEqual(keyboard.hold(owner:"cross",code:55,pressed:true),.success)
        XCTAssertEqual(events.count,1)
        XCTAssertEqual(events[0].type,.flagsChanged)
        XCTAssertEqual(events[0].flags,.maskCommand)
        XCTAssertEqual(keyboard.send(code:0),.success)
        XCTAssertEqual(events.count,3)
        XCTAssertEqual(keyboard.holdOwners,["cross"])
        XCTAssertEqual(keyboard.hold(owner:"cross",pressed:false),.success)
        XCTAssertEqual(events.last?.type,.flagsChanged)
        XCTAssertEqual(events.last?.flags,[])
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertNotEqual(keyboard.hold(owner:"blocked",code:0,pressed:true,checkTarget:{false}),.success)
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertEqual(keyboard.hold(owner:"touchpadHold",code:63,pressed:true),.success)
        keyboard.flush()
        XCTAssertTrue(keyboard.holdOwners.isEmpty)
        XCTAssertEqual(events.last?.type,.flagsChanged)
        XCTAssertEqual(events.last?.flags,[])
    }
    func testMenuTextIsOneCompleteUnicodePair() {
        for (symbol,text): (KeyboardOutput.Symbol,String) in [(.slash," /"),(.at," @")] {
            var events:[CGEvent]=[]
            let sender=KeyboardOutput(post:{events.append($0)})
            XCTAssertEqual(sender.send(symbol),.success)
            XCTAssertEqual(events.count,2)
            XCTAssertEqual(events.map(\.type),[.keyDown,.keyUp])
            XCTAssertEqual(unicode(events[0]),Array(text.utf16))
            XCTAssertTrue(unicode(events[1]).isEmpty)
            XCTAssertEqual(events.map(\.flags),[[],[]])
        }
    }
    func testConfirmReturnAndShiftReturnHaveOnePairAndCleanRelease() {
        for shift in [false,true] {
            var events:[CGEvent]=[]
            let k=KeyboardOutput(post:{events.append($0)})
            XCTAssertEqual(shift ? k.send(code:36,flags:.maskShift):k.confirmReturn(checkTarget:{true}),.success)
            k.flush();k.flush()
            XCTAssertEqual(events.map(KeyboardEventObservation.code),[36,36])
            XCTAssertEqual(events.map(\.type),[.keyDown,.keyUp])
            XCTAssertEqual(events.map(\.flags),[shift ? .maskShift:[],[]])
            XCTAssertTrue(unicode(events[1]).isEmpty)
        }
    }
    func testReturnConstructionAndEveryPostFailureOnlyRetriesCleanUp() {
        for shift in [false,true] {
            for failAt in 0..<2 {
                var created=0,events:[CGEvent]=[],hit=false
                let k=KeyboardOutput(create:{code,down in
                    defer {created += 1};if created==failAt {hit=true;return nil}
                    return CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
                },post:{events.append($0)})
                XCTAssertNotEqual(shift ? k.send(code:36,flags:.maskShift):k.confirmReturn(checkTarget:{true}),.success)
                XCTAssertTrue(hit);k.flush();XCTAssertTrue(events.isEmpty)
                for delivered in [false,true] {
                    var attempts:[CGEvent]=[],accepted:[CGEvent]=[],fired=false
                    let sender=KeyboardOutput(post:{e in
                        attempts.append(e)
                        if !fired,attempts.count==failAt+1 {
                            fired=true;if delivered {accepted.append(e)};throw Failure.injected
                        }
                        accepted.append(e)
                    })
                    XCTAssertNotEqual(shift ? sender.send(code:36,flags:.maskShift):sender.confirmReturn(checkTarget:{true}),.success)
                    XCTAssertTrue(fired)
                    let boundary=attempts.count;sender.flush();sender.flush()
                    XCTAssertTrue(attempts.dropFirst(boundary).allSatisfy(KeyboardEventObservation.isRelease))
                    XCTAssertEqual(attempts.filter {$0.type == .keyDown}.count,1)
                    XCTAssertLessThanOrEqual(accepted.filter {$0.type == .keyDown}.count,1)
                    XCTAssertTrue(attempts.filter {$0.type == .keyUp}.allSatisfy {$0.flags == []})
                    XCTAssertTrue(sender.ready)
                }
            }
        }
    }
    func testReturnPersistentReleaseFailureBlocksNewBusinessUntilRecovery() {
        for shift in [false,true] {
            var events:[CGEvent]=[],fail=true
            let k=KeyboardOutput(post:{e in events.append(e);if fail,e.type == .keyUp {throw Failure.injected}})
            XCTAssertNotEqual(shift ? k.send(code:36,flags:.maskShift):k.confirmReturn(checkTarget:{true}),.success)
            XCTAssertTrue(k.cleanupFailed)
            XCTAssertNotEqual(k.send(.copy),.success);XCTAssertNotEqual(k.beginSwitch(),.success)
            XCTAssertEqual(events.filter {$0.type == .keyDown}.map(KeyboardEventObservation.code),[36])
            fail=false;k.flush();XCTAssertTrue(k.ready)
            XCTAssertEqual(events.last?.flags,[]);XCTAssertEqual(k.send(.copy),.success)
        }
        var events:[CGEvent]=[];let k=KeyboardOutput(post:{events.append($0)})
        XCTAssertNotEqual(k.confirmReturn(checkTarget:{false}),.success);XCTAssertTrue(events.isEmpty)
        k.dryRun=true;XCTAssertEqual(k.confirmReturn(checkTarget:{true}),.dryRun);XCTAssertTrue(events.isEmpty)
    }
    func testFailedTabReleaseStillAttemptsCommandUpAndNeverReplaysDown() {
        var events:[CGEvent]=[],fail=false,fired=0
        let keyboard=KeyboardOutput(post:{ e in
            events.append(e)
            if fail && KeyboardEventObservation.code(e)==48 && e.type == .keyUp {
                fired += 1; throw Failure.injected
            }
        })
        XCTAssertEqual(keyboard.beginSwitch(),.success)
        fail=true
        XCTAssertNotEqual(keyboard.stepSwitch(left:false),.success)
        XCTAssertGreaterThan(fired,0)
        XCTAssertFalse(KeyboardEventObservation.commandHeld(events))
        let boundary=events.count
        keyboard.flush()
        XCTAssertTrue(events.dropFirst(boundary).allSatisfy { KeyboardEventObservation.isRelease($0) })
        XCTAssertTrue(keyboard.cleanupFailed)
        fail=false; keyboard.flush(); XCTAssertTrue(keyboard.ready)
    }
    func testStepAndEscapeConstructionFaultsActuallyFireBeforeCommandRelease() {
        for action in 0..<3 {
            for failAt in 0..<2 {
                var events:[CGEvent]=[],inject=false,created=0,fired=false
                let k=KeyboardOutput(create:{code,down in
                    if inject {
                        defer {created += 1}
                        if created==failAt {fired=true;return nil}
                    }
                    return CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
                },post:{events.append($0)})
                XCTAssertEqual(k.beginSwitch(),.success);inject=true
                let boundary=events.count
                let result=action==2 ? k.finishSwitch(cancel:true):k.stepSwitch(left:action==0)
                XCTAssertTrue(fired);XCTAssertNotEqual(result,.success)
                XCTAssertEqual(events.dropFirst(boundary).map{$0.getIntegerValueField(.keyboardEventKeycode)},[55])
                XCTAssertEqual(events.last?.type,.flagsChanged);XCTAssertEqual(events.last?.flags,[])
                k.flush();XCTAssertEqual(events.count,boundary+1)
                XCTAssertEqual(k.send(.copy),.success)
            }
        }
    }

    func testSymbolAndTapConstructionFaultsNeverPostAnyDown() {
        for action in 0..<3 {
            for failAt in 0..<2 {
                var created=0,posted:[CGEvent]=[],fired=false
                let k=KeyboardOutput(create:{code,down in
                    defer {created += 1};if created==failAt {fired=true;return nil}
                    return CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
                },post:{posted.append($0)})
                let result=action==2 ? k.send(code:48,flags:.maskCommand):k.send(action==0 ? .slash:.at)
                XCTAssertTrue(fired);XCTAssertNotEqual(result,.success);k.flush();XCTAssertTrue(posted.isEmpty)
            }
        }
    }
    func testSymbolsUseCompleteUnicodeWithCleanRelease() {
        for (symbol,code,text,flags): (KeyboardOutput.Symbol,Int64,String,CGEventFlags) in [(.slash,0," /",[]),(.at,0," @",[])] {
            var events:[CGEvent]=[];let k=KeyboardOutput(post:{events.append($0)})
            XCTAssertEqual(k.send(symbol),.success)
            XCTAssertEqual(events.map{$0.getIntegerValueField(.keyboardEventKeycode)},[code,code])
            XCTAssertEqual(events.map(\.type),[.keyDown,.keyUp])
            XCTAssertEqual(events.map(\.flags),[flags,[]])
            XCTAssertEqual(unicode(events[0]),Array(text.utf16));XCTAssertTrue(unicode(events[1]).isEmpty)
        }
    }

    func testConfiguredMenuTextAndCancelledTargetNeverSplitOrReplay() {
        let c=ConfigFixture.value(#""slashText":"/","atText":" @ab""#)
        for (symbol,text):(KeyboardOutput.Symbol,String) in [(.slash,"/"),(.at," @ab")] {
            for cancel in [false,true] {
                var events:[CGEvent]=[],checked=0
                let k=KeyboardOutput(configuration:c,post:{events.append($0)})
                let result=k.send(symbol,checkTarget:{checked += 1;return !cancel})
                XCTAssertEqual(checked,1)
                if cancel {XCTAssertNotEqual(result,.success);XCTAssertTrue(events.isEmpty)}
                else {XCTAssertEqual(result,.success);XCTAssertEqual(events.count,2);XCTAssertEqual(unicode(events[0]),Array(text.utf16));XCTAssertTrue(unicode(events[1]).isEmpty)}
                k.flush();XCTAssertEqual(events.count,cancel ? 0:2)
            }
        }
        for symbol:KeyboardOutput.Symbol in [.slash,.at] {for failAt in [1,2] {for delivered in [false,true] {
            var attempts:[CGEvent]=[],accepted:[CGEvent]=[],fired=false
            let k=KeyboardOutput(post:{e in
                attempts.append(e)
                if attempts.count==failAt,!fired {fired=true;if delivered {accepted.append(e)};throw Failure.injected}
                accepted.append(e)
            })
            XCTAssertNotEqual(k.send(symbol),.success);XCTAssertTrue(fired)
            k.flush();k.flush()
            XCTAssertEqual(attempts.filter{$0.type == .keyDown}.count,1)
            XCTAssertTrue(attempts.dropFirst().allSatisfy{$0.type == .keyUp && unicode($0).isEmpty})
            XCTAssertLessThanOrEqual(accepted.filter{$0.type == .keyDown}.count,1)
        }}}
    }

    func testSwitcherOwnsCommandAcrossStepsAndReleasesExactlyOnce() {
        var events:[CGEvent]=[];let k=KeyboardOutput(post:{events.append($0)})
        XCTAssertEqual(k.beginSwitch(),.success)
        XCTAssertNotEqual(k.send(.paste),.success)
        XCTAssertEqual(k.stepSwitch(left:true),.success)
        XCTAssertEqual(k.stepSwitch(left:false),.success)
        XCTAssertEqual(k.finishSwitch(cancel:false),.success)
        k.flush();k.flush()
        XCTAssertEqual(events.map{$0.getIntegerValueField(.keyboardEventKeycode)},[55,48,48,48,48,48,48,55])
        XCTAssertEqual(events.map(\.flags),[.maskCommand,.maskCommand,.maskCommand,[.maskCommand,.maskShift],.maskCommand,.maskCommand,.maskCommand,[]])
        XCTAssertEqual(events.last?.type,.flagsChanged);XCTAssertEqual(events.last?.flags,[])
    }

    func testSwitcherConstructionFailuresNeverStrandCommand() {
        for fail in 0..<4 {
            var calls=0,events:[CGEvent]=[]
            let k=KeyboardOutput(create:{code,down in
                defer { calls += 1 };return calls==fail ? nil:CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
            },post:{events.append($0)})
            XCTAssertNotEqual(k.beginSwitch(),.success);XCTAssertTrue(events.isEmpty)
            k.flush();XCTAssertTrue(events.isEmpty)
        }
        for cancel in [false,true] {
            var failing=false;var events:[CGEvent]=[]
            let k=KeyboardOutput(create:{code,down in failing ? nil:CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)},post:{events.append($0)})
            XCTAssertEqual(k.beginSwitch(),.success);failing=true
            _=k.stepSwitch(left:true);_=k.finishSwitch(cancel:cancel);k.flush()
            XCTAssertEqual(events.last?.getIntegerValueField(.keyboardEventKeycode),55)
            XCTAssertEqual(events.last?.type,.flagsChanged);XCTAssertEqual(events.last?.flags,[])
        }
    }

    func testEachSwitcherPostFailureRetainsOnlyReleaseResponsibility() {
        for phase in [0,1,2] {
            for failAt in 0..<(phase==0 ? 3:phase==1 ? 2:3) {
                for mayHaveDelivered in [false,true] {
                    var events:[CGEvent]=[],calls=0,inject=false,failed=false
                    let k=KeyboardOutput(post:{e in
                        if inject { defer { calls += 1 }
                            if calls==failAt && !failed {
                                failed=true;if mayHaveDelivered { events.append(e) };throw Failure.injected
                            }
                        }
                        events.append(e)
                    })
                    if phase>0 { XCTAssertEqual(k.beginSwitch(),.success) }
                    inject=true
                    let result=phase==0 ? k.beginSwitch():phase==1 ? k.stepSwitch(left:true):k.finishSwitch(cancel:true)
                    XCTAssertNotEqual(result,.success);XCTAssertTrue(failed,"fault must actually fire")
                    k.flush();_=k.finishSwitch(cancel:false);k.flush()
                    XCTAssertFalse(k.cleanupFailed)
                    XCTAssertEqual(events.last?.type,.flagsChanged);XCTAssertEqual(events.last?.flags,[])
                    XCTAssertEqual(events.last?.getIntegerValueField(.keyboardEventKeycode),55)
                    XCTAssertEqual(events.last?.flags,[])
                }
            }
        }
    }

    func testRepeatedReleaseFailureRejectsEveryNewDownUntilExplicitRecovery() {
        for ordinaryKeyFails in [false,true] {
            var events:[CGEvent]=[],fail=false,releaseFailures=0
            let k=KeyboardOutput(post:{e in
                events.append(e)
                if fail && KeyboardEventObservation.isRelease(e) && (ordinaryKeyFails || KeyboardEventObservation.code(e)==55) { releaseFailures += 1;throw Failure.injected }
            })
            XCTAssertEqual(k.beginSwitch(),.success);fail=true
            if ordinaryKeyFails { XCTAssertNotEqual(k.stepSwitch(left:false),.success) }
            _=k.finishSwitch(cancel:true)
            XCTAssertTrue(k.cleanupFailed);XCTAssertGreaterThan(releaseFailures,0)
            let boundary=events.count
            XCTAssertNotEqual(k.send(.paste),.success)
            XCTAssertNotEqual(k.send(.slash),.success)
            XCTAssertNotEqual(k.send(code:36),.success)
            XCTAssertNotEqual(k.send(text:"hello",checkTarget:{true}),.success)
            XCTAssertNotEqual(k.beginSwitch(),.success)
            XCTAssertNotEqual(k.stepSwitch(left:true),.success)
            _=k.finishSwitch(cancel:true);k.flush()
            XCTAssertTrue(events.dropFirst(boundary).allSatisfy{KeyboardEventObservation.isRelease($0)})
            XCTAssertFalse(events.dropFirst(boundary).contains{KeyboardEventObservation.isDown($0)})
            fail=false;k.flush();XCTAssertFalse(k.cleanupFailed)
            let count=events.count;k.flush();XCTAssertEqual(events.count,count)
            XCTAssertEqual(k.send(.paste),.success)
        }
    }

    func testCancelEscapeFailureStillReleasesAndDryRunNeverOwns() {
        for fail in [true,false] {
            var events:[CGEvent]=[]
            let k=KeyboardOutput(post:{e in events.append(e);if fail && e.getIntegerValueField(.keyboardEventKeycode)==53 {throw Failure.injected} })
            XCTAssertEqual(k.beginSwitch(),.success);_=k.finishSwitch(cancel:true)
            XCTAssertEqual(events.last?.getIntegerValueField(.keyboardEventKeycode),55)
            XCTAssertEqual(events.last?.flags,[])
            XCTAssertFalse(events.contains{$0.getIntegerValueField(.keyboardEventKeycode)==56})
        }
        var events:[CGEvent]=[];let k=KeyboardOutput(post:{events.append($0)});k.dryRun=true
        XCTAssertEqual(k.beginSwitch(),.dryRun);_=k.stepSwitch(left:true);_=k.finishSwitch(cancel:true);k.flush()
        XCTAssertTrue(events.isEmpty);k.dryRun=false;XCTAssertEqual(k.send(.copy),.success)
    }
    enum Failure: Error { case injected }
    func testShortcutsHaveExactDownFlagsAndEmptyUpFlags() {
        let cases: [(KeyboardOutput.Shortcut, Int64, CGEventFlags)] = [
            (.paste,9,.maskCommand),(.copy,8,.maskCommand),(.undo,6,.maskCommand),(.selectAll,0,.maskCommand),
            (.redo,6,[.maskCommand,.maskShift]),(.cut,7,.maskCommand),(.save,1,.maskCommand),(.interrupt,8,.maskControl),
            (.zoomIn,24,.maskCommand),(.zoomOut,27,.maskCommand),(.reset,29,.maskCommand)]
        for (shortcut, code, flags) in cases {
            var posted: [CGEvent] = []
            let sender = KeyboardOutput(post: { posted.append($0) })
            XCTAssertEqual(sender.send(shortcut), .success)
            let plan=Configuration.builtIn.macros[shortcut.rawValue]!
            let modifierCodes=plan.keys.dropLast().map {Int64($0)}
            XCTAssertEqual(posted.map { $0.getIntegerValueField(.keyboardEventKeycode) }, modifierCodes+[code,code]+Array(modifierCodes.reversed()))
            XCTAssertEqual(posted.filter {$0.type == .keyDown}.count,1)
            XCTAssertEqual(posted.filter {$0.type == .keyUp}.count,1)
            XCTAssertEqual(posted.first(where:{$0.type == .keyDown})?.flags,flags)
            XCTAssertEqual(posted.last?.flags,[])
            let count=posted.count
            sender.flush(); XCTAssertEqual(posted.count,count)
        }
    }
    private func unicode(_ event: CGEvent) -> [UniChar] {
        var units = [UniChar](repeating: 0, count: 1024); var length = 0
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        return Array(units.prefix(length))
    }
    func testUnicodeRoundTripBoundariesAndNoReturnOrRepeatOnUp() {
        for text in ["/help", "@中文", String(repeating:"a", count:19)+"😀尾", String(repeating:"😀",count:256)] {
            var posted: [CGEvent] = []; let sender=KeyboardOutput(post: { posted.append($0) })
            XCTAssertEqual(sender.send(text: text, checkTarget: { true }), .success)
            let downs = posted.filter { $0.type == .keyDown }
            XCTAssertEqual(downs.flatMap(unicode), Array(text.utf16))
            for event in posted {
                XCTAssertEqual(event.flags, [])
                XCTAssertNotEqual(event.getIntegerValueField(.keyboardEventKeycode), 36)
                let units=unicode(event); XCTAssertLessThanOrEqual(units.count,20)
                if event.type == .keyUp { XCTAssertTrue(units.isEmpty) }
                if let last=units.last { XCTAssertFalse((0xD800...0xDBFF).contains(last)) }
            }
        }
    }
    func testInvalidTextConstructionFailureAndDryRunNeverSucceed() {
        for text in ["", "a\nb", "\r", "\t", "\u{7f}", String(repeating:"a",count:513)] {
            var posted=0; let s=KeyboardOutput(post: { _ in posted += 1 })
            XCTAssertNotEqual(s.send(text:text,checkTarget:{true}),.success); XCTAssertEqual(posted,0)
        }
        for failedCreation in 0..<6 {
            var created=0; var posted=0
            let s=KeyboardOutput(create: { code,down in
                defer { created += 1 }; return created == failedCreation ? nil : CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
            },post:{ _ in posted += 1 })
            XCTAssertNotEqual(s.send(text:String(repeating:"x",count:50),checkTarget:{true}),.success)
            XCTAssertEqual(posted,0)
        }
        var posted=0; let s=KeyboardOutput(post:{ _ in posted += 1 }); s.dryRun=true
        XCTAssertEqual(s.send(.paste),.dryRun); XCTAssertEqual(posted,0)
    }
    func testPartialFailureAndTargetChangeReleaseAndStopWithoutRetry() {
        for failAt in 0..<6 {
            var attempts=0; var posted:[CGEvent]=[]
            let s=KeyboardOutput(post: { event in
                defer { attempts += 1 }; if attempts == failAt { throw Failure.injected }; posted.append(event)
            })
            XCTAssertNotEqual(s.send(text:String(repeating:"x",count:50),checkTarget:{true}),.success)
            XCTAssertLessThanOrEqual(posted.filter { $0.type == .keyDown }.count,3)
            if posted.last?.type == .keyDown { XCTFail("unreleased key") }
            XCTAssertTrue(posted.filter { $0.type == .keyUp }.allSatisfy { $0.flags.isEmpty })
        }
        var checks=0; var posted:[CGEvent]=[]
        let s=KeyboardOutput(post:{ posted.append($0) })
        XCTAssertNotEqual(s.send(text:String(repeating:"x",count:50),checkTarget:{ checks += 1; return checks < 3 }),.success)
        XCTAssertEqual(posted.count,4); XCTAssertEqual(posted.last?.type,.keyUp)
    }
}
final class ConfiguredKeyboardTests: XCTestCase {
    func testConfiguredPlanAndFailureOnlyRetriesCleanRelease() {
        enum Fault:Error {case injected}
        let c=ConfigFixture.value(#""macros":{"copy":{"keyCodes":[55,56,58,59,12]}}"#)
        for delivered in [false,true] {
            var events:[CGEvent]=[],fail=true,hits=0
            let k=KeyboardOutput(configuration:c,post:{ e in
                if e.type == .keyUp && fail {hits += 1;if delivered {events.append(e)};throw Fault.injected}
                events.append(e)
            })
            XCTAssertNotEqual(k.send(.copy),.success); XCTAssertGreaterThan(hits,0)
            XCTAssertEqual(events.filter {$0.type == .keyDown}.count,1)
            XCTAssertEqual(KeyboardEventObservation.code(events[0]),55)
            XCTAssertEqual(events.first(where:{$0.type == .keyDown})?.flags,[.maskCommand,.maskShift,.maskAlternate,.maskControl])
            XCTAssertNotEqual(k.send(.paste),.success)
            fail=false;k.flush()
            XCTAssertEqual(events.filter {$0.type == .keyDown}.count,1)
            XCTAssertEqual(events.last?.flags,[])
            XCTAssertEqual(k.send(.copy),.success)
        }
    }
}
