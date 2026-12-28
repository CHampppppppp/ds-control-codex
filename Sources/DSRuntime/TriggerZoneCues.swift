// CFG-TRIGGER · 扳机小页自己的音圈提示（维护人规则：每个新事件都有一个音圈提示，音圈 = PCM，不用马达）。Workshop 已有的
// 事件（选中、保存、删除、试听开 / 关……）走 `workshopEvent`；这里只是扳机页独有的几个，页面用 `triggerEvent` 发。
// 初版形状：短、彼此分得清，留给真机调。
import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package enum TriggerCue: String, CaseIterable {
    case wallHold = "wall-hold"     // calibration: a hold against the wall was recorded
    case wallMove = "wall-move"     // calibration: the wall moved to another zone (let go first)
    case calibrated                 // calibration: the line was fitted and saved
    case point                      // a curve point added or removed
    case imported = "import", exported = "export"
    case pick                       // workbench: the next / previous control point is selected
    case grab, drop                 // workbench: ✕ took hold of the point / let it go
    case nudge                      // workbench: the held point moved one step (or a frequency step)
    case edge                       // workbench: no further (first / last point, end of the range, too few points)

    package var event: String { "trigger-" + rawValue }

    package func render(strength s: Double) -> (L: [Float], R: [Float]) {
        let grains: [Grain]
        switch self {
        case .wallHold:   grains = [Grain.tap(amp: 0.45 * s, pan: 0, freq: 260)]
        case .wallMove:   grains = [Grain(freq: 140, freqEnd: 240, duration: 0.08, attack: 0.01, decay: 0.04, amp: 0.4 * s, pan: 0)]
        case .calibrated: grains = [Grain.tap(amp: 0.4 * s, pan: -0.4, freq: 220), Grain.tap(amp: 0.45 * s, pan: 0.4, freq: 300).after(0.08),
                                    Grain.tap(amp: 0.5 * s, pan: 0, freq: 380).after(0.16)]
        case .point:      grains = [Grain.tap(amp: 0.3 * s, pan: 0, freq: 320)]
        case .imported:   grains = [Grain(freq: 100, freqEnd: 220, duration: 0.1, attack: 0.02, decay: 0.05, amp: 0.4 * s, pan: 0)]
        case .exported:   grains = [Grain(freq: 220, freqEnd: 120, duration: 0.1, attack: 0.02, decay: 0.05, amp: 0.4 * s, pan: 0)]
        case .pick:       grains = [Grain.tap(amp: 0.25 * s, pan: 0, freq: 200)]
        case .grab:       grains = [Grain(freq: 160, freqEnd: 260, duration: 0.05, attack: 0.005, decay: 0.03, amp: 0.4 * s, pan: 0)]
        case .drop:       grains = [Grain(freq: 260, freqEnd: 160, duration: 0.05, attack: 0.005, decay: 0.03, amp: 0.35 * s, pan: 0)]
        case .nudge:      grains = [Grain.tap(amp: 0.22 * s, pan: 0, freq: 420)]
        case .edge:       grains = [Grain(freq: 90, freqEnd: 70, duration: 0.06, attack: 0.005, decay: 0.04, amp: 0.45 * s, pan: 0)]
        }
        return VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains, seed: 23))
    }
}

private extension Grain {
    func after(_ seconds: Double) -> Grain { var grain = self; grain.delay = seconds; return grain }
}
