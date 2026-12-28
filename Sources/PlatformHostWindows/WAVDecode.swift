// AudioDecode for Windows. RIFF WAVE files with PCM samples (8, 16, 24 or 32-bit integers) or 32 / 64-bit floats are read
// here, any rate, any number of channels; everything else (m4a, mp3, flac, compressed WAV…) by Media Foundation.
//
// It follows what AVFoundation gives DSConfig on macOS as far as these files go: samples as Float in -1…1 (an integer
// sample over 2^(bits-1)), channels as they are, and for `mono` the channels averaged and the rate changed by linear
// interpolation. AVFoundation's converter mixes and resamples with its own filters, so `mono` of a file that is not
// already mono at the asked rate is close to macOS's, not the same bits.
import Foundation
import PAL
import PlatformWindows

struct WindowsAudioDecode: AudioDecode {
    private let wav = WAVDecode()
    func facts(_ url: URL) -> AudioFileFacts? {
        wav.facts(url) ?? WindowsMedia.read(url).map { AudioFileFacts(sampleRate: $0.rate, channels: $0.channels, frames: $0.samples.count / $0.channels) }
    }
    func channels(_ url: URL) -> [[Float]]? {
        wav.channels(url) ?? WindowsMedia.read(url).map { clip in
            (0..<clip.channels).map { channel in stride(from: channel, to: clip.samples.count, by: clip.channels).map { clip.samples[$0] } }
        }
    }
    func mono(_ url: URL, rate: Double) -> [Float]? { wav.mono(url, rate: rate) ?? WindowsMedia.read(url, mono: Int(rate))?.samples }
}

struct WAVDecode: AudioDecode {
    struct Clip {
        var rate: Double
        var channels: [[Float]]
    }

    func facts(_ url: URL) -> AudioFileFacts? {
        guard let clip = Self.read(url) else { return nil }
        return AudioFileFacts(sampleRate: clip.rate, channels: clip.channels.count, frames: clip.channels.first?.count ?? 0)
    }
    func channels(_ url: URL) -> [[Float]]? { Self.read(url)?.channels }

    func mono(_ url: URL, rate: Double) -> [Float]? {
        guard let clip = Self.read(url), let first = clip.channels.first, !first.isEmpty, rate > 0 else { return nil }
        var mixed = first
        if clip.channels.count > 1 {
            let scale = 1 / Float(clip.channels.count)
            for index in mixed.indices { mixed[index] = clip.channels.reduce(0) { $0 + $1[index] } * scale }
        }
        let samples = AudioResampling.linear(mixed, from: clip.rate, to: rate)
        return samples.isEmpty ? nil : samples
    }

    static func read(_ url: URL) -> Clip? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse([UInt8](data))
    }

    /// The samples of a RIFF WAVE file, nil when it is not one this reads.
    static func parse(_ bytes: [UInt8]) -> Clip? {
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else { return nil }
        var at = 12
        var format: (tag: Int, channels: Int, rate: Int, bits: Int)?
        var samples: Range<Int>?
        while at + 8 <= bytes.count {
            let size = u32(at + 4), body = at + 8
            guard body + size <= bytes.count || bytes[at..<at + 4].elementsEqual("data".utf8) else { return nil }
            let end = min(body + size, bytes.count)
            if bytes[at..<at + 4].elementsEqual("fmt ".utf8), size >= 16 {
                var tag = u16(body)
                if tag == 0xFFFE, size >= 40 { tag = u16(body + 24) }   // WAVE_FORMAT_EXTENSIBLE: the sub-format's first two bytes
                format = (tag, u16(body + 2), u32(body + 4), u16(body + 14))
            } else if bytes[at..<at + 4].elementsEqual("data".utf8) {
                samples = body..<end
            }
            at = body + size + (size & 1)
        }
        guard let format, let samples, format.channels > 0, format.rate > 0 else { return nil }
        let width = format.bits / 8
        guard width > 0, format.bits % 8 == 0 else { return nil }
        let sample: (Int) -> Float
        switch (format.tag, format.bits) {
        case (1, 8): sample = { Float(Int(bytes[$0]) - 128) / 128 }
        case (1, 16): sample = { Float(Int16(bitPattern: UInt16(u16($0)))) / 32768 }
        case (1, 24): sample = { Float(Int32(bitPattern: UInt32(u16($0) << 8 | Int(bytes[$0 + 2]) << 24)) >> 8) / 8_388_608 }
        case (1, 32): sample = { Float(Int32(bitPattern: UInt32(truncatingIfNeeded: u32($0)))) / 2_147_483_648 }
        case (3, 32): sample = { Float(bitPattern: UInt32(truncatingIfNeeded: u32($0))) }
        case (3, 64): sample = { Float(Double(bitPattern: UInt64(truncatingIfNeeded: u32($0)) | UInt64(truncatingIfNeeded: u32($0 + 4)) << 32)) }
        default: return nil
        }
        let frameBytes = width * format.channels
        let frames = samples.count / frameBytes
        var channels = [[Float]](repeating: [], count: format.channels)
        for channel in 0..<format.channels {
            channels[channel].reserveCapacity(frames)
            for frame in 0..<frames { channels[channel].append(sample(samples.lowerBound + frame * frameBytes + channel * width)) }
        }
        return Clip(rate: Double(format.rate), channels: channels)
    }
}
