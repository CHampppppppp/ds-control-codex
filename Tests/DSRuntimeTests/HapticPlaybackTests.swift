import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

private final class HapticRig {
    let clock = ConnectionClock()
    var frames: [(Double,HapticFrame)] = []
    var failWrites = false
    var onWrite: (() -> Void)?
    var playback: HapticPlayback!
    init(gapMS: Double = 60, sendDelayMS: Double = 900,
         startDelayMS: Double = 0, stopDelayMS: Double = 0,
         motorPlayer: HapticMotorPlayer? = nil, rumbleScale: Double = 1) {
        playback = HapticPlayback(scheduler:clock.scheduler,gapMS:gapMS,sendDelayMS:sendDelayMS,
            startDelayMS:startDelayMS,stopDelayMS:stopDelayMS,motorPlayer:motorPlayer,rumbleScale:rumbleScale,write:{ [weak self] frame in
                guard let self else { return false }
                frames.append((clock.now,frame)); onWrite?(); return !failWrites
            })
        playback.resume(enabled:true)
    }
    var last: HapticFrame { frames.last!.1 }
    var motors: [UInt8] { [last.strong,last.weak] }
    var silent: Bool { last.strong == 0 && last.weak == 0 }
    deinit { playback.suspend() }
}

final class HapticPlaybackTests: XCTestCase {
    func testImmediateSpeechRequestsMotorSynchronouslyAndKeepsOrdinaryDelay() {
        for immediate in [false,true] {
            var names:[String]=[]
            let player=HapticMotorPlayer(play:{names.append($0.name);return 100},stop:{})
            let r=HapticRig(startDelayMS:200,motorPlayer:player)
            _=r.playback.beginSpeech(immediate:immediate)
            XCTAssertEqual(names,immediate ? ["speech-enter"]:[])
            r.clock.advance(0.2)
            XCTAssertEqual(names,["speech-enter"])
        }
        let r=HapticRig(startDelayMS:200)
        r.playback.setHapticsEnabled(false)
        _=r.playback.beginSpeech(immediate:true)
        XCTAssertTrue(r.silent)
        r.clock.advance(1);XCTAssertTrue(r.silent)
    }
    func testClickKeepsCurrentInteractionAndOldCleanupCannotEndReplacement() throws {
        let r=HapticRig()
        let old=PressureInteraction.Token(connection:UUID(),generation:1,arm:1)
        let current=PressureInteraction.Token(connection:old.connection,generation:1,arm:2)
        XCTAssertTrue(r.playback.setInteraction(.init(token:old)))
        let wall=r.last.right
        XCTAssertTrue(try r.playback.play(named:"click"))
        XCTAssertEqual(r.motors,[80,130]);XCTAssertEqual(r.last.right,wall)
        r.clock.advance(0.0349);XCTAssertFalse(r.silent);XCTAssertEqual(r.last.right,wall)
        r.clock.advance(0.0002);XCTAssertTrue(r.silent);XCTAssertEqual(r.last.right,wall)
        XCTAssertTrue(r.playback.setInteraction(.init(token:current)))
        r.playback.clearInteraction(old)
        XCTAssertTrue(r.playback.ownsInteraction(current));XCTAssertEqual(r.last.right,wall)
        r.clock.advance(1);XCTAssertEqual(r.last.right,wall)
        r.playback.clearInteraction(current);XCTAssertEqual(r.last.right,Array(repeating:0,count:11))
    }
    func testAgentNamedPlaybackRequiresIdleAndCancellationOnlyOwnsItsToken() throws {
        let r = HapticRig(), a = UUID(), b = UUID()
        XCTAssertFalse(try r.playback.playAgent(named: "confirm-wall", token: a))
        XCTAssertTrue(try r.playback.playAgent(named: "agent-approval", token: a))
        r.clock.advance(0.0351); XCTAssertEqual(r.motors, [82,173])
        let old = r.clock.jobs.map(\.action)
        XCTAssertTrue(try r.playback.playAgent(named: "agent-error", token: b))
        r.playback.cancelAgent(a); old.forEach { $0() }
        r.clock.advance(0.0201); XCTAssertEqual(r.motors, [75,2])
        XCTAssertTrue(try r.playback.play(named: "toggle-on", priority: .toggle))
        r.playback.cancelAgent(b); XCTAssertEqual(r.motors, [255,200])
        XCTAssertFalse(try r.playback.playAgent(named: "agent-done", token: UUID()))
        r.clock.advance(0.3)
        let speech = r.playback.beginSpeech()
        XCTAssertFalse(try r.playback.playAgent(named: "agent-error", token: UUID()))
        r.playback.endSpeech(session: speech)
        XCTAssertFalse(try r.playback.playAgent(named: "agent-error", token: UUID()))
        r.clock.advance(2)
        XCTAssertTrue(try r.playback.playAgent(named: "agent-done", token: UUID()))
    }

    func testAgentGCBackendUsesTableAndStopsWithoutCancellingNewOwner() throws {
        var names: [String] = [], stops = 0
        let player = HapticMotorPlayer(play: { names.append($0.name); return $0.pulses.map { $0.atMS + $0.durationMS }.max() },
                                       stop: { stops += 1 })
        let r = HapticRig(motorPlayer: player), a = UUID()
        XCTAssertTrue(try r.playback.playAgent(named: "agent-approval", token: a))
        XCTAssertEqual(names, ["agent-approval"])
        XCTAssertTrue(try r.playback.play(named: "macro-texture", priority: .layer))
        let boundary = stops
        r.playback.cancelAgent(a); XCTAssertEqual(stops, boundary)
        XCTAssertEqual(names, ["agent-approval", "macro-texture"])
    }

    func testNamedPlaybackUnknownNameAndTriggerLifetime() throws {
        let r=HapticRig()
        XCTAssertTrue(try r.playback.play(named:"click"))
        XCTAssertEqual(r.motors,[80,130]); r.clock.advance(0.035); XCTAssertTrue(r.silent)
        XCTAssertTrue(try r.playback.play(named:"recording-pulse",side:.right,durationMS:100))
        XCTAssertEqual(r.last.right,[0x26,252,3,0,0,0,0,0,0,8,0])
        let boundary=r.frames.count
        XCTAssertThrowsError(try r.playback.play(named:"missing"))
        XCTAssertEqual(r.frames.count,boundary)
        r.clock.advance(0.1); XCTAssertEqual(r.last.right,Array(repeating:0,count:11))
        XCTAssertEqual(r.clock.active,0)
    }

    func testExpectedHintStartsAtStopBudgetAndNeverSendsInput() {
        for (gap,delay,budget): (Double,Double,Double) in [(60,900,1.08),(10,20,0.05)] {
            let r=HapticRig(gapMS:gap,sendDelayMS:delay)
            let speech=r.playback.beginSpeech(); r.clock.advance(0.4)
            r.playback.endSpeech(session:speech)
            XCTAssertEqual(r.motors,[210,140])
            r.clock.advance(min(0.04,budget/2)); XCTAssertTrue(r.frames.allSatisfy{$0.0 < 0.4+budget || $0.1.strong != 70})
            r.clock.advance(budget-min(0.04,budget/2)-0.0001)
            XCTAssertFalse(r.frames.contains{$0.0 >= 0.4 && $0.1.strong == 70})
            r.clock.advance(0.0002)
            if budget > 0.14 { XCTAssertEqual(r.motors,[70,90]) }
            r.clock.advance(1)
            XCTAssertEqual(r.frames.filter{$0.0 >= 0.4 && $0.1.strong == 70}.count,1)
            XCTAssertTrue(r.silent); XCTAssertEqual(r.clock.active,0)
        }
    }

    func testWallPrecedenceRecomputesCurrentDemandAndSidesRemainIndependent() throws {
        let r=HapticRig(); let speech=r.playback.beginSpeech()
        XCTAssertEqual(r.last.right[0],0x26)
        try r.playback.setWall(named:"confirm-wall",side:.left,on:true)
        try r.playback.setWall(named:"confirm-wall",side:.right,on:true)
        XCTAssertEqual(r.last.left[0],0x25); XCTAssertEqual(r.last.right[0],0x25)
        try r.playback.setWall(named:"confirm-wall",side:.right,on:false)
        XCTAssertEqual(r.last.right[0],0x26); XCTAssertEqual(r.last.left[0],0x25)
        try r.playback.setWall(named:"damped-wall",side:.right,on:true)
        r.playback.endSpeech(session:speech)
        XCTAssertEqual(r.last.right[0],0x21); XCTAssertEqual(r.last.left[0],0x25)
        try r.playback.setWall(named:"damped-wall",side:.right,on:false)
        XCTAssertEqual(r.last.right,Array(repeating:0,count:11)); XCTAssertEqual(r.last.left[0],0x25)
    }

    /// PADUI v2: in the interface mode both triggers have a step near the front; a safety wall still wins.
    func testInterfaceModePutsAFrontStepOnBothTriggers() throws {
        let r=HapticRig(), step:[UInt8]=[0x25,0x0C,0,4,0,0,0,0,0,0,0]
        r.playback.padSections(true)
        XCTAssertEqual(r.last.left,step); XCTAssertEqual(r.last.right,step)
        try r.playback.setWall(named:"confirm-wall",side:.right,on:true)
        XCTAssertEqual(r.last.right[0],0x25); XCTAssertNotEqual(r.last.right,step); XCTAssertEqual(r.last.left,step)
        try r.playback.setWall(named:"confirm-wall",side:.right,on:false)
        XCTAssertEqual(r.last.right,step)
        r.playback.padSections(false)
        XCTAssertEqual(r.last.left,Array(repeating:0,count:11)); XCTAssertEqual(r.last.right,Array(repeating:0,count:11))
    }

    func testLateCallbacksAndOldStopCannotPolluteNewSpeech() {
        let r=HapticRig(startDelayMS:200,stopDelayMS:200)
        let old=r.playback.beginSpeech(); r.clock.advance(0.03); r.playback.endSpeech(session:old)
        let late=r.clock.jobs.map(\.action)
        let current=r.playback.beginSpeech(); r.clock.advance(0.2)
        let before=r.frames.count
        late.forEach{$0()}; r.playback.endSpeech(session:old)
        XCTAssertEqual(r.frames.count,before); XCTAssertEqual(r.last.right[0],0x26)
        r.clock.advance(2)
        XCTAssertFalse(r.frames.dropFirst(before).contains{$0.1.strong == 70 || $0.1.strong == 210})
        r.playback.endSpeech(session:current); r.clock.advance(2)
        XCTAssertEqual(r.frames.filter{$0.1.strong == 70}.count,1); XCTAssertEqual(r.clock.active,0)
    }

    func testPendingHintIsPlayedOnceAfterOwnReleaseAndNeverBuildsQueue() {
        let r=HapticRig(gapMS:0,sendDelayMS:50)
        let speech=r.playback.beginSpeech(); r.playback.endSpeech(session:speech)
        let due=r.clock.jobs.filter{abs($0.deadline-0.05)<0.00001}.map(\.action)
        XCTAssertFalse(due.isEmpty)
        r.clock.advance(0.051); due.forEach{$0()}; due.forEach{$0()}
        XCTAssertFalse(r.frames.contains{$0.1.strong == 70})
        r.clock.advance(0.0891); XCTAssertEqual(r.motors,[70,90])
        r.clock.advance(2)
        XCTAssertEqual(r.frames.filter{$0.1.strong == 70}.count,1)
        XCTAssertTrue(r.silent); XCTAssertEqual(r.clock.active,0)
    }

    func testPendingHintIsDiscardedByToggleNewSpeechOffOrSuspend() throws {
        for interruption in 0..<4 {
            let r=HapticRig(gapMS:0,sendDelayMS:50)
            let speech=r.playback.beginSpeech(); r.playback.endSpeech(session:speech); r.clock.advance(0.06)
            let old=r.clock.jobs.map(\.action)
            switch interruption {
            case 0: _=try r.playback.play(named:"toggle-on",priority:.toggle)
            case 1: _=r.playback.beginSpeech()
            case 2: r.playback.setEnabled(false)
            default: r.playback.suspend(); r.playback.resume(enabled:true)
            }
            let boundary=r.frames.count; old.forEach{$0()}
            XCTAssertEqual(r.frames.count,boundary,"late callback after interruption \(interruption)")
            r.clock.advance(2)
            XCTAssertFalse(r.frames.dropFirst(boundary).contains{$0.1.strong == 70})
            if interruption != 1 { XCTAssertEqual(r.clock.active,0) }
        }
    }

    func testPriorityAndSamePriorityReplacementDropOlderPatterns() throws {
        let r=HapticRig()
        XCTAssertTrue(try r.playback.play(named:"macro-texture",priority:.layer))
        XCTAssertEqual(r.motors,[130,35])
        let old=r.clock.jobs.map(\.action)
        XCTAssertTrue(try r.playback.play(named:"speech-estimated",priority:.layer))
        XCTAssertEqual(r.motors,[70,90]); let boundary=r.frames.count
        old.forEach{$0()}; XCTAssertEqual(r.frames.count,boundary)
        XCTAssertTrue(try r.playback.play(named:"toggle-on",priority:.toggle))
        XCTAssertFalse(try r.playback.play(named:"click",priority:.layer))
        XCTAssertEqual(r.motors,[255,200]); r.clock.advance(1)
        XCTAssertTrue(r.silent); XCTAssertEqual(r.clock.active,0)
        XCTAssertFalse(r.frames.dropFirst(boundary).contains{$0.1.strong == 80})
    }

    func testTotalOffIsImmediateAndLateVoiceStopCannotReplaceShutdownPattern() throws {
        let r=HapticRig(); let speech=r.playback.beginSpeech()
        try r.playback.setWall(named:"confirm-wall",side:.left,on:true)
        let late=r.clock.jobs.map(\.action)
        r.playback.setEnabled(false)
        XCTAssertEqual(r.last.left,Array(repeating:0,count:11))
        XCTAssertEqual(r.last.right,Array(repeating:0,count:11)); XCTAssertEqual(r.motors,[230,150])
        let boundary=r.frames.count
        r.playback.endSpeech(session:speech); late.forEach{$0()}
        XCTAssertEqual(r.frames.count,boundary)
        r.clock.advance(2); XCTAssertTrue(r.silent)
        XCTAssertTrue(r.frames.dropFirst(boundary).allSatisfy{[0,230].contains($0.1.strong)})
        r.playback.setEnabled(true,announce:false); r.clock.advance(2)
        XCTAssertTrue(r.silent); XCTAssertEqual(r.last.right[0],0)
    }

    func testDisabledHapticsPreserveWallButCancelVoiceTimers() throws {
        let r=HapticRig(); let speech=r.playback.beginSpeech(); r.playback.endSpeech(session:speech)
        r.playback.setHapticsEnabled(false)
        try r.playback.setWall(named:"confirm-wall",side:.left,on:true)
        r.clock.advance(2)
        XCTAssertTrue(r.silent); XCTAssertEqual(r.last.left[0],0x25); XCTAssertEqual(r.last.right[0],0)
        XCTAssertEqual(r.clock.active,0)
    }

    func testMotorScalingDoesNotChangeWallStrength() throws {
        let r=HapticRig(rumbleScale:0.5)
        XCTAssertTrue(try r.playback.play(named:"click")); XCTAssertEqual(r.motors,[40,65])
        try r.playback.setWall(named:"confirm-wall",side:.left,on:true)
        XCTAssertEqual(Array(r.last.left.prefix(4)),[0x25,72,0,7])
        r.clock.advance(0.04); XCTAssertTrue(r.silent)
        XCTAssertEqual(Array(r.last.left.prefix(4)),[0x25,72,0,7])
    }

    func testNonFiniteEstimateBudgetCannotLeaveAnEstimateTimer() {
        for bad in [Double.infinity,Double.nan] {
            let r=HapticRig(sendDelayMS:bad)
            let speech=r.playback.beginSpeech(); r.playback.endSpeech(session:speech)
            r.clock.advance(2)
            XCTAssertFalse(r.frames.contains{$0.1.strong == 70})
            XCTAssertTrue(r.silent); XCTAssertEqual(r.clock.active,0)
        }
    }

    func testMacroLayerEntryPlaysItsTextureAndBaseReturnIsSilent() {
        let r=HapticRig()
        r.playback.layerEntered(.macro); XCTAssertEqual(r.motors,[130,35]); r.clock.advance(0.2)
        let boundary=r.frames.count
        r.playback.layerEntered(.base); XCTAssertEqual(r.frames.count,boundary)
        r.clock.advance(0.2); XCTAssertTrue(r.silent)
        r.playback.setEnabled(false,announce:false)
        let disabled=r.frames.count
        r.playback.layerEntered(.macro)
        XCTAssertEqual(r.frames.count,disabled)
    }

    func testWriteFailureRevokesBeforeAnyLaterSchedulingAndResumeDoesNotReplay() {
        let r=HapticRig(); r.failWrites=true
        _=r.playback.beginSpeech(); let boundary=r.frames.count
        r.clock.advance(60)
        XCTAssertEqual(r.frames.count,boundary); XCTAssertEqual(r.clock.active,0)
        r.failWrites=false; r.playback.resume(enabled:true)
        XCTAssertTrue(r.silent); XCTAssertEqual(r.last.right[0],0)
        r.clock.advance(2); XCTAssertTrue(r.silent)
    }

    func testSynchronousSuspendDuringSuccessfulWriteCannotScheduleOldStack() {
        let r=HapticRig(); var revoked=false
        r.onWrite={
            if !revoked { revoked=true; r.playback.suspend() }
        }
        _=r.playback.beginSpeech(); XCTAssertTrue(revoked)
        let boundary=r.frames.count; r.clock.advance(2)
        XCTAssertEqual(r.frames.count,boundary); XCTAssertEqual(r.clock.active,0)
        r.onWrite=nil; r.playback.resume(enabled:true); XCTAssertTrue(r.silent)
    }

    func testGCMotorBoundaryIsStoppedOnPreemptionAndOffWithoutHIDDoublePlay() throws {
        var started:[String]=[], stopped=0
        let player=HapticMotorPlayer(play:{ preset in started.append(preset.name); return 300 },stop:{ stopped += 1 })
        let r=HapticRig(motorPlayer:player)
        let initialStops=stopped
        XCTAssertTrue(try r.playback.play(named:"macro-texture",priority:.layer))
        XCTAssertEqual(started,["macro-texture"]); XCTAssertTrue(r.silent)
        XCTAssertTrue(try r.playback.play(named:"toggle-on",priority:.toggle))
        XCTAssertGreaterThan(stopped,initialStops)
        r.playback.setEnabled(false,announce:false)
        let boundary=started.count, stopBoundary=stopped
        r.clock.advance(2); XCTAssertEqual(started.count,boundary)
        XCTAssertGreaterThan(stopBoundary,initialStops); XCTAssertTrue(r.silent)
        XCTAssertEqual(r.clock.active,0)
    }
}
