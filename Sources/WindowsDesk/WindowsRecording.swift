// The notes' player, recognizer and encoder on Windows (XP-209, XP-210); the sound they record is
// WindowsControllerMicrophone.swift's.
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PlatformHost
import PlatformWindows

package final class WindowsNotePlayer: MemoPlaying {
    private var player: WindowsPlayer?, rate: Float = 1
    package var name: String?
    package init() {}
    package func play(_ audio: URL, name: String) throws {
        if self.name != name || player == nil {
            guard let samples = AudioDecoding.mono(audio, rate: Double(WAV.rate)) else { throw Assets.Failure.unreadable }
            player?.stop()
            player = WindowsPlayer(samples: samples, rate: Double(WAV.rate))
            player?.setRate(Double(rate))
            self.name = name
        }
        try player?.play()
    }
    package func setRate(_ rate: Float) { self.rate = min(max(rate, 0.5), 2); player?.setRate(Double(self.rate)) }
    package func pause() { player?.stop() }
    package func seek(_ seconds: Double) { player?.seek(seconds) }
    package func stop() { player?.stop(); player = nil; name = nil }
    package var status: Any {
        guard let player, let name else { return ["rate": rate] }
        return ["name": name, "rate": rate, "playing": player.playing, "position": (player.position * 1000).rounded() / 1000, "duration": player.duration] as [String: Any]
    }
}

extension IssueTracker {
    /// `gh` and `glab` as the user's terminal would start them: with the search path and proxies set for the user.
    static func runOnWindows(_ repository: MemoRepository, _ arguments: [String], _ input: Data?, _ directory: URL?, _ done: @escaping (Result<Data, Error>) -> Void) {
        let tool = repository.tool, runner = PlatformHost.processRunner
        guard runner.locate(tool, searchFirst: [], asInTerminal: true) != nil else {
            done(.failure(MemoError(L10n.t("app.issueTrackers.toolMissing.error", ["tool": tool])))); return
        }
        _ = runner.run(.init(command: tool, arguments: arguments, workingDirectory: directory?.path, asInTerminal: true, input: input, timeout: 120)) { result in
            if result.succeeded { done(.success(result.output)); return }
            let said = String(decoding: result.errorOutput.isEmpty ? result.output : result.errorOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            done(.failure(MemoError(said.isEmpty ? L10n.t("app.issueTrackers.toolFailed.error", ["tool": tool, "error": "\(result.ending)"]) : String(said.prefix(300)))))
        }
    }
}

/// A note's text, by the recognizer Windows brings. The recording is kept, so another one can hear it again.
struct WindowsTranscriber: Transcriber {
    private let system = WindowsSpeechToText(engine: AppEngine.loop)
    func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) {
        let stage = L10n.t("app.memo.transcribing.status"), file = audio.path
        progress(TranscribeProgress(stage: stage, fraction: nil))
        guard audio.pathExtension.lowercased() == "wav" else {
            // A saved note's recording is an m4a; the recognizer listens to WAV only.
            DispatchQueue.global(qos: .userInitiated).async {
                let plain = FileManager.default.temporaryDirectory.appendingPathComponent("ds-note-" + UUID().uuidString + ".wav")
                do {
                    guard let samples = AudioDecoding.mono(audio, rate: WorkshopAudio.rate) else { throw Assets.Failure.unreadable }
                    try WorkshopAudio.wav(samples).write(to: plain)
                } catch { AppEngine.loop.post { done(.failure(error)) }; return }
                AppEngine.loop.post {
                    listen(plain.path, seconds: Double(AudioDecoding.decoder.facts(plain)?.seconds ?? 1), stage: stage, progress: progress) {
                        try? FileManager.default.removeItem(at: plain); done($0)
                    }
                }
            }
            return
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file)[.size] as? NSNumber)?.doubleValue ?? 0
        listen(file, seconds: bytes / Double(WAV.rate * 2), stage: stage, progress: progress, done: done)
    }
    private func listen(_ file: String, seconds: Double, stage: String, progress: @escaping (TranscribeProgress) -> Void,
                        done: @escaping (Result<Transcript, Error>) -> Void) {
        let seconds = max(1, seconds)
        _ = system.transcribe(file: file, language: Configuration.live.dictation.memoLocale, heard: { text, until in
            progress(TranscribeProgress(stage: stage, fraction: min(1, until / seconds), text: text))
        }) { result in
            switch result {
            case .text(""): done(.failure(MemoError(L10n.t("app.memo.transcribe.empty.error"))))
            case .text(let text): done(.success(Transcript(text: text, engine: L10n.t("app.memo.engine.windows.name"))))
            case .unavailable: done(.failure(MemoError(L10n.t("app.memo.transcribe.language.error"))))
            case .failed(let code): done(.failure(MemoError(L10n.t("app.memo.transcribe.failed.error", ["error": code]))))
            }
        }
    }
}

enum WindowsNoteEncoder {
    /// The WAV goes once this has answered, so the m4a is read back first.
    static func m4a(_ wav: URL, _ m4a: URL, _ done: @escaping (Error?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var failure: Error?
            do {
                try WindowsMedia.m4a(wav, m4a)
                let said = AudioDecoding.decoder.facts(wav)?.seconds ?? 0, kept = AudioDecoding.decoder.facts(m4a)?.seconds ?? 0
                guard kept > 0, abs(said - kept) < 0.25 else { try? FileManager.default.removeItem(at: m4a); throw MemoError(L10n.t("app.memo.exportM4A.error")) }
            } catch { failure = error }
            AppEngine.loop.post { [failure] in done(failure) }
        }
    }
}

enum WindowsSoundFile {
    /// For the coils: both sides at 48 kHz; one channel goes to both.
    static func stereo(_ url: URL) throws -> (L: [Float], R: [Float]) {
        guard let facts = AudioDecoding.decoder.facts(url) else { throw Assets.Failure.unreadable }
        guard facts.seconds <= Assets.coilSeconds else { throw Assets.Failure.tooLong }
        guard let sides = AudioDecoding.decoder.channels(url)?.prefix(2).map({ AudioResampling.linear($0, from: facts.sampleRate, to: Assets.rate) }),
              let left = sides.first, let right = sides.last else { throw Assets.Failure.unreadable }
        return (left, right)
    }
}
