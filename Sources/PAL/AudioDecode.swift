// AudioDecode (XP-103): reading an audio file, the one thing the configuration needs from the system's audio.
//
// DSConfig checks the voice and voice-coil files a configuration names (their length, their format) and turns a
// recorded voice into 48 kHz mono samples. On macOS that is AVFoundation (PlatformMac.MacAudioDecode, what the code
// called before); on Windows a reader of PCM WAV, and Media Foundation for the rest.
// The rest of the audio seam (CoilAudioOut, MicCapture, …) comes with XP-110.
import Foundation

/// What an audio file holds, as the decoder reads it.
public struct AudioFileFacts: Equatable, Sendable {
    /// Frames per second, as the decoder hands the samples out.
    public var sampleRate: Double
    public var channels: Int
    /// Frames in the file.
    public var frames: Int

    public init(sampleRate: Double, channels: Int, frames: Int) {
        self.sampleRate = sampleRate; self.channels = channels; self.frames = frames
    }
    /// Seconds; 0 when the rate is not known.
    public var seconds: Double { sampleRate > 0 ? Double(frames) / sampleRate : 0 }
}

public protocol AudioDecode: Sendable {
    /// What the file holds, nil when it cannot be read as audio.
    func facts(_ url: URL) -> AudioFileFacts?
    /// Every channel as 32-bit float samples at the file's own rate, nil when it cannot be read.
    func channels(_ url: URL) -> [[Float]]?
    /// The file as mono samples at `rate` (channels mixed down, resampled), nil when it cannot be read or is empty.
    func mono(_ url: URL, rate: Double) -> [Float]?
}

public enum AudioResampling {
    /// `samples` at another rate, by linear interpolation.
    public static func linear(_ samples: [Float], from: Double, to: Double) -> [Float] {
        guard from != to, from > 0, to > 0, !samples.isEmpty else { return samples }
        let step = from / to
        return (0..<Int((Double(samples.count) * to / from).rounded())).map { index in
            let position = Double(index) * step
            let left = min(Int(position), samples.count - 1), right = min(left + 1, samples.count - 1)
            return samples[left] + (samples[right] - samples[left]) * Float(position - Double(left))
        }
    }
}
