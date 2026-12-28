import Foundation

/// CFG-CORE · 灯 (LIGHT): the `light` block. The light states and their default looks and order are in `LightStates.swift`.
/// CFG-LIGHT: every state's look (`states`), the order (`priority`), which state each external-script notice shows
/// (`agent`), each app's own `normal` color (`apps`), the player lights, the microphone light and the overall brightness.
extension Configuration {
    package struct Light: ConfigurationBlock {
        package static let key = "light"
        package static let maxApps = 64
        /// The light bar at all (was `--no-light`).
        package var enabled = true
        /// Write the light bar over HID (was `--no-hid-light`).
        package var hid = true
        /// Breathe while idle (was `--no-breathe`).
        package var breathe = true
        /// Follow the voice while dictating (was `--no-reactive`).
        package var reactive = true
        /// The voice meter: light starts `gateDB` above the noise floor and is brightest `rangeDB` higher. Setting
        /// `floorDB` / `ceilDB` (dBFS) switches to that fixed range (was `--mic-gate` … `--mic-ceil`).
        package var gateDB = 8.0, rangeDB = 20.0
        package var floorDB: Double?, ceilDB: Double?
        /// CFG-LIGHT: the light bar's overall brightness (multiplies every state).
        package var brightness = 1.0
        /// CFG-LIGHT: show each state's pattern on the five player lights (off: never written, as before).
        package var playerLEDs = false
        /// CFG-LIGHT: the microphone light while dictating or recording: `off` (never written, as before), `on`, `pulse`.
        package var micLED = "off"
        /// CFG-LIGHT: `low-battery` is on at or under this percent while not charging.
        package var lowBatteryPercent = BatteryWatch.low
        /// CFG-LIGHT: the looks the user changed (state name → whole look); a look equal to the shipped one is dropped.
        package var states: [String: LightLook] = [:]
        /// CFG-LIGHT: the order, highest first; nil: the shipped order.
        package var priority: [String]?
        /// CFG-LIGHT: which state's look each external-script notice shows (default `agent-<kind>`).
        package var agent: [String: String] = [:]
        /// CFG-LIGHT: an app's own `normal` color while it is in front (bundle id → color).
        package var apps: [String: LightRGB] = [:]
        /// TASTE-605: the `normal` state takes the colour of the theme being worn (its 光, `acid`) instead of its own or
        /// the front app's, and changes with every theme change. Off (the default): exactly as before.
        package var followTheme = false
        package init() {}

        package static var fields: [ConfigurationField<Self>] {
            let names = ConfigNames.shipped.lightPriority
            return [
                .bool("enabled", L10n.t("app.config.light.enabled.label"), \.enabled),
                .bool("hid", L10n.t("app.config.light.hid.label"), \.hid),
                .bool("breathe", L10n.t("app.config.light.breathe.label"), \.breathe),
                .bool("reactive", L10n.t("app.config.light.reactive.label"), \.reactive),
                .number("brightness", L10n.t("app.config.light.brightness.label"), \.brightness, 0.05...1, step: 0.05),
                .bool("followTheme", L10n.t("app.config.light.followTheme.label"), \.followTheme),
                .bool("playerLEDs", L10n.t("app.config.light.playerLEDs.label"), \.playerLEDs),
                .choice("micLED", L10n.t("app.config.light.micLED.label"), \.micLED, ["off", "on", "pulse"], labels: ["off": L10n.t("app.config.light.micLED.off.name"), "on": L10n.t("app.config.light.micLED.on.name"), "pulse": L10n.t("app.config.light.micLED.pulse.name")]),
                .integer("lowBatteryPercent", L10n.t("app.config.light.lowBatteryPercent.label"), \.lowBatteryPercent, 1...99),
                .number("meter.gateDB", L10n.t("app.config.light.meter.gateDB.label"), \.gateDB, 0...40, step: 1),
                .number("meter.rangeDB", L10n.t("app.config.light.meter.rangeDB.label"), \.rangeDB, 3...60, step: 1),
                .optionalNumber("meter.floorDB", L10n.t("app.config.light.meter.floorDB.label"), \.floorDB, -100...0),
                .optionalNumber("meter.ceilDB", L10n.t("app.config.light.meter.ceilDB.label"), \.ceilDB, -100...0),
            ] + AgentKind.allCases.map { kind in
                .init(name: "agent." + kind.rawValue, label: L10n.t("app.config.light.agent.label", ["label": kind.label]),
                      parse: { block, value, path in
                          let name = try Configuration.choice(value, path, names)
                          block.agent[kind.rawValue] = name == kind.event ? nil : name   // stored only when it differs
                      },
                      write: { $0.agentState(kind) }, equal: { $0.agentState(kind) == $1.agentState(kind) },
                      setting: ["kind": "choice", "options": names.map { ["value": $0, "label": LightNames.label($0)] }])
            } + [
                .init(name: "priority", label: L10n.t("app.config.light.priority.label"), parse: { block, value, path in
                          let order = try parsePriority(value, path)
                          block.priority = order == ConfigNames.shipped.lightPriority ? nil : order
                      },
                      write: { $0.order() }, equal: { $0.order() == $1.order() },
                      setting: ["kind": "lightPriority"]),
                .init(name: "states", label: L10n.t("app.config.light.states.label"), parse: { $0.states = try parseStates($1, $2) },
                      write: { $0.states.mapValues(LightNames.json) }, equal: { $0.states == $1.states },
                      setting: ["kind": "lightStates", "defaults": LightNames.defaults]),
                .init(name: "apps", label: L10n.t("app.config.light.apps.label"), parse: { $0.apps = try parseApps($1, $2) },
                      write: { $0.apps.mapValues { ["normal": LightNames.hex($0)] } }, equal: { $0.apps == $1.apps },
                      setting: ["kind": "lightApps"]),
            ]
        }
        package func check(at path: String) throws {
            if let floorDB, let ceilDB, floorDB >= ceilDB { throw Invalid(path + ".meter.ceilDB", L10n.t("app.config.light.meter.order.error")) }
        }

        // MARK: Reading the table

        /// The order in effect.
        package func order(_ names: ConfigNames = .shipped) -> [String] { priority ?? names.lightPriority }
        package func agentState(_ kind: AgentKind) -> String { agent[kind.rawValue] ?? kind.event }
        /// The look a state shows: the user's or the shipped one; an agent state shows the state it was pointed at, and
        /// `normal` takes the front app's own color. TASTE-605: with `followTheme` on, `normal` takes `theme` (the worn
        /// theme's 光) instead, over the app's colour.
        package func look(_ name: String, in names: ConfigNames = .shipped, app: String? = nil, theme: LightRGB? = nil) -> LightLook {
            var source = name
            if let kind = AgentKind.allCases.first(where: { $0.event == name }) { source = agentState(kind) }
            var look = states[source] ?? names.lightStates[source]?.look ?? .init()
            if name == "normal", let app, let color = apps[app] { look.color = color }
            if name == "normal", followTheme, let theme { look.color = theme }
            return look
        }

        // MARK: Parsing

        package static func parsePriority(_ value: JSON, _ path: String) throws -> [String] {
            guard case .array(let items) = value else { throw Invalid(path, L10n.t("app.config.light.priority.shape.error")) }
            let names = try items.enumerated().map { index, item in
                guard let name = item.text, ConfigNames.shipped.lightStates[name] != nil else { throw Invalid(path + "[\(index)]", L10n.t("app.config.light.state.unknown.error")) }
                return name
            }
            guard Set(names).count == names.count else { throw Invalid(path, L10n.t("app.config.light.priority.duplicate.error")) }
            guard Set(names) == Set(ConfigNames.shipped.lightPriority) else {
                throw Invalid(path, L10n.t("app.config.light.priority.incomplete.error", ["states": ConfigNames.shipped.lightPriority.joined(separator: " / ")]))
            }
            return names
        }

        package static let lookKeys: Set<String> = ["color", "effect", "period", "min", "max", "curve", "duty", "duration", "player"]
        package static func parseStates(_ value: JSON, _ path: String) throws -> [String: LightLook] {
            guard case .object(let entries) = value else { throw Invalid(path, L10n.t("app.config.light.states.shape.error")) }
            var result: [String: LightLook] = [:]
            for (name, value) in entries {
                let at = path + "." + name
                guard let state = ConfigNames.shipped.lightStates[name] else { throw Invalid(at, L10n.t("app.config.light.state.unknown.error")) }
                let fields = try Configuration.object(value, at, keys: lookKeys)
                var look = state.look
                if let v = fields["color"] { look.color = try color(v, at + ".color", inherit: true, shipped: state.look.color) }
                if let v = fields["effect"] {
                    let text = try Configuration.choice(v, at + ".effect", ["inherit"] + LightLook.Effect.allCases.map(\.rawValue))
                    look.effect = LightLook.Effect(rawValue: text)
                }
                if let v = fields["period"] { look.period = try Configuration.number(v, at + ".period", 0.1...30) }
                if let v = fields["min"] { look.min = try Configuration.number(v, at + ".min", 0...1) }
                if let v = fields["max"] { look.max = try Configuration.number(v, at + ".max", 0...1) }
                if let v = fields["curve"] { look.curve = try Configuration.number(v, at + ".curve", 0.2...5) }
                if let v = fields["duty"] { look.duty = try Configuration.number(v, at + ".duty", 0.05...0.95) }
                if let v = fields["duration"] {
                    guard state.timed else { throw Invalid(at + ".duration", L10n.t("app.config.light.states.duration.error")) }
                    if case .null = v { look.duration = nil } else { look.duration = try Configuration.number(v, at + ".duration", 0.05...30) }
                }
                if let v = fields["player"] {
                    let text = try Configuration.text(v, at + ".player", matching: "^([01]{5}|inherit)$", maxLength: 7)
                    look.player = text == "inherit" ? nil : LightNames.player(text)
                }
                guard look.min <= look.max else { throw Invalid(at + ".min", L10n.t("app.config.light.states.minMax.error")) }
                if look != state.look { result[name] = look }
            }
            return result
        }

        package static func parseApps(_ value: JSON, _ path: String) throws -> [String: LightRGB] {
            guard case .object(let entries) = value, entries.count <= maxApps else { throw Invalid(path, L10n.t("app.config.light.apps.shape.error", ["maxApps": maxApps])) }
            var result: [String: LightRGB] = [:]
            for (bundle, value) in entries {
                let at = path + "." + bundle
                guard AppRef.isValidKey(bundle) else { throw Invalid(at, L10n.t("app.config.light.apps.bundle.error")) }
                let fields = try Configuration.object(value, at, keys: ["normal"])
                guard let normal = fields["normal"] else { throw Invalid(at + ".normal", L10n.t("app.config.light.apps.color.error")) }
                result[bundle] = try color(normal, at + ".normal", inherit: false, shipped: nil)!
            }
            return result
        }

        /// `#rrggbb` (or `inherit`). The shipped colors are not whole bytes (0.3 blue …): the hex the page shows for one
        /// reads back as exactly that color, so saving a look unchanged changes nothing.
        package static func color(_ value: JSON, _ path: String, inherit: Bool, shipped: LightRGB?) throws -> LightRGB? {
            let text = try Configuration.text(value, path, matching: inherit ? "^(#[0-9a-f]{6}|inherit)$" : "^#[0-9a-f]{6}$", maxLength: 7)
            if text == "inherit" { return nil }
            if let shipped, LightNames.hex(shipped) == text { return shipped }
            return LightNames.rgb(text)
        }
    }
}

/// CFG-LIGHT: names, labels and the JSON form of a look (for the page and for writing the file).
package enum LightNames {
    @PerLanguage package static var labels: [String: String] = [
        "off": L10n.t("app.config.light.off.name"), "listening-voice": L10n.t("app.config.light.listening-voice.name"), "macro-hint": L10n.t("app.config.light.macro-hint.name"), "agent-error": L10n.t("app.config.light.agent-error.name"),
        "agent-approval": L10n.t("app.config.light.agent-approval.name"), "agent-done": L10n.t("app.config.light.agent-done.name"), "listening": L10n.t("app.config.light.listening.name"), "low-battery": L10n.t("app.config.light.low-battery.name"),
        "forwarding": L10n.t("app.config.light.forwarding.name"), "sticks-locked": L10n.t("app.config.light.sticks-locked.name"), "normal": L10n.t("app.config.light.normal.name"),
    ]
    package static func label(_ name: String) -> String { labels[name] ?? name }
    package static func hex(_ c: LightRGB) -> String {
        func byte(_ v: Float) -> String { String(format: "%02x", Int((min(1, max(0, v)) * 255).rounded())) }
        return "#" + byte(c.r) + byte(c.g) + byte(c.b)
    }
    package static func rgb(_ hex: String) -> LightRGB {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return .init(Float((value >> 16) & 0xff) / 255, Float((value >> 8) & 0xff) / 255, Float(value & 0xff) / 255)
    }
    package static func player(_ text: String) -> UInt8 {
        text.enumerated().reduce(0) { bits, item in item.element == "1" ? bits | UInt8(1 << item.offset) : bits }
    }
    package static func pattern(_ bits: UInt8) -> String { String((0..<5).map { bits & (1 << $0) != 0 ? "1" : "0" } as [Character]) }   // XP-103: `as [Character]`, one overload on every system (XP-003 row 12)
    package static func json(_ look: LightLook) -> [String: Any] {
        var o: [String: Any] = ["color": look.color.map(hex) ?? "inherit", "effect": look.effect?.rawValue ?? "inherit",
                                "period": look.period, "min": look.min, "max": look.max, "curve": look.curve, "duty": look.duty,
                                "player": look.player.map(pattern) ?? "inherit"]
        if let duration = look.duration { o["duration"] = duration }
        return o
    }
    /// Every state's shipped look, label and whether it is a notice, in the shipped order (the page's starting point).
    package static var defaults: [[String: Any]] {
        ConfigNames.shipped.lightPriority.compactMap { name in
            ConfigNames.shipped.lightStates[name].map { ["name": name, "label": label(name), "timed": $0.timed, "look": json($0.look)] }
        }
    }
}

extension AgentKind {
    package var label: String { switch self { case .done: L10n.t("app.config.light.agent.done.name"); case .approval: L10n.t("app.config.light.agent.approval.name"); case .error: L10n.t("app.config.light.agent.error.name") } }
}
