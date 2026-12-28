import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL

/// What AIDA is doing, as its body shows it: the window's 3D controller moves by it (ui/src/aida/moods.ts), and the light bar
/// of the controller in the user's hands shows it too.
package enum AidaMood: String, CaseIterable { case thinking, writing, acting, done, failed }

/// AIDA's light. One colour on one clock for both controllers: the real light bar takes
/// `frame` in the light loop (`LightFeedback.rgb`), and the model takes back what the bar was really given (`body`), so the
/// two never drift apart and everything else the bar shows (the voice while dictating, a macro hint) is on the model too.
package final class AidaLight {
    package static let shared = AidaLight()
    /// How long the notice of an end stays on the bar.
    package static let doneFor = 1.6, failedFor = 3.0
    static let thinking = LightRGB(0.1, 0.4, 1), writing = LightRGB(0.35, 0.8, 1), acting = LightRGB(0, 0.85, 0.6), done = LightRGB(0.48, 0.88, 0.29)

    package var clock: () -> Double = { AppEngine.clock.now }
    private let lock = NSLock()
    private var held: (mood: AidaMood, since: Double)?
    private var bar: (rgb: LightRGB, listening: Bool, at: Double)?
    package init() {}

    package var mood: AidaMood? {
        get { lock.lock(); defer { lock.unlock() }; return held?.mood }
        set {
            let now = clock()
            lock.lock(); defer { lock.unlock() }
            if held?.mood != newValue { held = newValue.map { ($0, now) } }
        }
    }

    package func frame(at now: Double, settings: Configuration.Light) -> LightFrame? {
        lock.lock(); let held = held; lock.unlock()
        return held.flatMap { Self.frame($0.mood, for: now - $0.since, settings: settings) }
    }
    /// `t`: seconds since the mood began. An end begins with the beats of its cue, and wears the colour of the
    /// Agent notices of the same meaning (`light.states.agent-done` / `agent-error`), but for a green of its own while the user
    /// has not chosen one: the shipped notice is pure 00ff00, made to be seen across a room, too harsh on the model.
    package static func frame(_ mood: AidaMood, for t: Double, settings: Configuration.Light) -> LightFrame? {
        let color: LightRGB, level: Double, player: UInt8
        switch mood {
        case .thinking:   // a slow breath; one player light walks to the right and back
            let step = Int(max(0, t) / 0.22) % 8
            (color, level, player) = (thinking, 0.65 - 0.35 * cos(2 * .pi * t / 2.1), 1 << UInt8(min(step, 8 - step)))
        case .writing:    // bright, with an uneven flicker, as words come
            (color, level, player) = (writing, 0.75 + 0.25 * sin(t * 17) * sin(t * 5.3), 0b01110)
        case .acting:     // two beats and a rest
            let beat = max(0, t).truncatingRemainder(dividingBy: 1.4)
            (color, level, player) = (acting, 0.35 + 0.65 * max(exp(-beat * 9), beat > 0.22 ? exp(-(beat - 0.22) * 6) : 0), 0b01010)
        case .done:       // two quick flashes, then it fades
            guard t < doneFor else { return nil }
            color = settings.states["agent-done"]?.color ?? done; player = 0b11111
            level = t < 0.1 ? 1 : t < 0.17 ? 0.1 : 1 - 0.8 * smooth((t - 0.6) / (doneFor - 0.6))
        case .failed:     // two flashes on the cue's two knocks, then a slow red that goes out
            guard t < failedFor else { return nil }
            color = settings.look("agent-error").color ?? LightRGB(1, 0, 0); player = 0b10001
            level = t < 0.12 ? 1 : t < 0.2 ? 0.05 : t < 0.42 ? 1 : (0.55 + 0.35 * cos(2 * .pi * (t - 0.42) / 1.1)) * (1 - 0.8 * smooth((t - 2) / (failedFor - 2)))
        }
        let scale = Float(level * settings.brightness)
        return LightFrame(rgb: LightRGB(color.r * scale, color.g * scale, color.b * scale), player: player, effect: .solid)
    }
    private static func smooth(_ x: Double) -> Double { let k = min(1, max(0, x)); return k * k * (3 - 2 * k) }

    // MARK: The model in the window

    /// The light loop tells what it gave the bar.
    package func shown(_ rgb: LightRGB, listening: Bool, at now: Double) { lock.lock(); bar = (rgb, listening, now); lock.unlock() }
    /// The user is speaking (a dictation runs): AIDA leans in to hear.
    package var listening: Bool {
        let now = clock()
        lock.lock(); defer { lock.unlock() }
        return bar.map { $0.listening && now - $0.at < 0.3 } ?? false
    }
    /// The model's light now: the bar's own colour, or with no controller at hand the mood's; nil when there is neither. The
    /// bar's overall brightness is for a lamp in a room and is taken out again.
    package func body(settings: Configuration.Light) -> LightRGB? {
        let now = clock()
        lock.lock(); let bar = bar; lock.unlock()
        let rgb = bar.flatMap { now - $0.at < 0.3 ? $0.rgb : nil } ?? frame(at: now, settings: settings)?.rgb
        let k = Float(1 / max(0.05, settings.brightness))
        return rgb.map { LightRGB(min(1, $0.r * k), min(1, $0.g * k), min(1, $0.b * k)) }
    }
}
