// HapticStudio.swift — the 「音圈」 page on this Mac: its panels and its audio decoder. What it does with them is DSRuntime's.

import AppKit
import AVFoundation
import UniformTypeIdentifiers

extension HapticStudio {
    static func decodeStereo(_ url: URL) throws -> (L: [Float], R: [Float]) {
        guard let file = try? AVAudioFile(forReading: url) else { throw Assets.Failure.unreadable }
        guard Double(file.length) / file.processingFormat.sampleRate <= Assets.coilSeconds else { throw Assets.Failure.tooLong }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Assets.rate, channels: 2, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(max(file.length, 1))),
              (try? file.read(into: input)) != nil else { throw Assets.Failure.unreadable }
        let frames = AVAudioFrameCount(Double(input.frameLength) * Assets.rate / file.processingFormat.sampleRate) + 1024
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: frames) else { throw Assets.Failure.unreadable }
        if file.processingFormat.channelCount == 1 { converter.channelMap = [0, 0] }
        var fed = false, failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, state in
            if fed { state.pointee = .endOfStream; return nil }
            fed = true; state.pointee = .haveData; return input
        }
        guard status != .error, let channels = output.floatChannelData else { throw Assets.Failure.unreadable }
        let count = Int(output.frameLength)
        return (Array(UnsafeBufferPointer(start: channels[0], count: count)), Array(UnsafeBufferPointer(start: channels[1], count: count)))
    }
}

extension CoilSoundParts {
    static let thisMac: CoilSoundParts = CoilSoundParts(
        decode: HapticStudio.decodeStereo,
        pick: {
            let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
            panel.allowedContentTypes = [.wav, UTType(filenameExtension: "ahap") ?? .json]; panel.prompt = L10n.t("app.hapticStudio.import.action")
            return panel.runModal() == .OK ? panel.url : nil
        },
        saveTo: { name in
            let panel = NSSavePanel(); panel.nameFieldStringValue = name; panel.allowedContentTypes = [.wav]; panel.prompt = L10n.t("app.hapticStudio.export.action")
            return panel.runModal() == .OK ? panel.url : nil
        })
}
