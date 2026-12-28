import DSConfig
import Foundation

/// TASTE-103: the page tells native code which theme it is wearing. `theme` is the page's eight values, `derived` what
/// derive() made of them; native code takes both as they are and passes them to every window (``ThemeHub``).
/// `themeShown` changes nothing on disk.
///
/// TASTE-105: the page stores the theme in `config.json` (`theme`, `Configuration+Theme.swift`). `useTheme` wears a
/// preset or one of the player's own; `saveTheme` writes one of their own (`theme: null` removes it; removing the one
/// being worn puts 晴空 back on). 警 is held at its floor, as `dsctl` holds it. The page switches when the configuration
/// it is sent changes, so a switch from here, `dsctl` or 撤销 looks and sounds the same.
extension PageBridge {
    package static let themeCommands: [String: Command] = [
        "themeShown": .init(["theme", "derived"]) { request in
            guard let theme = DerivedTheme(theme: request.payload["theme"], derived: request.payload["derived"]) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            request.finish(true, ["changed": ThemeHub.shared.show(theme)])
        },
        "useTheme": .init(["id"]) { request in
            guard let id = request.payload["id"] as? String, request.bridge.store.current.theme.look(id) != nil else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.theme.none.error")); return
            }
            request.bridge.writeSettings(request, { $0.theme.current = id }) { ["current": id] }
        },
        "saveTheme": .init(["id", "theme"]) { request in
            let theme = request.bridge.store.current.theme
            guard let id = request.payload["id"] as? String, Configuration.Theme.validID(id) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.config.theme.mine.id.error")); return
            }
            if request.payload["theme"] is NSNull {
                guard theme.mine[id] != nil else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.theme.none.error")); return }
                request.bridge.writeSettings(request, { c in
                    c.theme.mine[id] = nil
                    if c.theme.current == id { c.theme.current = ThemePresets.defaultID }
                }) { ["removed": id] }
                return
            }
            let look: ThemeLook
            do { look = try ThemeLook.parse(object: request.payload["theme"] as Any, named: true).held }
            catch { request.fail("INVALID_MESSAGE", (error as? Configuration.Invalid)?.description ?? L10n.t("app.appBridge.payload.error")); return }
            guard theme.mine[id] != nil || theme.mine.count < Configuration.Theme.maxMine else {
                request.fail("INVALID_MESSAGE", L10n.t("app.config.theme.mine.full.error", ["max": Configuration.Theme.maxMine])); return
            }
            request.bridge.writeSettings(request, { $0.theme.mine[id] = look }) { ["id": id, "theme": look.object(named: true)] }
        },
    ]
}
