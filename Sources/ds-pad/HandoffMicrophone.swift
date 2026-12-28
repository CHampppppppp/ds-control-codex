import AVFoundation
import AudioToolbox
import CoreAudio

/// The controller's own USB microphone for the other computer (DSApp's OtherMicrophone cuts it up and sends it).
enum HandoffMicrophone {
    private struct Failure: Error, CustomStringConvertible { let description: String }
    /// 48 kHz mono, on the audio thread, until cancelled.
    static func open(_ take: @escaping ([Float]) -> Void) throws -> Cancellation {
        guard let device = MicrophoneLock.shared.devices.first(where: { $0.name.localizedCaseInsensitiveContains("DualSense") })
        else { throw Failure(description: L10n.t("app.handoffMicrophone.notFound.error")) }
        let engine = AVAudioEngine(), input = engine.inputNode
        guard let unit = input.audioUnit else { throw Failure(description: L10n.t("app.handoffMicrophone.noInput.error")) }
        var id = device.id
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw Failure(description: L10n.t("app.handoffMicrophone.switchFailed.error", ["status": status])) }
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: from, to: to) else { throw Failure(description: L10n.t("app.handoffMicrophone.format.error")) }
        input.installTap(onBus: 0, bufferSize: 1024, format: from) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 48000 / from.sampleRate) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: capacity) else { return }
            var given = false
            _ = converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return buffer
            }
            guard let samples = out.floatChannelData?[0] else { return }
            take(Array(UnsafeBufferPointer(start: samples, count: Int(out.frameLength))))
        }
        try engine.start()
        return Cancellation { engine.inputNode.removeTap(onBus: 0); engine.stop() }
    }
}
