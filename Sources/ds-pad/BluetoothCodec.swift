// The Bluetooth microphone and speaker (DSAudio's BluetoothCapture and BluetoothSpeaker) over the upstream codec
// (DSAudio/PadFrameCodec.swift), and over the root helper's shared region: the C calls those two files made before,
// unchanged. The App and its tests build them with the same initializers as before.
@_exported import DSAudio
import Foundation
import PadAudioShared

extension BluetoothCapture {
    convenience init(port: Port, scheduler: ConnectionScheduler = .live) {
        self.init(port: port, decoder: PadMicDecoder(), scheduler: scheduler)
    }
}

extension BluetoothSpeaker {
    convenience init(port: Port) { self.init(port: port, encoder: PadSpeakerEncoder()) }
}

extension BluetoothAudioRegion {
    /// Backed by the helper's shared region.
    static func helper(_ helper: AudioHelper) -> Self {
        .init(link: { helper.setLink(fast: $0) },
              begin: { helper.withApp { ds5_app_mic_begin($0) } },
              pulled: { helper.withApp { ds5_app_mic_pulled($0) } },
              write: { pcm, frames in helper.withApp { ds5_app_mic_write($0, pcm, frames) } },
              speakerAvailable: { helper.withApp { ds5_app_speaker_available($0) } },
              speakerRead: { out, frames in helper.withApp { ds5_app_speaker_read($0, out, frames) } },
              speakerSkip: { helper.withApp { ds5_app_speaker_skip($0) } })
    }
}
