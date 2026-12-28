import Foundation
import PAL
import PlatformHost

/// AC-CORE: moved from `ReminderVoice.decode` (an asset's check reads the clip); the App keeps that name.
///
/// XP-103: the reading goes through PAL's `AudioDecode`. Its implementation is the system's (`PlatformHost`):
/// AVFoundation on macOS, the same calls as before; PCM WAV only on Windows until XP-110. A test may set another.
package enum AudioDecoding {
    nonisolated(unsafe) package static var decoder: any AudioDecode = PlatformHost.audioDecode

    /// Any file the system's decoder reads, as 48 kHz mono Float.
    package static func mono(_ url: URL, rate: Double = 48_000) -> [Float]? { decoder.mono(url, rate: rate) }
}
