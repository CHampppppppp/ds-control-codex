// XP-110: the audio seam's implementations on macOS, for code that may not import PlatformMac.
//
import PAL
import PlatformMac

extension PlatformHost {
    /// The system's default input: Core Audio.
    public static let defaultInputPin: any DefaultInputPin = MacDefaultInputPin()
    /// The playback devices this Mac has now. May block: not on the main thread.
    public static func outputDevices() -> [AudioOutputDevice] { MacAudioOutputs.devices() }
}
