import Foundation

/// CFG-CORE · 外观: the controller's look on the page (`appearance`), and which apps get the controller (`handBack`,
/// `handBackRules`).
extension Configuration {
    package struct Appearance: ConfigurationBlock {
        package static let key = "appearance"
        /// The shell color, `#rrggbb` (was UserDefaults `controllerAppearance`).
        package var shell = "#ffffff"
        /// Follow the connected controller's own color.
        package var follow = true
        /// UNIFY: the colour of the web selection in the browser (the dots, the ring), `#rrggbb`.
        package var web = "#4b6bfb"
        /// TASTE-703: the interface's language. `system` (the default, and what a file without it means) follows the
        /// Mac's preferred languages; `zh-Hans` and `en` lock it. A language whose dictionary is not complete is not
        /// picked (`L10n.isComplete`): the interface stays in Chinese until it is.
        package var language = "system"
        package init() {}
        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .text("shell", L10n.t("app.config.appearance.shell.label"), \.shell, pattern: "^#[0-9a-f]{6}$", maxLength: 7, kind: "color"),
            .bool("follow", L10n.t("app.config.appearance.follow.label"), \.follow),
            .text("web", L10n.t("app.config.appearance.web.label"), \.web, pattern: "^#[0-9a-f]{6}$", maxLength: 7, kind: "color"),
            .choice("language", L10n.t("app.config.appearance.language.label"), \.language, ["system", "zh-Hans", "en"],
                    labels: ["system": L10n.t("app.config.appearance.language.system.name"), "zh-Hans": L10n.t("app.config.appearance.language.zh.name"), "en": L10n.t("app.config.appearance.language.en.name")]),
        ]
    }
    /// How `HandBack.looksLikeGame` decides an app is a game, for apps `handBack` doesn't list.
    package struct HandBackRules: ConfigurationBlock {
        package static let key = "handBackRules"
        package var steam = true, gameCategory = true, steamPath = true
        package init() {}
        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .bool("steam", L10n.t("app.config.appearance.steam.label"), \.steam),
            .bool("gameCategory", L10n.t("app.config.appearance.gameCategory.label"), \.gameCategory),
            .bool("steamPath", L10n.t("app.config.appearance.steamPath.label"), \.steamPath),
        ]
    }
    /// Apps that get the controller when in front (true), or never do although they look like games (false).
    package static func overlayHandBack(_ root: [String: JSON], into result: inout Self) throws {
        if let value = root["handBack"] {
            guard case .object(let entries) = value, entries.count <= 64 else { throw Invalid("handBack", L10n.t("app.config.appearance.handBack.shape.error")) }
            for (id, value) in entries {
                guard AppRef.isValidKey(id, legacy: { id in (1...255).contains(id.utf8.count) && id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }) }) else {
                    throw Invalid("handBack." + id, L10n.t("app.config.appearance.handBack.bundle.error"))
                }
                guard case .bool(let on) = value else { throw Invalid("handBack." + id, L10n.t("app.config.appearance.handBack.value.error")) }
                result.handBack[id] = on
            }
        }
    }
}
