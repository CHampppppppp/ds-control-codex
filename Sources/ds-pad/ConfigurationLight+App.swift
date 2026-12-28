import Foundation

// AC-CORE: the meter lives in the App; it was next to `Configuration.Light` before the configuration became a library.
extension VoiceLevel {
    /// `light.meter`: the gate and range above the noise floor; a floor or ceiling switches to the fixed range
    /// (as `--mic-floor` / `--mic-ceil` always did). Without them the meter goes back to following the noise floor.
    func apply(_ light: Configuration.Light) { loudness.apply(light) }
}
