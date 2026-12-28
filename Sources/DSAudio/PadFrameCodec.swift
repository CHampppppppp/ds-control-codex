// The Bluetooth microphone's and speaker's codec: the upstream C in PadCodec, as the connection takes it.
import DSRuntime
import Foundation
import PadAudioShared
import PadCodec

/// The gap-concealing microphone decoder (`ds5_mic_decoder`).
package final class PadMicDecoder: MicFrameDecoder {
    private var decoder = ds5_mic_decoder()
    package init() { _ = ds5_mic_decoder_init(&decoder) }
    deinit { ds5_mic_decoder_free(&decoder) }

    package func reset() { ds5_mic_decoder_reset(&decoder) }

    package func push(_ report: [UInt8], _ sink: (UnsafePointer<Float>, UInt32) -> Void) -> (received: Int, concealed: Int) {
        withoutActuallyEscaping(sink) { sink in
            var context = sink
            let result = withUnsafeMutablePointer(to: &decoder) { decoder in
                report.withUnsafeBufferPointer { buffer in
                    withUnsafeMutablePointer(to: &context) { context in
                        ds5_mic_decoder_push(decoder, buffer.baseAddress, buffer.count, { context, pcm, frames in
                            guard let context, let pcm else { return }
                            context.assumingMemoryBound(to: ((UnsafePointer<Float>, UInt32) -> Void).self).pointee(pcm, frames)
                        }, context)
                    }
                }
            }
            return (Int(result.received), Int(result.concealed))
        }
    }
}

/// The upstream speaker encoder (24.8 kb/s CBR, two 31-byte frames a report) and its priming rule.
package final class PadSpeakerEncoder: SpeakerFrameEncoder {
    private let encoder: OpaquePointer
    package init?() {
        guard let encoder = ds5_speaker_encoder_create() else { return nil }
        self.encoder = encoder
    }
    deinit { opus_encoder_destroy(encoder) }

    package var framesPerReport: Int { Int(DS5_SPEAKER_FRAMES_PER_REPORT) }
    package func reset() { ds5_speaker_encoder_reset(encoder) }
    package func encode(_ pcm: UnsafePointer<Float>) -> [UInt8] {
        var first = [UInt8](repeating: 0, count: Int(DS5_SPEAKER_OPUS_BYTES)), second = first
        _ = ds5_speaker_encode_report(encoder, pcm, &first, &second)
        return first + second
    }
    package func decide(primed: Bool, available: UInt32) -> (read: UInt32, play: Bool, primed: Bool) {
        let tick = ds5_speaker_tick_decide(primed, available)
        return (tick.read, tick.play, tick.primed)
    }
}
