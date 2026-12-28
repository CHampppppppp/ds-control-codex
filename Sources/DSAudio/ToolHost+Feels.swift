import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B3: `dsctl try feel` plays a place's feel on the voice coils (USB audio or the Bluetooth sender), as the
/// function would when it fires.
extension StoreToolHost: CLIHapticTrying {
    package func playFeel(_ sound: Configuration.FeelSound) -> Bool { BindingFeel.play(sound) }
}
