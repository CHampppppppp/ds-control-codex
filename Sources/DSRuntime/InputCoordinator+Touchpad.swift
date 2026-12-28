// 触控板按下的输出：只在目标没变、协调器空闲时发键、文字和点击

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

extension InputCoordinator {
    /// Uses no AX and does not require Desktop.install for voice-only mode.
    package func touchpadTarget(physical:DesktopInput.Snapshot,desktop:Bool,preparing:Bool=false) -> Target? {
        guard available,sessionAvailable(),keyboard.ready,!session.outputBlocked,
              preparing || (!session.voiceBlocked && !physicalNeedsRelease) else {return nil}
        if desktop {
            let buttons=physical.actualButtons.union(sample.actualButtons)
            let locking=(physical.actualR3 ?? session.r3Held) && physical.actualR2 >= Float(Configuration.live.parameters.safeThreshold)
            guard active,session.state.enabled,!session.switching,!locking,!buttons.contains(.r1) else {return nil}
            // L1 is held for the Return guard, not for its layer: voice input may start and ends the guard.
            if !(touchDictates && session.guarding) {
                guard session.state.layer != .macro,!session.l1Pending,!session.interacting,!buttons.contains(.l1) else {return nil}
            }
        }
        return target()
    }
    /// Ends the Return guard without sending anything (voice input takes over).
    package func endGuard(at now:Double) {
        guard session.interacting else {return}
        process(session.cancelInteractions(),at:now);captured=nil
    }
    @discardableResult package func startTouchHold(key:Key,target expected:Target,desktop:Bool,
                                           physical:()->DesktopInput.Snapshot,valid:()->Bool) -> Bool {
        guard touchpadTarget(physical:physical(),desktop:desktop)==expected,valid() else {return false}
        if keyboard.holdOwners.isEmpty {holdTarget=expected;holdLayer=session.state.layer}
        guard holdTarget==expected else {return false}
        let epoch=outputEpoch
        let result=keyboard.hold(owner:"touchpadHold",key:key,pressed:true,checkTarget:{
            self.outputEpoch==epoch && self.touchpadTarget(physical:physical(),desktop:desktop)==expected && valid()
        })
        if case .failure(_,let message)=result {warn(message)}
        return result == .success
    }
    package func stopTouchHold() {
        let result=keyboard.hold(owner:"touchpadHold",pressed:false)
        if case .failure(_,let message)=result {warn(message)}
        if keyboard.holdOwners.isEmpty {holdTarget=nil;holdLayer=nil}
    }
    @discardableResult package func sendSpace(target expected:Target,desktop:Bool,physical:()->DesktopInput.Snapshot,
                                      valid:()->Bool) -> Bool {
        sendTouchKey(key:.space,target:expected,desktop:desktop,physical:physical,valid:valid)
    }
    @discardableResult package func sendTouchKey(key:Key,modifiers:KeyModifiers=[],target expected:Target,desktop:Bool,
                                        physical:()->DesktopInput.Snapshot,valid:()->Bool) -> Bool {
        let epoch=outputEpoch
        let result=keyboard.send(key:key,modifiers:modifiers,checkTarget:{
            let target=self.touchpadTarget(physical:physical(),desktop:desktop)
            return target==expected && self.outputEpoch==epoch && valid()
        })
        if case .failure(_,let message)=result {warn(message)}
        return result == .success
    }
    @discardableResult package func sendTouchKeys(_ keys:[Key],target expected:Target,desktop:Bool,
                                         physical:()->DesktopInput.Snapshot,valid:()->Bool) -> Bool {
        // 目标只在发送前核一次：发组合键途中键盘会暂时“未就绪”（修饰键还按着），不能再用就绪判断打断自己。
        guard touchpadTarget(physical:physical(),desktop:desktop)==expected else {return false}
        let epoch=outputEpoch
        let result=keyboard.send(chord:keys,checkTarget:{self.outputEpoch==epoch && valid()})
        if case .failure(_,let message)=result {warn(message)}
        return result == .success
    }
    @discardableResult package func sendTouchSymbol(_ symbol:KeyOutput.Symbol,target expected:Target,desktop:Bool,
                                           physical:()->DesktopInput.Snapshot,valid:()->Bool) -> Bool {
        let epoch=outputEpoch
        let result=keyboard.send(symbol,checkTarget:{
            let target=self.touchpadTarget(physical:physical(),desktop:desktop)
            return target==expected && self.outputEpoch==epoch && valid()
        })
        if case .failure(_,let message)=result {warn(message)}
        return result == .success
    }
    @discardableResult package func sendTouchText(_ text:String,target expected:Target,desktop:Bool,
                                          physical:()->DesktopInput.Snapshot,valid:()->Bool) -> Bool {
        let epoch=outputEpoch
        let result=keyboard.send(text:text,checkTarget:{
            self.touchpadTarget(physical:physical(),desktop:desktop)==expected && self.outputEpoch==epoch && valid()
        })
        if case .failure(_,let message)=result {warn(message)}
        return result == .success
    }
    @discardableResult package func sendTouchMouse(_ mouse:DesktopInput.Mouse,target expected:Target,desktop:Bool,
                                           physical:()->DesktopInput.Snapshot,valid:()->Bool) -> Bool {
        guard touchpadTarget(physical:physical(),desktop:desktop)==expected,valid() else {return false}
        let button:MouseButton = DeskOutput.button(mouse)
        guard !host.pointer().held(button) else {return false}
        let down=host.pointer().button(button,down:true)
        let firstUp=host.pointer().button(button,down:false)
        let up=firstUp || host.pointer().button(button,down:false)
        if !up {mouseCleanupFailed=true}
        if !down || !up {warn(L10n.t("app.input.touchpadClick.error"))}
        return down && up
    }
}
