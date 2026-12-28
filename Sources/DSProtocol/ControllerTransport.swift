// The link a controller is on, as the protocol and the app name it. The type is PAL's `HIDLink` (the system reports
// it); what the links mean for the DualSense is here (XP-107).

import PAL

package typealias ControllerTransport = HIDLink

extension HIDLink {
    /// The microphone and speaker are the audio plug-in's devices, and the voice coils take PCM through the report
    /// stream: Bluetooth, and a controller on another machine (this one has no USB audio device for it).
    package var viaPlugin: Bool { self != .usb }
}

package enum DualSenseDevice {
    package static let vendor = 0x054C
    /// DualSense and DualSense Edge.
    package static let products = [0x0CE6, 0x0DF2]
}

extension HIDEndpoint {
    /// A DualSense's game-pad interface on a link the app handles.
    package var eligible: Bool {
        vendor == DualSenseDevice.vendor && DualSenseDevice.products.contains(product) && link != nil && usagePage == 1 && usage == 5
    }
}
