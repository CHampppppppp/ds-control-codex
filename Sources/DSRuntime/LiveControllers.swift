// This machine's DualSense controllers: the system's half comes from PlatformHost, what to look for is the
// protocol's (XP-107; was `HIDSystem.live()` in the App's DualSenseHID.swift).
import PAL
import PlatformHost
import DSProtocol

extension HIDSystem {
    /// Reports arrive on the engine the App has when this is called.
    package static func live() -> Self {
        PlatformHost.controllers(vendor: DualSenseDevice.vendor, products: DualSenseDevice.products, usagePage: 1, usage: 5,
                                 inputBuffer: BluetoothReport.length, engine: AppEngine.loop, isMicrophone: BluetoothReport.isMicrophone)
    }
}
