// DesktopVoice.swift — 语音键在 Mac 上造成什么事件（按住说话本身在 DSRuntime 的 DictationInput.swift）

import AppKit
import Foundation

extension Desktop {
    typealias VoiceKeyOutput = DSRuntime.VoiceKeyOutput
    typealias DictationInput = DSRuntime.DictationInput
}

extension VoiceKeyOutput {
    static let functionCode:CGKeyCode=63
    /// Nil for a key set on Windows that a Mac does not have: no key is sent, the dictation reports it could not.
    static func event(plan set:Configuration.KeyPlan,pressed:Bool,source:CGEventSource?) -> CGEvent? {
        guard let plan=set.onMac,let event=CGEvent(keyboardEventSource:source,virtualKey:plan.code,keyDown:pressed) else {return nil}
        var flags=plan.flags
        let modifier=KeyboardOutput.modifierFlag(for:plan.code)
        if let modifier {event.type = .flagsChanged;flags.insert(modifier)}
        event.flags=pressed ? flags:[]
        if !pressed && modifier == nil {
            var empty:UniChar=0
            event.keyboardSetUnicodeString(stringLength:0,unicodeString:&empty)
        }
        return event
    }
}
