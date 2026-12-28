import Foundation

// AC-CORE: moved from HapticPresets.swift (a cue's motor timeline in the configuration is made of these).
package struct HapticPulse: Codable {
    package let atMS: Double, durationMS: Double
    package let strong: UInt8, weak: UInt8
}

// AC-CORE: moved from HapticPresets.swift with the pulse (an old trigger's checks throw it).
package struct HapticError: Error, CustomStringConvertible {
    package let description: String
    package init(_ description: String) { self.description=description }
}
