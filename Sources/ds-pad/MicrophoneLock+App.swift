// The App's microphone lock: the shared `MicrophoneLock` (DSAudio) over Core Audio (PlatformMac's MacDefaultInputPin,
// through PlatformHost), watching this App's controller, its two settings kept in the App's local settings.
import DSAudio
import Foundation
import PlatformHost

extension MicrophoneLock {
    static let shared: MicrophoneLock = {
        let lock = MicrophoneLock(audio: .live)
        lock.transport = { DualSenseHID.connection.transport }
        return lock
    }()

    static func canStartDictation(_ transport: ControllerTransport?) -> Bool { shared.allowsDictationNow(transport) }
}

extension MicrophoneLock.Audio {
    static let live = MicrophoneLock.Audio(pin: PlatformHost.defaultInputPin)
}
