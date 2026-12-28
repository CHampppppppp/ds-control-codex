// Workshop.swift — Workshop's 语音剪辑 on this Mac: the microphone, the panels and the player. What it does with them is
// DSAudio's Workshop.swift.

import AppKit
import AVFoundation
import Foundation
import PlatformHost
import UniformTypeIdentifiers

// MARK: - The live hardware

/// The system input (the locked microphone when 麦克风锁 is on), for the workshop.
final class EngineMicrophone: MicrophoneFeed {
    /// Whether the system lets the App use the microphone (not asked yet counts as yes: starting asks).
    static var allowed: Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) { case .denied, .restricted: return false; default: return true }
    }
    private let rate: Int, take: (UnsafeBufferPointer<Float>) -> Void
    private var engine: AVAudioEngine?, change: NSObjectProtocol?
    init(rate: Int, take: @escaping (UnsafeBufferPointer<Float>) -> Void) { self.rate = rate; self.take = take }
    private(set) var running = false

    func start() throws {
        // As the notes' microphone does: over Bluetooth the controller's needs the DualSense input selected.
        if let link = DualSenseHID.connection.transport, link.viaPlugin, !MicrophoneLock.canStartDictation(link) { throw MicrophoneProblem.controllerOverBluetooth }
        let engine = AVAudioEngine(), input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: from, to: to) else { throw MicrophoneProblem.unavailable }
        converter.downmix = true
        input.installTap(onBus: 0, bufferSize: 4800, format: from) { [take] buffer, _ in
            guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * to.sampleRate / from.sampleRate) + 32) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buffer
            }
            guard let channel = out.floatChannelData?[0], out.frameLength > 0 else { return }
            take(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw MicrophoneProblem.refused(error.localizedDescription) }
        self.engine = engine; running = true
        // F1: the engine stops itself when the input device changes or goes away (unplugged, Bluetooth dropped).
        change = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.running = false }
    }
    func stop() {
        running = false; change.map(NotificationCenter.default.removeObserver); change = nil
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
    }
}

extension ClipParts {
    private static var player: AVAudioPlayer?
    static let thisMac: ClipParts = ClipParts(
        pick: {
            let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
            panel.allowedContentTypes = [.audio]; panel.prompt = L10n.t("app.workshop.import.action")
            return panel.runModal() == .OK ? panel.urls : []
        },
        dropped: {
            (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        },
        outputs: PlatformHost.outputDevices,
        play: { clip, device in
            guard let player = try? AVAudioPlayer(data: WorkshopAudio.wav(clip)) else { return 0 }
            if let device {
                // Only one that is there: AVAudioPlayer does not say so when it is not.
                guard PlatformHost.outputDevices().contains(where: { $0.uid == device }) else { return 0 }
                player.currentDevice = device
            }
            Self.player = player
            return player.play() ? player.duration : 0
        },
        stop: { Self.player?.stop(); Self.player = nil },
        microphone: { EngineMicrophone(rate: $0, take: $1) })
}
