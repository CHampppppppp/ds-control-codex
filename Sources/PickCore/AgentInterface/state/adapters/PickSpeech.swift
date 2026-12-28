// PICK-AGENT (requirements 11 & 16): the spoken guidance, as the service sees it. The voice is the system's; the wiring
// gives it, and until then nothing is said.
import Foundation

package protocol AgentSpeechPlaying: AnyObject {
    var isSpeaking: Bool { get }
    func speak(_ text: String, language: String)
    func stop()
}

package final class NoAgentSpeech: AgentSpeechPlaying {
    package init() {}
    package var isSpeaking: Bool { false }
    package func speak(_ text: String, language: String) {}
    package func stop() {}
}
