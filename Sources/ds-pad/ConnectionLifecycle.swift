// ConnectionLifecycle.swift — the App around DSRuntime's `ConnectionRuntime`: this Mac's feedback and front app, for its tests;
// the App's own connection is made by DSApp's PadSession.

import Foundation

extension ConnectionRuntime {
    convenience init(hid: HIDConnection, scheduler: ConnectionScheduler = .live, voice: DictationInput,
                     voiceButtonName: String, autoSend: Bool, desktop: Bool = true, useHIDLight: Bool = true,
                     onFeedback: @escaping ([DesktopInput.Output]) -> Void, notice: @escaping (String) -> Void = { print($0) },
                     configuration: Configuration = .builtIn, audio: BluetoothAudioRegion = .none) {
        let host = ConnectionHost(desk: Desktop.control, feedback: DualSenseHID.output, foreground: BundledForeground(),
                                  decoder: { PadMicDecoder() }, encoder: { PadSpeakerEncoder() },
                                  inputTimer: { HIDStats.enabled ? { HIDStats.shared.record(input: $0) } : nil })
        self.init(host: host, hid: hid, scheduler: scheduler, voice: voice, voiceButtonName: voiceButtonName, autoSend: autoSend,
                  desktop: desktop, useHIDLight: useHIDLight, onFeedback: onFeedback, notice: notice, configuration: configuration, audio: audio)
    }
}
