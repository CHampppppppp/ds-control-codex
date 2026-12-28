// DictationInput.swift — 按住说话：语音键的按下和松开、一次听写的先后（协调器一侧在 InputCoordinator+Voice.swift）

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL

/// Main-queue input lifetime; scheduler is the external Dispatch boundary.
package final class UsageInputLifecycle {
    package private(set) var accepting = true
    private let schedule: (Int, @escaping () -> Void) -> Void
    package init(schedule: @escaping (Int, @escaping () -> Void) -> Void = { delay, callback in
        _ = AppEngine.loop.schedule(after: Double(delay) / 1000, callback)
    }) { self.schedule = schedule }
    package func input(_ action: () -> Void) {
        guard accepting else { return }
        action()
    }
    package func after(milliseconds: Int, _ callback: @escaping () -> Void) {
        schedule(milliseconds) { [weak self] in
            guard self?.accepting == true else { return }
            callback()
        }
    }
    package func shutdown(release: () -> Void, drain: () -> Void) {
        guard accepting else { return }
        accepting = false
        release()
        drain()
    }
}

/// Keeps the chosen voice key stable until its release, including after a failed post.
package final class VoiceKeyOutput {
    package enum Error:Swift.Error {case unbound}
    private let plan:()->Configuration.KeyPlan?
    private let post:(Configuration.KeyPlan,Bool)throws->Void
    private var activePlan:Configuration.KeyPlan?
    package init(plan:@escaping ()->Configuration.KeyPlan?,post:@escaping (Configuration.KeyPlan,Bool)throws->Void) {
        self.plan=plan;self.post=post
    }
    package func send(_ pressed:Bool) throws {
        guard let selected=activePlan ?? plan() else {throw Error.unbound}
        if pressed {activePlan=selected}
        try post(selected,pressed)
        if !pressed {activePlan=nil}
    }
}

/// Touchpad holds one press; other voice buttons keep the original double-press sequence.
package final class DictationInput {
    private let coordinator:InputCoordinator
    private let lifecycle:UsageInputLifecycle
    private let gap:Int
    /// `dictation.sendDelayMs`; main keeps it current with the configuration in effect.
    package var sendDelay:Int
    private let postFn:(Bool)throws->Void
    private let configured:()->Bool
    /// How long what was said last is still on its way to the dictation program, in ms: its key stays down until then.
    package var tail:()->Int = {0}
    /// The release that waits for them.
    private var trailing:(()->Void)?
    private var tasks:ConnectionTasks?
    private var sequence=0
    package private(set) var held=false
    package private(set) var down=false
    private var releasePending=false
    private var singlePress=false
    package var busy: Bool { held || down || releasePending }
    package init(coordinator:InputCoordinator,lifecycle:UsageInputLifecycle,gap:Int,sendDelay:Int,
         configured:@escaping ()->Bool = {true},postFn:@escaping (Bool)throws->Void) {
        self.coordinator=coordinator;self.lifecycle=lifecycle;self.gap=gap;self.sendDelay=sendDelay;self.configured=configured;self.postFn=postFn
    }
    package func useScheduler(_ scheduler:ConnectionScheduler) {
        tasks?.cancel(); tasks=ConnectionTasks(scheduler)
    }
    private func after(milliseconds:Int,_ action:@escaping ()->Void) {
        if let tasks {
            tasks.add(Double(milliseconds)/1000) { [weak self] in self?.lifecycle.input(action) }
        } else { lifecycle.after(milliseconds:milliseconds,action) }
    }
    @discardableResult private func voiceKey(_ pressed:Bool,voiceOwner:UUID?=nil,beforePost:()->Bool = {true}) -> Bool {
        if pressed {
            guard lifecycle.accepting,coordinator.prepareVoice(at:AppEngine.clock.now,voiceOwner:voiceOwner),beforePost() else {return false}
        } else { _=coordinator.interrupt(at:AppEngine.clock.now) }
        // Retain uncertain ownership before invoking a potentially delivered event.
        if pressed {down=true;releasePending=true}
        let token=sequence
        do { try postFn(pressed);guard sequence==token else {return false};down=pressed;return true }
        catch {print("⚠️ 语音快捷键发送失败；释放状态未确认");return false}
    }
    @discardableResult package func start(at now:Double,voiceOwner:UUID?=nil,checkStart:()->Bool = {true}) -> Bool {
        guard configured(),lifecycle.accepting,!held,!releasePending,!down,checkStart() else {return false}
        guard coordinator.prepareVoice(at:now,voiceOwner:voiceOwner),checkStart() else {
            if !held && !down && !releasePending {coordinator.voiceReleased()}
            return false
        }
        tasks?.cancel()
        sequence += 1;let token=sequence;held=true;singlePress=voiceOwner != nil
        let sent=voiceKey(true,voiceOwner:voiceOwner,beforePost:checkStart)
        guard sequence==token else {return false}
        guard sent,held,checkStart() else {
            held=false;singlePress=false
            if down || releasePending {_=release()} else {coordinator.voiceReleased()}
            return false
        }
        if singlePress {return true}
        after(milliseconds:gap) { [weak self] in
            guard let self,self.sequence==token,self.held else {return}
            guard self.voiceKey(false) else {self.held=false;_=self.release();return}
            self.after(milliseconds:self.gap) { [weak self] in
                guard let self,self.sequence==token,self.held else {return}
                if !self.voiceKey(true) {self.held=false;_=self.release()}
            }
        }
        return true
    }
    package func stop(autoSend:Bool,at now:Double,retryRelease:Bool=false) {
        guard lifecycle.accepting,held else {return}
        tasks?.cancel()
        held=false;sequence += 1;let token=sequence
        let releaseFn={ [weak self] in
            guard let self,self.sequence==token else {return}
            self.trailing=nil
            guard self.release() else {
                if retryRelease {self.retryRelease(token:token,remaining:4)}
                return
            }
            if autoSend {
                self.after(milliseconds:self.sendDelay) { [weak self] in
                    guard let self,self.sequence==token,!self.held else {return}
                    _=self.coordinator.sendReturn(at:AppEngine.clock.now)
                }
            }
        }
        let usual=singlePress ? 0:gap*3,rest=tail();singlePress=false
        if rest>usual {
            trailing=releaseFn
            after(milliseconds:rest) { [weak self] in if self?.sequence==token {self?.releaseNow()} }
        } else if usual==0 {releaseFn()} else {after(milliseconds:usual,releaseFn)}
    }
    /// A press that comes while the key waits for the last words: it goes up at once, and the press does what it always does.
    /// True when one waited.
    @discardableResult package func releaseNow() -> Bool {
        guard let release=trailing else {return false}
        trailing=nil;tasks?.cancel();release();return true
    }
    private func retryRelease(token:Int,remaining:Int) {
        guard remaining>0 else {return}
        after(milliseconds:50) { [weak self] in
            guard let self,self.sequence==token,self.releasePending else {return}
            if !self.release() {self.retryRelease(token:token,remaining:remaining-1)}
        }
    }
    @discardableResult private func release() -> Bool {
        guard voiceKey(false) else {return false}
        releasePending=false;coordinator.voiceReleased();return true
    }
    @discardableResult package func shutdown() -> Bool {
        tasks?.cancel()
        held=false;singlePress=false;trailing=nil;sequence += 1
        if down || releasePending {_=release()}
        return !down && !releasePending
    }
}
