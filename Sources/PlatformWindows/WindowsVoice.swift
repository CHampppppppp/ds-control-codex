// XP-304: reading aloud with the voices Windows brings (SAPI), for the Agent's spoken guidance. All calls on a thread
// of its own (the voice lives there); `isSpeaking` is kept here so asking never waits for that thread.
import CWinShim
import DSBase
import Foundation

public final class WindowsVoice: @unchecked Sendable {
    private let thread = WindowsTreeThread(name: "DS Control.voice")
    private let speaking = Lock(initialState: false)
    /// 0 to 100; tests read aloud at 0.
    public var volume: UInt16 = 100
    public init() {}

    public var isSpeaking: Bool { speaking.withLock { $0 } }

    /// `language` is a BCP 47 tag; Chinese unless it is English.
    public func speak(_ text: String, language: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return stop() }
        let id: UInt16 = language.hasPrefix("en") ? 0x409 : 0x804, volume = volume
        speaking.withLock { $0 = true }
        thread.async { [self] in
            let wide = Array(words.utf16) + [0]
            if wide.withUnsafeBufferPointer({ ds5_voice_speak($0.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: wchar_t.self) }, id, volume) }) != 0 {
                speaking.withLock { $0 = false }; return
            }
            watch()
        }
    }

    public func stop() {
        speaking.withLock { $0 = false }
        thread.async { ds5_voice_stop() }
    }

    private func watch() {
        guard ds5_voice_speaking() == 1 else { speaking.withLock { $0 = false }; return }
        thread.after(0.1) { [self] in watch() }
    }
}
