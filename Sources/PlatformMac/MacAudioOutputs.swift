// The playback devices this Mac has now, as Sound settings lists them.
import CoreAudio
import Foundation
import PAL

public enum MacAudioOutputs {
    /// May block for a long time while coreaudiod restarts: not on the main thread.
    public static func devices() -> [AudioOutputDevice] {
        MacDefaultInputPin.devices().compactMap { id in
            guard MacDefaultInputPin.channels(id, kAudioDevicePropertyScopeOutput) > 0, !hidden(id),
                  let uid = MacDefaultInputPin.string(id, kAudioDevicePropertyDeviceUID), let name = MacDefaultInputPin.string(id, kAudioObjectPropertyName),
                  // Core Audio's own, made in this program while it records; no one else sees it.
                  !uid.hasPrefix("CADefaultDeviceAggregate"),
                  // This app's plug-in (Drivers/BluetoothAudio): it plays through the controller, already listed as its own speaker.
                  uid != "com.lunar13737.ds-control.audio.speaker" else { return nil }
            return AudioOutputDevice(uid: uid, name: name)
        }
    }
    private static func hidden(_ id: AudioDeviceID) -> Bool {
        var place = MacDefaultInputPin.address(kAudioDevicePropertyIsHidden), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &place, 0, nil, &size, &value) == noErr && value != 0
    }
}
