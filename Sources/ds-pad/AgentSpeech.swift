// PICK-AGENT (requirements 11 & 16, design §3.2): optional spoken guidance via macOS `AVSpeechSynthesizer` in `guide`
// tier. Off by default (`agent.speech == false`); stopped immediately on every exit path (approve, deny, takeover,
// cancel, timeout, or app switch).

import AVFoundation
import Foundation

final class LiveAgentSpeech: AgentSpeechPlaying {
    private let synthesizer = AVSpeechSynthesizer()

    var isSpeaking: Bool {
        synthesizer.isSpeaking
    }

    func speak(_ text: String, language: String) {
        stop()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: trimmed)
        let voiceLang = language.hasPrefix("en") ? "en-US" : "zh-CN"
        utterance.voice = AVSpeechSynthesisVoice(language: voiceLang)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }
}
