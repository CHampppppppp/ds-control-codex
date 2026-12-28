// The macOS half of PAL's AudioDecode: AVFoundation, the calls DSConfig made itself before XP-103
// (AudioDecoding.mono, Assets.voice / coil, CLIVoices.seconds), moved here unchanged.
//
import AVFoundation
import Foundation
import PAL

public struct MacAudioDecode: AudioDecode {
    public init() {}

    public func facts(_ url: URL) -> AudioFileFacts? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        return AudioFileFacts(sampleRate: format.sampleRate, channels: Int(format.channelCount), frames: Int(file.length))
    }

    public func channels(_ url: URL) -> [[Float]]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(file.length, 1))),
              (try? file.read(into: buffer)) != nil, let channels = buffer.floatChannelData else { return nil }
        let count = Int(buffer.frameLength)
        return (0..<Int(format.channelCount)).map { Array(UnsafeBufferPointer(start: channels[$0], count: count)) }
    }

    /// Any file AVAudioFile reads, as mono Float at `rate`.
    public func mono(_ url: URL, rate: Double) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: input)) != nil, input.frameLength > 0,
              let converter = AVAudioConverter(from: file.processingFormat, to: target) else { return nil }
        converter.downmix = true   // CFG-REMIND: a stereo import is both channels, not just the left
        let capacity = AVAudioFrameCount(Double(input.frameLength) * rate / file.processingFormat.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var given = false, error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if given { outStatus.pointee = .endOfStream; return nil }
            given = true; outStatus.pointee = .haveData; return input
        }
        guard status != .error, let channel = output.floatChannelData?[0], output.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}
