// PlatformHost on Windows, the controllers (XP-107, XP-203): PlatformWindows' half under the name shared code imports.
import Foundation
import PAL
import PlatformWindows

extension PlatformHost {
    /// The system's controllers of one vendor and its products on the given usage (see `WindowsHID.system`).
    /// `inputBuffer` is macOS's to know: here the system says how long a report is.
    public static func controllers(vendor: Int, products: [Int], usagePage: Int, usage: Int, inputBuffer: Int, engine: any EngineLoop,
                                   isMicrophone: @escaping ([UInt8]) -> Bool) -> HIDSystem {
        WindowsHID.system(vendor: vendor, products: products, usagePage: usagePage, usage: usage, engine: engine, isMicrophone: isMicrophone)
    }
}
