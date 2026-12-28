import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// CFG-LIGHT · 灯光小页的实时预览：页面把正在做的灯（一个 `LightLook`）交给 App，灯条（和打开时的玩家灯）在租期内显示它，
/// 盖过真实状态——只有「总开关关」的橙色不让（`LightFeedback.rgb`）。页面每 0.5 秒续一次；不续（翻走小页、离开 Workshop、
/// 页面关了或卡住）`lease` 秒后自己回到真实状态；断开或换手柄（`PadOutput.clear`）立刻清掉。
package final class LightPreview {
    package static let shared = LightPreview()
    package static let lease = 1.5
    /// 「跟音量」预览时没有人在说话：用一个 1.5 秒的起伏代替音量，看得出曲线。
    package static let fakeVoicePeriod = 1.5

    package private(set) var look: LightLook?
    private var until = -Double.infinity
    package var clock: () -> Double = { AppEngine.clock.now }

    /// Shows `look` (its color must be set) for another lease, or for `seconds` (AC-COVER B6: `dsctl try light`);
    /// nil ends the preview at once.
    package func show(_ look: LightLook?, for seconds: Double = LightPreview.lease) {
        guard let look else { clear(); return }
        self.look = look; until = clock() + seconds
    }
    package func clear() { look = nil; until = -Double.infinity }
    package func active(at now: Double) -> Bool { look != nil && now < until }

    /// The frame the preview shows now, or nil when there is none (or it lapsed).
    package func frame(at now: Double, settings: Configuration.Light) -> LightFrame? {
        guard let look, now < until else { if look != nil { clear() }; return nil }
        let color = look.color ?? .init(0, 0, 0)
        let voice = Float(0.5 + 0.5 * sin(2 * .pi * now / Self.fakeVoicePeriod))
        let scale = look.scale(at: now, level: voice, breathe: true) * Float(settings.brightness)
        return .init(rgb: .init(color.r * scale, color.g * scale, color.b * scale), player: look.player ?? 0, effect: look.effect ?? .solid)
    }

    /// A look from the page: the same JSON (and checks) as `light.states.<name>`, read against `normal`'s rules
    /// (no duration), with a color required.
    package static func look(_ value: Configuration.JSON, _ path: String) throws -> LightLook {
        let fields = try Configuration.object(value, path, keys: Configuration.Light.lookKeys)
        var stripped = fields; stripped["duration"] = nil
        let parsed = try Configuration.Light.parseStates(.object(["normal": .object(stripped)]), path)
        let look = parsed["normal"] ?? Names.table.lightStates["normal"]!.look
        guard look.color != nil else { throw Configuration.Invalid(path + ".color", L10n.t("app.lightPreview.color.error")) }
        return look
    }
}
