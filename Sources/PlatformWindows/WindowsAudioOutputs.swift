// The playback devices Windows has now, as Sound settings lists them (CWinShim/inputpin.c).
import CWinShim
import Foundation
import PAL

public enum WindowsAudioOutputs {
    private final class Found { var devices: [AudioOutputDevice] = [] }
    /// May take a while: not on the interface thread.
    public static func devices() -> [AudioOutputDevice] {
        let found = Found()
        _ = ds5_outputs({ context, id, name in
            guard let context, let id, let name else { return }
            Unmanaged<Found>.fromOpaque(context).takeUnretainedValue().devices
                .append(AudioOutputDevice(uid: String(decodingCString: id, as: UTF16.self), name: String(decodingCString: name, as: UTF16.self)))
        }, Unmanaged.passUnretained(found).toOpaque())
        return withExtendedLifetime(found) { found.devices }
    }
}
