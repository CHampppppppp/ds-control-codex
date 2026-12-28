import Foundation

/// TASTE-105: which theme the interface wears and the player's own themes, in `config.json`:
///
///     "theme": {
///       "current": "grid",                       // a preset's id, or the id of one in `mine`
///       "mine": {
///         "night-desk": { "name": "夜里的桌子", "shape": "para", "angle": 12, "tex": "glow",
///                         "colors": { "paper": "#020509", "ink": "#ddf7ff", "slab": "#19e3ff", "acid": "#19e3ff", "alert": "#ff7a1a" } }
///       }
///     }
///
/// The whole block is optional and so is each of its fields: a file without it wears 晴空 and has no themes of its
/// own, so files written before this block read as they did. A theme is the eight values of design.md §3.9 and
/// nothing else; what the interface paints from them is derived on the page (`ui/src/theme/model.ts`).
/// 恢复默认 leaves the block alone, like the other blocks (`Configuration.restoringDefaults`).
extension Configuration {
    package struct Theme: Equatable {
        package static let key = "theme"
        /// How many themes of their own a player keeps.
        package static let maxMine = 32
        package var current = ThemePresets.defaultID
        package var mine: [String: ThemeLook] = [:]
        package init() {}

        /// A preset's or one of the player's own, by id.
        package func look(_ id: String) -> ThemeLook? { ThemePresets.look(id) ?? mine[id] }
        /// What the interface wears: the current one (always there: the reader refuses a `current` it cannot find).
        package var currentLook: ThemeLook { look(current) ?? ThemePresets.default.look }
        /// R3-10: a theme's name, the one way native code and dsctl show it (the page's is `themeName` in
        /// ui/src/theme/entries.ts): a preset's from the dictionary, one of the player's own as saved, else the id.
        package func name(_ id: String) -> String {
            ThemePresets.all.first { $0.id == id }?.name ?? mine[id]?.name ?? id
        }
        /// R3-10: the name of the theme being worn.
        package var currentName: String { name(current) }

        /// An id for a theme of the player's own: lower-case letters, digits and hyphens, not a preset's.
        package static func validID(_ id: String) -> Bool {
            id.range(of: "^[a-z][a-z0-9-]{0,23}$", options: .regularExpression) != nil && ThemePresets.look(id) == nil
        }

        static func parse(_ value: JSON) throws -> Theme {
            let fields = try Configuration.object(value, key, keys: ["current", "mine"])
            var theme = Theme()
            if let mine = fields["mine"] {
                guard case .object(let entries) = mine else { throw Invalid(key + ".mine", L10n.t("app.config.theme.mine.shape.error")) }
                guard entries.count <= maxMine else { throw Invalid(key + ".mine", L10n.t("app.config.theme.mine.full.error", ["max": maxMine])) }
                for (id, entry) in entries {
                    let at = key + ".mine." + id
                    guard validID(id) else { throw Invalid(at, L10n.t("app.config.theme.mine.id.error")) }
                    theme.mine[id] = try ThemeLook.parse(entry, at: at, named: true)
                }
            }
            if let current = fields["current"] {
                guard let id = current.text, theme.look(id) != nil else {
                    throw Invalid(key + ".current", L10n.t("app.config.theme.current.error"))
                }
                theme.current = id
            }
            return theme
        }
        /// Every field (`reference` nil), or only those that differ from it.
        func object(differingFrom reference: Theme?) -> [String: Any] {
            var root: [String: Any] = [:]
            if reference.map({ $0.current != current }) ?? true { root["current"] = current }
            if reference.map({ $0.mine != mine }) ?? true { root["mine"] = mine.mapValues { $0.object(named: true) } }
            return root
        }
    }
}

/// TASTE-605 (`light.followTheme`): the light bar takes the theme's 光. PF-02: there is one theme, the chosen one
/// (`theme.current`); a Profile no longer puts its own on.
extension Configuration {
    /// The light bar's `normal` colour, the chosen theme's 光; nil while `light.followTheme` is off.
    package func themeLight() -> LightRGB? {
        guard light.followTheme, let acid = theme.look(theme.current)?.colors["acid"] else { return nil }
        return LightNames.rgb(acid)
    }
}

extension Configuration.Block {
    /// TASTE-105: the `theme` entry of `Configuration.blocks`. Not a field list (`ConfigurationBlock`): its themes are a
    /// map of the player's own names, and `current` must name one of them or a preset.
    package static let theme = Configuration.Block(themeKey: Configuration.Theme.key)
    private init(themeKey: String) {
        key = themeKey
        parse = { value, c in c.theme = try Configuration.Theme.parse(value) }
        write = { c, reference in c.theme.object(differingFrom: reference?.theme) }
        rows = { [] }
    }
}

/// The eight values of one theme (design.md §3.9), as `config.json` and `dsctl` hold them.
package struct ThemeLook: Equatable {
    /// REFIT (2026-12-05): the slab is a parallelogram and nothing else. The field stays in a theme so that what was
    /// saved or shared before still reads: the two trapezoids it once named (`pastShapes`) are read as a parallelogram.
    package static let shapes = ["para"]
    package static let pastShapes = ["trap", "inv"]
    /// The shape a stored or shared theme names, or nil for a word that never was one.
    package static func readShape(_ word: String) -> String? { shapes.contains(word) || pastShapes.contains(word) ? "para" : nil }
    package static let textures = ["flat", "holo", "glow"]
    /// The five colours, in the order of design.md §3.9: 底 字 板 光 警.
    package static let roles = ["paper", "ink", "slab", "acid", "alert"]
    package static let angles: ClosedRange<Double> = -20...20
    package static let nameLength = 24

    /// The player's name for a theme of their own; empty for a preset (its name is in the dictionary).
    package var name: String
    package var shape: String
    package var angle: Double
    package var tex: String
    /// `#rrggbb`, lower case, one per role.
    package var colors: [String: String]
    /// TASTE-602: the theme it was copied from (a preset's id or one of the player's own), so 恢复 can bring that
    /// theme's values back. Optional: imported themes and older files have none.
    package var from: String?

    package init(name: String = "", shape: String, angle: Double, tex: String, colors: [String: String], from: String? = nil) {
        self.name = name; self.shape = shape; self.angle = angle; self.tex = tex; self.colors = colors; self.from = from
    }

    package static func validName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed == name && name.count <= nameLength && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
    package static func validColor(_ text: String) -> Bool { text.range(of: "^#[0-9a-f]{6}$", options: .regularExpression) != nil }

    package static func parse(_ value: Configuration.JSON, at path: String, named: Bool) throws -> ThemeLook {
        let fields = try Configuration.object(value, path, keys: Set(["shape", "angle", "tex", "colors"] + (named ? ["name", "from"] : [])))
        for required in ["shape", "angle", "tex", "colors"] + (named ? ["name"] : []) where fields[required] == nil {
            throw Configuration.Invalid(path + "." + required, L10n.t("app.config.theme.look.missing.error"))
        }
        var name = ""
        if named {
            guard let text = fields["name"]?.text, validName(text) else {
                throw Configuration.Invalid(path + ".name", L10n.t("app.config.theme.look.name.error", ["max": nameLength]))
            }
            name = text
        }
        var from: String?
        if let given = fields["from"] {
            guard let text = given.text, text.range(of: "^[A-Za-z][A-Za-z0-9-]{0,23}$", options: .regularExpression) != nil else {
                throw Configuration.Invalid(path + ".from", L10n.t("app.config.theme.mine.id.error"))
            }
            from = text
        }
        let colorFields = try Configuration.object(fields["colors"]!, path + ".colors", keys: Set(roles))
        var colors: [String: String] = [:]
        for role in roles {
            guard let text = colorFields[role]?.text, validColor(text) else { throw Configuration.Invalid(path + ".colors." + role, L10n.t("app.config.theme.look.color.error")) }
            colors[role] = text
        }
        return ThemeLook(name: name,
                         shape: readShape(try Configuration.choice(fields["shape"]!, path + ".shape", shapes + pastShapes)) ?? "para",
                         angle: try Configuration.number(fields["angle"]!, path + ".angle", angles),
                         tex: try Configuration.choice(fields["tex"]!, path + ".tex", textures),
                         colors: colors, from: from)
    }

    /// One theme as the page sends it (`saveTheme`): the same checks as the file's.
    package static func parse(object: Any, named: Bool) throws -> ThemeLook {
        guard JSONSerialization.isValidJSONObject(object) else { throw Configuration.Invalid("theme", L10n.t("app.config.theme.look.missing.error")) }
        var parser = try Configuration.Parser(JSONSerialization.data(withJSONObject: object))
        return try parse(parser.parse(), at: "theme", named: named)
    }

    /// As written in `config.json` (and exported by `dsctl theme export`).
    package func object(named: Bool) -> [String: Any] {
        var out: [String: Any] = ["shape": shape, "angle": angle == angle.rounded() ? Int(angle) as Any : angle as Any, "tex": tex, "colors": colors]
        if named { out["name"] = name; if let from { out["from"] = from } }
        return out
    }

    /// 警 held at its floor against 底 (design.md §3.9, guard 3): the same arithmetic as `holdAlert` in
    /// `ui/src/theme/model.ts`, so a value `dsctl` stores is the value the page shows.
    package var held: ThemeLook {
        var out = self
        if let paper = colors["paper"], let alert = colors["alert"] { out.colors["alert"] = ThemeColor.holdAlert(paper: paper, alert: alert) }
        return out
    }
}

/// The colour arithmetic `holdAlert` needs, ported from `ui/src/theme/color.ts` (WCAG luminance and contrast).
package enum ThemeColor {
    /// The lowest contrast 警 may have against 底 (`ALERT_FLOOR` in model.ts).
    package static let alertFloor = 3.0

    static func rgb(_ color: String) -> [Double] {
        [1, 3, 5].map { i in
            let start = color.index(color.startIndex, offsetBy: i)
            return Double(Int(color[start..<color.index(start, offsetBy: 2)], radix: 16) ?? 0)
        }
    }
    static func hex(_ values: [Double]) -> String {
        "#" + values.map { String(format: "%02x", Int(min(255, max(0, $0)).rounded(.toNearestOrAwayFromZero))) }.joined()
    }
    static func mix(_ a: String, _ b: String, _ share: Double) -> String {
        let to = rgb(b)
        return hex(zip(rgb(a), to).map { $0 + ($1 - $0) * share })
    }
    static func lum(_ color: String) -> Double {
        let c = rgb(color).map { v -> Double in let s = v / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    }
    package static func contrast(_ a: String, _ b: String) -> Double {
        let (x, y) = (lum(a), lum(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    /// `holdAlert` of model.ts, step for step.
    package static func holdAlert(paper: String, alert: String) -> String {
        if contrast(alert, paper) >= alertFloor { return alert }
        let toward = contrast("#000000", paper) >= contrast("#ffffff", paper) ? "#000000" : "#ffffff"
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let midway = (lo + hi) / 2
            if contrast(mix(alert, toward, midway), paper) >= alertFloor { hi = midway } else { lo = midway }
        }
        var share = hi, out = mix(alert, toward, share)
        while contrast(out, paper) < alertFloor && share < 1 { share = min(1, share + 1 / 255); out = mix(alert, toward, share) }
        return out
    }
}

/// The seven preset themes of design.md §3.9, read-only. The values are `ui/src/theme/presets.ts`'s;
/// `ui/src/theme/stored.test.tsx` reads this file and fails when the two differ. Names are `theme.preset.<id>.label`.
package enum ThemePresets {
    package struct Preset {
        package let id: String
        package let look: ThemeLook
        package var name: String { L10n.t("theme.preset.\(id).label") }
    }
    static func preset(_ id: String, _ shape: String, _ angle: Double, _ tex: String,
                       _ paper: String, _ ink: String, _ slab: String, _ acid: String, _ alert: String) -> Preset {
        Preset(id: id, look: ThemeLook(shape: shape, angle: angle, tex: tex, colors: ["paper": paper, "ink": ink, "slab": slab, "acid": acid, "alert": alert]))
    }
    package static let all: [Preset] = [
        preset("clearSky", "para", 12, "flat", "#ffffff", "#0b1026", "#0062f2", "#d4ff2a", "#ff4b26"),
        preset("nightFlight", "para", 12, "flat", "#0b1026", "#eef2ff", "#0062f2", "#d4ff2a", "#ff4b26"),
        preset("acidRain", "para", -14, "flat", "#f1efe4", "#0a0a0a", "#c6ff1f", "#4a2bff", "#ff2e6c"),
        preset("redLine", "para", 0, "flat", "#ffffff", "#16181d", "#e41f28", "#19a8f0", "#16181d"),
        preset("concrete", "para", 10, "flat", "#d8d4cc", "#121212", "#121212", "#e4231b", "#e4231b"),
        preset("fogCoast", "para", -8, "holo", "#0a0f14", "#d5e6ee", "#6fd3f0", "#ffb23e", "#ff5a3c"),
        preset("grid", "para", 16, "glow", "#020509", "#ddf7ff", "#19e3ff", "#d4ff2a", "#ff7a1a"),
    ]
    package static let defaultID = "clearSky"
    package static var `default`: Preset { all[0] }
    package static var ids: [String] { all.map(\.id) }
    package static func look(_ id: String) -> ThemeLook? { all.first { $0.id == id }?.look }
}

/// TASTE-603: one theme as a short text, `dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/晴空` — the same
/// format as `ui/src/theme/share.ts` (`1` is its version; the name is the rest of the text as written). What is wrong with
/// a text is said by a dictionary key the page shares (`theme.share.*.error`).
package enum ThemeShare {
    package static let prefix = "dstheme:"
    package static let version = 1

    package struct Problem: Error, Equatable {
        package let key: String
        package let values: [String: String]
        package var text: String { L10n.t(key, values) }
    }

    package static func encode(name: String, _ look: ThemeLook) -> String {
        let angle = look.angle == look.angle.rounded() ? String(Int(look.angle)) : "\((look.angle * 100).rounded() / 100)"
        let colors = ThemeLook.roles.map { (look.colors[$0] ?? "#000000").dropFirst().lowercased() }.joined(separator: "-")
        return "\(prefix)\(version)/\(look.shape)/\(angle)/\(look.tex)/\(colors)/\(name)"
    }

    /// The name and the eight values (警 as written: the caller holds it at its floor), or what is wrong.
    package static func decode(_ input: String) throws -> (name: String, look: ThemeLook) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(prefix) else { throw Problem(key: "theme.share.prefix.error", values: ["prefix": prefix]) }
        let parts = text.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == String(version) else { throw Problem(key: "theme.share.version.error", values: ["version": parts.first ?? "", "known": String(version)]) }
        guard parts.count >= 6 else { throw Problem(key: "theme.share.parts.error", values: [:]) }
        let (angleText, tex, colorText) = (parts[2], parts[3], parts[4])
        let name = parts[5...].joined(separator: "/")
        guard let shape = ThemeLook.readShape(parts[1]) else { throw Problem(key: "theme.share.shape.error", values: ["value": parts[1], "options": ThemeLook.shapes.joined(separator: ", ")]) }
        guard angleText.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil, let angle = Double(angleText), ThemeLook.angles.contains(angle) else {
            throw Problem(key: "theme.share.angle.error", values: ["value": angleText, "min": String(Int(ThemeLook.angles.lowerBound)), "max": String(Int(ThemeLook.angles.upperBound))])
        }
        guard ThemeLook.textures.contains(tex) else { throw Problem(key: "theme.share.tex.error", values: ["value": tex, "options": ThemeLook.textures.joined(separator: ", ")]) }
        let colors = colorText.split(separator: "-", omittingEmptySubsequences: false).map { "#" + $0.lowercased() }
        guard colors.count == ThemeLook.roles.count, colors.allSatisfy(ThemeLook.validColor) else { throw Problem(key: "theme.share.colors.error", values: ["value": colorText]) }
        guard ThemeLook.validName(name) else { throw Problem(key: "theme.share.name.error", values: ["max": String(ThemeLook.nameLength)]) }
        return (name, ThemeLook(name: name, shape: shape, angle: angle, tex: tex, colors: Dictionary(uniqueKeysWithValues: zip(ThemeLook.roles, colors))))
    }
}
