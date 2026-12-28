// Speech to text with the recognizer Windows brings: nothing leaves the computer. Its Chinese is weak (XP-301, D7).
import CWinShim
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsSpeechToText: SpeechToText {
    private let engine: any EngineLoop
    /// One file after another: the recognizer is heavy.
    private let queue = DispatchQueue(label: "ds-control.speech-to-text", qos: .userInitiated)
    public init(engine: any EngineLoop) { self.engine = engine }

    /// Of the languages the App knows.
    public func languages() -> [String] { ["zh-CN", "en-US"].filter { ds5_speech_has(Self.number($0)) != 0 } }
    private static func number(_ language: String) -> UInt16 {
        UInt16(truncatingIfNeeded: LocaleNameToLCID(wide(language.replacingOccurrences(of: "_", with: "-")), DWORD(LOCALE_ALLOW_NEUTRAL_NAMES)))
    }

    public func transcribe(file: String, language: String, done: @escaping (SpeechToTextResult) -> Void) -> Cancellation {
        transcribe(file: file, language: language, heard: { _, _ in }, done: done)
    }
    /// `heard`: the text so far and the seconds it covers, on the engine.
    public func transcribe(file: String, language: String, heard: @escaping (String, Double) -> Void, done: @escaping (SpeechToTextResult) -> Void) -> Cancellation {
        final class Work: @unchecked Sendable {
            let ended = Lock(initialState: false)
            var parts: [String] = []
            var told: (String, Double) -> Void = { _, _ in }
        }
        let work = Work(), engine = engine
        nonisolated(unsafe) let heard = heard, done = done
        work.told = { text, seconds in engine.post { if !work.ended.withLock({ $0 }) { heard(text, seconds) } } }
        queue.async {
            let code = work.ended.withLock { $0 } ? 0 : ds5_speech_file(wide(file.replacingOccurrences(of: "/", with: "\\")), Self.number(language), { context, text, until in
                let work = Unmanaged<Work>.fromOpaque(context!).takeUnretainedValue()
                work.parts.append(String(decodingCString: text!, as: UTF16.self).trimmingCharacters(in: .whitespaces))
                work.told(work.parts.joined(separator: " "), Double(until) / 1e7)
                return work.ended.withLock { $0 } ? 0 : 1
            }, Unmanaged.passUnretained(work).toOpaque())
            let text = work.parts.joined(separator: " ")
            engine.post {
                guard !work.ended.withLock({ $0 }) else { return }
                done(code == 0 ? .text(text) : code == 1 ? .unavailable(language) : .failed("0x" + String(UInt32(bitPattern: code), radix: 16, uppercase: true)))
            }
        }
        return Cancellation { work.ended.withLock { $0 = true } }
    }
}
