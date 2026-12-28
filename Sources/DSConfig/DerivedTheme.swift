import DSBase
import Foundation

/// TASTE-103: the theme the page is wearing, as native code sees it. The page works the colours out (derive() in
/// ui/src/theme/model.ts) and sends them over the bridge; native code never derives them itself, so the two cannot drift.
/// Storing and switching the theme is TASTE-105; this is only what arrives and what native windows read.
public struct DerivedTheme: Equatable, Sendable {
    /// A colour in sRGB, components 0…1.
    public struct RGBA: Equatable, Sendable {
        public var red: Double, green: Double, blue: Double, alpha: Double
        public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
        }
        public static let clear = RGBA(red: 0, green: 0, blue: 0, alpha: 0)

        /// The three forms derive() writes: `#rrggbb`, `rgba(r,g,b,a)` with 0…255 channels, and `transparent`.
        public init?(css text: String) {
            let value = text.trimmingCharacters(in: .whitespaces).lowercased()
            if value == "transparent" { self = .clear; return }
            if value.hasPrefix("#") {
                let digits = value.dropFirst()
                guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let number = UInt32(digits, radix: 16) else { return nil }
                self.init(red: Double(number >> 16 & 0xff) / 255, green: Double(number >> 8 & 0xff) / 255, blue: Double(number & 0xff) / 255)
                return
            }
            guard value.hasPrefix("rgba("), value.hasSuffix(")") else { return nil }
            let parts = value.dropFirst(5).dropLast().split(separator: ",", omittingEmptySubsequences: false)
                .map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4, let r = parts[0], let g = parts[1], let b = parts[2], let a = parts[3],
                  [r, g, b].allSatisfy({ (0...255).contains($0) }), (0...1).contains(a) else { return nil }
            self.init(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
        }
    }

    public enum Texture: String, CaseIterable, Sendable { case flat, holo, glow }

    /// Every role in ``ThemeColorRole``; a theme without all of them is refused.
    public let colors: [ThemeColorRole: RGBA]
    /// 底比字深: a dark theme.
    public let dark: Bool
    public let texture: Texture
    /// How far each corner of a small piece is cut, as a share of its height: top-left, top-right, bottom-right,
    /// bottom-left (derive()'s `lean.cut`). All zero when the page sent none.
    public let cut: [Double]
    /// The eight values the colours came from (shape, angle, texture, five colours), as canonical JSON: what other web
    /// pages (the wheel, the memo panel) are handed to put the same theme on their own root.
    public let source: Data

    public subscript(_ role: ThemeColorRole) -> RGBA { colors[role] ?? .clear }

    /// The bridge payload `{theme, derived}`: `theme` is the page's `Theme`, `derived` what derive() made of it.
    /// Extra derived values (the corner cuts, the contrast-only colours) are ignored. nil if anything is missing or malformed.
    public init?(theme: Any?, derived: Any?) {
        guard let derived = derived as? [String: Any], let theme = Self.theme(theme),
              let dark = derived["dark"] as? NSNumber, dark.isJSONBoolean,
              let tex = derived["tex"] as? String, let texture = Texture(rawValue: tex), tex == theme["tex"] as? String,
              let source = try? JSONSerialization.data(withJSONObject: theme, options: .sortedKeys) else { return nil }
        var colors: [ThemeColorRole: RGBA] = [:]
        for role in ThemeColorRole.allCases {
            guard let text = derived[role.rawValue] as? String, text.utf8.count <= 64, let color = RGBA(css: text) else { return nil }
            colors[role] = color
        }
        var cut = [0.0, 0, 0, 0]
        if let lean = derived["lean"] as? [String: Any], let values = lean["cut"] as? [NSNumber], values.count == 4,
           values.allSatisfy({ (0...1).contains($0.doubleValue) }) { cut = values.map(\.doubleValue) }
        self.colors = colors; self.dark = dark.boolValue; self.texture = texture; self.source = source; self.cut = cut
    }

    /// `{"theme": …, "derived": …}` as text (the `themeShown` payload).
    public init?(json: String) {
        // XP-103: the theme's geometry has numbers JSONSerialization reads a few bits off on Windows (StrictRead).
        guard let object = StrictRead.object(Data(json.utf8)) else { return nil }
        self.init(theme: object["theme"], derived: object["derived"])
    }

    /// The page's `Theme` (ui/src/theme/model.ts), checked for shape only; the page has already normalised it.
    static func theme(_ value: Any?) -> [String: Any]? {
        guard let theme = value as? [String: Any], Set(theme.keys) == ["shape", "angle", "tex", "colors"],
              let shape = theme["shape"] as? String, ThemeLook.readShape(shape) != nil,
              let angle = theme["angle"] as? NSNumber, !angle.isJSONBoolean, (-20...20).contains(angle.doubleValue),
              let tex = theme["tex"] as? String, Texture(rawValue: tex) != nil,
              let colors = theme["colors"] as? [String: Any], Set(colors.keys) == ["paper", "ink", "slab", "acid", "alert"],
              colors.values.allSatisfy({ ($0 as? String).map { $0.count == 7 && RGBA(css: $0) != nil } ?? false }) else { return nil }
        return theme
    }
}
