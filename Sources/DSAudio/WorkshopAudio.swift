// WorkshopAudio.swift — CFG-REMIND: Workshop's audio, as plain functions (tested without a microphone or a speaker).
//
// Everything is 48 kHz mono Float. The page never sees samples (a bridge message is about 1 MB): it gets a summary —
// per 10 ms the peak (0–127) and the RMS level (dBFS × 10) — and sends back an edit list of segments, which the App
// renders here.
//
// XP-110: shared (DSAudio). Files are read through PAL's `AudioDecode` (`AudioDecoding`, DSConfig) instead of
// AVAudioFile; on macOS that is the same AVFoundation call.

import DSConfig
import Foundation

package enum WorkshopAudio {
    package static let rate = 48_000.0
    /// One summary cell: 10 ms.
    package static let cell = 480
    /// The quietest RMS a cell reports, in dBFS × 10.
    package static let floor = -1000
    /// The ramp at every cut, in samples (2 ms): no click where two pieces meet. Not a fade the user sets.
    package static let ramp = 96

    /// A piece of a source, in seconds.
    package struct Segment: Equatable {
        package var source: String
        package var start: Double, end: Double
        /// The samples it takes from a source this long.
        package func range(in count: Int) -> Range<Int> {
            let a = max(0, min(count, Int((start * WorkshopAudio.rate).rounded())))
            let b = max(a, min(count, Int((end * WorkshopAudio.rate).rounded())))
            return a..<b
        }
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(source: String, start: Double, end: Double) {
            self.source = source; self.start = start; self.end = end
        }
    }

    package static func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int((seconds * rate).rounded())) }

    /// Peak (0–127) and RMS (dBFS × 10, at least `floor`) per 10 ms.
    package static func summary(_ samples: [Float]) -> (peak: [Int], rms: [Int]) {
        var peak: [Int] = [], rms: [Int] = []
        peak.reserveCapacity(samples.count / cell + 1); rms.reserveCapacity(samples.count / cell + 1)
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + cell)
            var top: Float = 0, sum: Float = 0
            for i in index..<end { let v = samples[i]; top = max(top, abs(v)); sum += v * v }
            peak.append(Int((min(1, top) * 127).rounded()))
            let level = sqrt(sum / Float(end - index))
            rms.append(level > 0 ? max(floor, Int((20 * log10(level) * 10).rounded())) : floor)
            index = end
        }
        return (peak, rms)
    }

    /// The edit list as one clip: the segments in order, each with a short ramp in and out.
    package static func render(_ segments: [Segment], sources: [String: [Float]]) throws -> [Float] {
        var out: [Float] = []
        for segment in segments {
            guard let source = sources[segment.source] else { throw WorkshopError(L10n.t("app.workshopAudio.sourceMissing.error", ["source": segment.source])) }
            let range = segment.range(in: source.count)
            var piece = Array(source[range])
            let n = min(ramp, piece.count / 2)
            for i in 0..<n {
                let g = Float(i) / Float(n)
                piece[i] *= g; piece[piece.count - 1 - i] *= g
            }
            out += piece
        }
        return out
    }

    /// Seconds the edit list lasts (what `render` makes, sample for sample).
    package static func seconds(_ segments: [Segment], sources: [String: [Float]]) -> Double {
        Double(segments.reduce(0) { total, segment in total + (sources[segment.source].map { segment.range(in: $0.count).count } ?? 0) }) / rate
    }

    /// 48 kHz mono 16-bit wav.
    package static func wav(_ samples: [Float]) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2, r = Int(rate)
        text("RIFF"); u32(36 + bytes); text("WAVE"); text("fmt "); u32(16); u16(1); u16(1); u32(r); u32(r * 2); u16(2); u16(16)
        text("data"); u32(bytes)
        let pcm = samples.map { Int16((max(-1, min(1, $0)) * 32767).rounded()).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    /// Any file the system's decoder reads (macOS: wav, m4a, mp3, aiff, …; Windows: wav, m4a, mp3, flac, …) as 48 kHz mono, within the import limits.
    package static func decode(_ url: URL, maxBytes: Int = Assets.rawBytes, maxSeconds: Double = Assets.rawSeconds) throws -> [Float] {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        guard size <= maxBytes else { throw WorkshopError(L10n.t("app.workshopAudio.fileTooLarge.error", ["size": maxBytes / 1_000_000])) }
        guard let facts = AudioDecoding.decoder.facts(url) else { throw WorkshopError(L10n.t("app.workshopAudio.unreadable.error")) }
        guard Double(facts.frames) / facts.sampleRate <= maxSeconds else {
            throw WorkshopError(L10n.t("app.workshopAudio.tooLong.error", ["minutes": Int(maxSeconds / 60)]))
        }
        guard let samples = AudioDecoding.mono(url, rate: rate) else { throw WorkshopError(L10n.t("app.workshopAudio.unreadable.error")) }
        return samples
    }
}

package struct WorkshopError: LocalizedError { package let errorDescription: String?; package init(_ text: String) { errorDescription = text } }
