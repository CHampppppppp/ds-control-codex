// PlatformHost on macOS, the controllers (XP-107): PlatformMac's IOHIDManager half under the name shared code imports.
//
import Foundation
import PAL
import PlatformMac

extension PlatformHost {
    /// The system's controllers of one vendor and its products on the given usage (see `MacHID.system`).
    /// `engine` is for a system whose engine is not the main queue: MacHID delivers on that.
    public static func controllers(vendor: Int, products: [Int], usagePage: Int, usage: Int, inputBuffer: Int, engine: any EngineLoop,
                                   isMicrophone: @escaping ([UInt8]) -> Bool) -> HIDSystem {
        MacHID.system(vendor: vendor, products: products, usagePage: usagePage, usage: usage, inputBuffer: inputBuffer,
                      isMicrophone: isMicrophone)
    }
}
