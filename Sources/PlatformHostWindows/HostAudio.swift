// The system's default recording device (the microphone lock): PlatformWindows' WindowsInputPin.
import Foundation
import PAL
import PlatformWindows

extension PlatformHost {
    public static let defaultInputPin: any DefaultInputPin = WindowsInputPin()
}
