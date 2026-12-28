import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Color decisions only; main owns the single light loop and the existing output backends.
package struct LightFeedback {
    /// AC-CORE: the color type is the library's (`LightRGB`, used by the configuration's looks).
    package typealias RGB = LightRGB
    /// CFG-LIGHT: what the light reads besides the desktop state — the configuration, the controller's battery and
    /// link, the front app, a playing reminder's light. The app fills them in at startup; tests replace them.
    package struct Environment {
        package var settings: () -> Configuration.Light = { Configuration.live.light }
        package var battery: () -> (level: Int, charging: Bool)? = { nil }
        package var forwarding: () -> Bool = { false }
        package var app: () -> String? = { nil }
        /// TASTE-605: the chosen theme's 光 while `light.followTheme` is on.
        package var theme: () -> LightRGB? = { Configuration.live.themeLight() }
        /// The light state a playing reminder asked for (`reminders.items[].light`), if any.
        package var reminderLight: () -> String? = { nil }
        /// Stillness countdown/blocked alert light for Agent computer use (`AgentStillnessGuard`).
        package var stillnessLight: (Double, Configuration.Light) -> LightFrame? = { _, _ in nil }
        /// GO-5: the light of a `dsctl go` run (PickCore's `PickGoLight`; the App wires it).
        package var goRunLight: (Double, Configuration.Light) -> LightFrame? = { _, _ in nil }
        package init(settings: @escaping () -> Configuration.Light = { Configuration.live.light },
                     battery: @escaping () -> (level: Int, charging: Bool)? = { nil }, forwarding: @escaping () -> Bool = { false },
                     app: @escaping () -> String? = { nil }, theme: @escaping () -> LightRGB? = { Configuration.live.themeLight() },
                     reminderLight: @escaping () -> String? = { nil }) {
            self.settings = settings; self.battery = battery; self.forwarding = forwarding
            self.app = app; self.theme = theme; self.reminderLight = reminderLight
        }
    }
    package static var environment = Environment()
    /// Takes the player lights and the microphone light for the same report as the bar (`PadOutput.stageIndicators`).
    package static var indicators: (_ player: UInt8?, _ mic: UInt8?) -> Void = { _, _ in }

    package init() {}
    private var state = DesktopInput.State()
    private var hint: DesktopInput.Layer?
    private var hintUntil = 0.0
    package func hasHint(at now: Double) -> Bool { state.enabled && now < hintUntil && hint != nil }

    package mutating func update(_ state: DesktopInput.State, transition: DesktopInput.Layer? = nil, at now: Double) {
        self.state = state
        if !state.enabled { hint = nil; hintUntil = 0 }
        else if let transition, transition == .macro {
            hint = transition
            // CFG-LIGHT: `light.states.macro-hint.duration` (0.3 s as shipped).
            hintUntil = now + (Self.environment.settings().look("macro-hint").duration ?? 0.3)
        }
    }

    /// The states and their priority are in `LightStates.swift` (CFG-CORE · 灯); their looks in `light` (CFG-LIGHT).
    /// While the Workshop light page previews a look, that look shows instead (`LightPreview`), except while desktop
    /// control is off. The player and microphone lights are staged for the same report as the bar.
    package func rgb(at now: Double, listening: Bool = false, level: Float? = nil,
             breathe: Bool = true, reactive: Bool = true, agent: AgentKind? = nil) -> RGB {
        let environment = Self.environment, settings = environment.settings()
        var input = LightBarState.Input(enabled: state.enabled, sticksEnabled: state.sticksEnabled, hinted: hasHint(at: now),
                                        listening: listening, level: level, reactive: reactive, breathe: breathe, agent: agent)
        if let battery = environment.battery() { input.lowBattery = !battery.charging && battery.level <= settings.lowBatteryPercent }
        input.forwarding = environment.forwarding()
        if let light = environment.reminderLight() { input.forced = [light] }
        var frame = Names.table.frame(input, at: now, settings: settings, app: settings.apps.isEmpty ? nil : environment.app(),
                                      theme: settings.followTheme ? environment.theme() : nil)
        // AIDA's turn, while the bar has nothing nearer to say (the voice, a hint, an outside notice, a reminder).
        if state.enabled, !listening, !input.hinted, agent == nil, input.forced.isEmpty, let aida = AidaLight.shared.frame(at: now, settings: settings) { frame = aida }
        // GO-5: a `dsctl go` run's tier colour and progress (PickCore state/PickGoLight.swift); the stillness alarm goes over it.
        if state.enabled, let run = environment.goRunLight(now, settings) { frame = run }
        if state.enabled, let stillness = environment.stillnessLight(now, settings) { frame = stillness }
        if state.enabled, let preview = LightPreview.shared.frame(at: now, settings: settings) { frame = preview }
        Self.indicators(settings.playerLEDs ? frame.player : nil,
                                     settings.micLED == "off" ? nil : listening ? (settings.micLED == "pulse" ? 2 : 1) : 0)
        AidaLight.shared.shown(frame.rgb, listening: listening, at: now)
        return frame.rgb
    }
}
