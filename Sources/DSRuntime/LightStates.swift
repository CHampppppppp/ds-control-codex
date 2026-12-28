import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil


/// CFG-CORE · 灯 (LIGHT): the light bar's states. Each state says when it is on and how it looks by default. The look
/// shown is the first color, the first effect and the first player pattern among the states that are on, in priority
/// order (`light.priority`, by default `Names.light`'s order). CFG-LIGHT: every look and the order are configurable
/// (`Configuration.Light`); a new state is one entry here and one place in the list.
package struct LightBarState {
    package typealias Effect = LightLook.Effect
    /// What the states are decided from.
    package struct Input {
        package var enabled: Bool, sticksEnabled: Bool, hinted: Bool
        package var listening: Bool, level: Float?, reactive: Bool, breathe: Bool
        package var agent: AgentKind?
        /// CFG-LIGHT: the controller's battery is at or under `light.lowBatteryPercent` and not charging.
        package var lowBattery = false
        /// CFG-LIGHT: the controller is on the other Mac and drives this one (`ControllerTransport.remote`).
        package var forwarding = false
        /// CFG-LIGHT: states a playing reminder turned on (its `light`).
        package var forced: Set<String> = []
        package init(enabled: Bool, sticksEnabled: Bool, hinted: Bool, listening: Bool, level: Float?, reactive: Bool, breathe: Bool, agent: AgentKind? = nil, lowBattery: Bool = false, forwarding: Bool = false, forced: Set<String> = []) {
            self.enabled = enabled; self.sticksEnabled = sticksEnabled; self.hinted = hinted; self.listening = listening; self.level = level; self.reactive = reactive; self.breathe = breathe; self.agent = agent; self.lowBattery = lowBattery; self.forwarding = forwarding; self.forced = forced
        }
    }
    package let name: String
    package var look: LightLook
    /// A notice: `duration` applies (the macro hint, the agent notices).
    package var timed = false
    package let active: (Input) -> Bool
    package var color: LightRGB? { look.color }
    package var effect: Effect? { look.effect }

    package init(name: String, look: LightLook, timed: Bool = false, active: @escaping (Input) -> Bool) {
        self.name = name; self.look = look; self.timed = timed; self.active = active
    }
    /// A state whose look is only a color and an effect.
    package init(name: String, color: LightRGB? = nil, effect: Effect? = nil, active: @escaping (Input) -> Bool) {
        self.init(name: name, look: .init(color: color, effect: effect), active: active)
    }
}

extension Names {
    // The player-light patterns only show once `light.playerLEDs` is on (default off: CFG-LIGHT rule 5).
    package static let light = Names(
        lightStates: [
            // Desktop control off: orange, steady; player lights dark.
            .init(name: "off", look: .init(color: .init(1, 0.45, 0), effect: .solid, player: 0b00000)) { !$0.enabled },
            // Dictating with the meter running: the brightness follows the voice; the color stays.
            .init(name: "listening-voice", look: .init(effect: .reactive, min: 0.2, max: 1, curve: 1.4)) { $0.listening && $0.reactive && $0.level != nil },
            // Just entered or left the macro layer: cyan for 0.3 s; every player light.
            .init(name: "macro-hint", look: .init(color: .init(0, 1, 1), effect: .solid, duration: 0.3, player: 0b11111), timed: true) { $0.hinted },
            // An external script's notice, while nothing else is going on: the two outer player lights.
            .init(name: "agent-error", look: .init(color: .init(1, 0, 0), effect: .solid, player: 0b10001), timed: true) { !$0.listening && !$0.hinted && $0.agent == .error },
            .init(name: "agent-approval", look: .init(color: .init(1, 1, 0), effect: .solid, player: 0b10001), timed: true) { !$0.listening && !$0.hinted && $0.agent == .approval },
            .init(name: "agent-done", look: .init(color: .init(0, 1, 0), effect: .solid, player: 0b10001), timed: true) { !$0.listening && !$0.hinted && $0.agent == .done },
            // Dictating without the meter: a quicker breath; the middle three player lights.
            .init(name: "listening", look: .init(effect: .breathe, period: 1.2, player: 0b01110)) { $0.listening },
            // CFG-LIGHT (new): battery low; by default only the leftmost player light, the bar unchanged.
            .init(name: "low-battery", look: .init(player: 0b00001)) { $0.lowBattery },
            // CFG-LIGHT (new): the controller drives the other Mac; by default only the rightmost player light.
            .init(name: "forwarding", look: .init(player: 0b10000)) { $0.forwarding },
            // Sticks locked: purple; the second and fourth player lights.
            .init(name: "sticks-locked", look: .init(color: .init(0.55, 0, 1), player: 0b01010)) { !$0.sticksEnabled },
            // Everything normal: blue, breathing slowly; the middle player light (like player 1).
            .init(name: "normal", look: .init(color: .init(0, 0.3, 1), effect: .breathe, period: 4, player: 0b00100)) { _ in true },
        ],
        lightPriority: ["off", "listening-voice", "macro-hint", "agent-error", "agent-approval", "agent-done", "listening",
                        "low-battery", "forwarding", "sticks-locked", "normal"])
}

/// What the light shows at one moment: the bar's color (brightness included) and the player-light pattern.
package struct LightFrame: Equatable {
    package var rgb: LightRGB
    package var player: UInt8
    /// The look whose effect is used (for a notice's duration and the editor).
    package var effect: LightLook.Effect
    package init(rgb: LightRGB, player: UInt8, effect: LightLook.Effect) { self.rgb = rgb; self.player = player; self.effect = effect }
}

extension Names.Table {
    /// The color and brightness for this moment, with the shipped looks and order.
    package func light(_ input: LightBarState.Input, at now: Double) -> LightRGB {
        frame(input, at: now, settings: Configuration.Light()).rgb
    }
    /// CFG-LIGHT: the frame for this moment with the configured looks, order, agent choices and app colors.
    /// TASTE-605: `theme` is the worn theme's 光, which `normal` takes while `light.followTheme` is on.
    package func frame(_ input: LightBarState.Input, at now: Double, settings: Configuration.Light, app: String? = nil, theme: LightRGB? = nil) -> LightFrame {
        let on = settings.order(self).compactMap { name -> (String, LightLook)? in
            guard let state = lightStates[name], state.active(input) || input.forced.contains(name) else { return nil }
            return (name, settings.look(name, in: self, app: app, theme: theme))
        }
        let color = on.lazy.compactMap(\.1.color).first ?? .init(0, 0, 0)
        let look = on.lazy.first(where: { $0.1.effect != nil })?.1 ?? LightLook(effect: .solid, max: 1)
        let scale = look.scale(at: now, level: input.level, breathe: input.breathe) * Float(settings.brightness)
        return .init(rgb: .init(color.r * scale, color.g * scale, color.b * scale),
                     player: on.lazy.compactMap(\.1.player).first ?? 0, effect: look.effect ?? .solid)
    }
}
