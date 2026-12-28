// BluetoothSpeaker.swift — plays what the plug-in's clients send to "DualSense Speaker" (design 4.1, 4.3).
//
// It has no clock of its own (BT-SPEAKER D2). While it plays, the sender's stream clock pulls one report from it on
// each speaker turn (every 21.33 ms, after the coils): 1024 mono frames from the shared speaker ring and/or the App's
// clip, encoded on the spot (upstream encoder: 24.8 kb/s CBR, two 31-byte frames). The ring is primed with 2048
// frames first and again after an underrun (upstream policy, ds5_speaker_tick_decide).
//
// XP-110: shared (DSRuntime, with the connection that owns it). The encoder and the priming rule are injected (`SpeakerFrameEncoder`; the App's is
// PadCodec's, in Sources/ds-pad/BluetoothCodec.swift).

import Foundation
import PAL

/// Encodes one speaker report's PCM (`framesPerReport` 48 kHz mono frames) into its two Opus frames, and keeps the
/// sender's priming rule (upstream `ds5_speaker_tick_decide`).
package protocol SpeakerFrameEncoder: AnyObject {
    var framesPerReport: Int { get }
    func reset()
    /// Both frames, one after the other; a frame that failed to encode is zeros.
    func encode(_ pcm: UnsafePointer<Float>) -> [UInt8]
    /// One sender turn: how much to read from the ring, whether this turn plays ring audio, and the primed state after.
    func decide(primed: Bool, available: UInt32) -> (read: UInt32, play: Bool, primed: Bool)
}

package final class BluetoothSpeaker {
    package struct Port {
        package var available: () -> UInt32
        package var read: (UnsafeMutablePointer<Float>, UInt32) -> UInt32
        package var skip: () -> Void
        /// Hands the sender the pull for one report's Opus frames while this plays; nil when it stops.
        package var stream: ((() -> [UInt8]?)?) -> Void
        /// TSK-REMIND: before the App's own clip (speaker volume and pre-gain, `HIDConnection.prepareSpeaker`).
        package var prepare: () -> Void = {}
        package init(available: @escaping () -> UInt32, read: @escaping (UnsafeMutablePointer<Float>, UInt32) -> UInt32,
                     skip: @escaping () -> Void, stream: @escaping ((() -> [UInt8]?)?) -> Void, prepare: @escaping () -> Void = {}) {
            self.available = available; self.read = read; self.skip = skip; self.stream = stream; self.prepare = prepare
        }
    }
    package var available = false { didSet { if available != oldValue { update() } } }
    package private(set) var wanted = false, playing = false
    private let port: Port
    private let encoder: (any SpeakerFrameEncoder)?
    private var primed = false
    private var pcm: [Float]
    /// TSK-REMIND R1: a clip of the App's own (48 kHz mono), played from here rather than through the plug-in, and
    /// mixed over what the plug-in's clients send.
    private var clip: [Float] = [], clipAt = 0
    package var speaking: Bool { clipAt < clip.count }

    /// `encoder` nil: it could not be made, and nothing plays (as when the C encoder failed to be created).
    package init(port: Port, encoder: (any SpeakerFrameEncoder)?) {
        self.port = port; self.encoder = encoder
        pcm = [Float](repeating: 0, count: encoder?.framesPerReport ?? 0)
    }

    package func lease(_ on: Bool) { guard on != wanted else { return }; wanted = on; update() }

    /// Plays `samples` (48 kHz mono) on the controller's speaker; false when there is no Bluetooth speaker now.
    package func play(_ samples: [Float]) -> Bool {
        guard available, encoder != nil, !samples.isEmpty else { return false }
        port.prepare()
        clip = samples; clipAt = 0
        update()
        return true
    }
    package func stopClip() { clip = []; clipAt = 0; update() }

    private func update() {
        let run = (wanted || speaking) && available && encoder != nil
        guard run != playing else { return }
        playing = run
        guard run, let encoder else { port.stream(nil); return }
        encoder.reset(); port.skip(); primed = false
        port.stream { [weak self] in self?.next() }
    }

    /// One report's two Opus frames: the clip with whatever the plug-in has ready mixed in, or the plug-in's stream
    /// once primed; nil when nothing is ready. The clip's last report ends the stream unless the lease still stands.
    private func next() -> [UInt8]? {
        guard playing, let encoder else { return nil }
        let frames = encoder.framesPerReport, mixing = speaking
        var read: UInt32
        if mixing { read = wanted ? min(port.available(), UInt32(frames)) : 0 } else {
            let decision = encoder.decide(primed: primed, available: port.available())
            primed = decision.primed
            guard decision.play else { return nil }
            read = decision.read
        }
        var report: [UInt8] = []
        pcm.withUnsafeMutableBufferPointer { buffer in
            let got = read > 0 ? Int(port.read(buffer.baseAddress!, read)) : 0
            for index in got..<frames { buffer[index] = 0 }
            if mixing {
                let take = min(frames, clip.count - clipAt)
                for index in 0..<take { buffer[index] = max(-1, min(1, buffer[index] + clip[clipAt + index])) }
                clipAt += take
            }
            report = encoder.encode(buffer.baseAddress!)
        }
        if mixing, !speaking { clip = []; clipAt = 0; primed = false; update() }
        return report
    }
}

/// The shared region and link rhythm as the connection sees them; `.none` without the helper (tests, CLI).
/// (`.helper(_:)`, over the App's root helper, is in Sources/ds-pad/BluetoothCodec.swift.)
package struct BluetoothAudioRegion {
    package var link: (Bool) -> Void = { _ in }
    package var begin: () -> UInt64 = { 0 }
    package var pulled: () -> UInt64 = { 0 }
    package var write: (UnsafePointer<Float>, UInt32) -> Void = { _, _ in }
    package var speakerAvailable: () -> UInt32 = { 0 }
    package var speakerRead: (UnsafeMutablePointer<Float>, UInt32) -> UInt32 = { _, _ in 0 }
    package var speakerSkip: () -> Void = {}
    package static let none = BluetoothAudioRegion()
    package init(link: @escaping (Bool) -> Void = { _ in }, begin: @escaping () -> UInt64 = { 0 }, pulled: @escaping () -> UInt64 = { 0 },
                 write: @escaping (UnsafePointer<Float>, UInt32) -> Void = { _, _ in }, speakerAvailable: @escaping () -> UInt32 = { 0 },
                 speakerRead: @escaping (UnsafeMutablePointer<Float>, UInt32) -> UInt32 = { _, _ in 0 }, speakerSkip: @escaping () -> Void = {}) {
        self.link = link; self.begin = begin; self.pulled = pulled; self.write = write
        self.speakerAvailable = speakerAvailable; self.speakerRead = speakerRead; self.speakerSkip = speakerSkip
    }

    /// Over PAL's virtual devices and link rhythm.
    package static func over(_ devices: any VirtualAudioDevices, link: any LinkTuning) -> Self {
        .init(link: { link.setLink(fast: $0) }, begin: { devices.micBegin() }, pulled: { devices.micPulled() },
              write: { devices.micWrite($0, $1) }, speakerAvailable: { devices.speakerAvailable() },
              speakerRead: { devices.speakerRead($0, $1) }, speakerSkip: { devices.speakerSkip() })
    }
}
