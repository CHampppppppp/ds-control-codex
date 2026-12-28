import Foundation

// AC-CORE: moved from Feedback.swift (`Feedback.RGB` is an alias of it in the App).
/// A light bar color, each channel 0…1.
package struct LightRGB: Equatable {
    package var r: Float, g: Float, b: Float
    package init(_ r: Float, _ g: Float, _ b: Float) { self.r = r; self.g = g; self.b = b }
}
