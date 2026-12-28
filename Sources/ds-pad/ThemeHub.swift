import AppKit
import DSConfig

extension DerivedTheme.RGBA {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

extension DerivedTheme {
    func nsColor(_ role: ThemeColorRole) -> NSColor { self[role].nsColor }
}

/// TASTE-103: durations on the scale, in seconds for AppKit and Core Animation.
enum ThemeMotion {
    static let focus = ThemeScale.Motion.focus / 1000
    static let page = ThemeScale.Motion.page / 1000
    static let slab = ThemeScale.Motion.slab / 1000
    static var timing: CAMediaTimingFunction {
        let e = ThemeScale.ease.map(Float.init)
        return CAMediaTimingFunction(controlPoints: e[0], e[1], e[2], e[3])
    }
}
