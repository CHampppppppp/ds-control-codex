// PadOutput.swift — 手柄输出的完整状态：灯条、玩家灯、麦克风灯、扳机、喇叭去向，合成一份报告发出去
//
// XP-107 收尾，从 ds-pad 的 DualSenseHID.swift 搬来，字节和次序不变。写到哪只手柄、控制权在不在另一台电脑，由应用给。
//
// USB 输出报告:report id 0x02,共 63 字节。偏移(含 report id)参照 Linux hid-playstation 与
// nielk1 的 DualSense 扳机效果文档:
//   [1]  valid_flag0: bit2=右扳机效果  bit3=左扳机效果
//   [2]  valid_flag1: bit2=灯条
//   [11] 右扳机模式,[12…21] 右扳机参数
//   [22] 左扳机模式,[23…32] 左扳机参数
//   [3]  右马达(弱,高频)  [4] 左马达(强,低频)(需 valid_flag0 bit0|bit1)
//   [39] valid_flag2: bit1=灯条 setup  bit2=兼容震动(新固件需要)
//   [42] lightbar_setup  [43] 亮度  [45][46][47] 灯条 RGB
// 所有生产触觉先仲裁，再与当前灯色合成完整报告。


import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package final class PadOutput: ControllerFeedback {
    private let connection: () -> HIDConnection
    /// Another computer drives the controller: its reports are written, this one's are dropped.
    private let forwarding: () -> Bool
    /// What else the app forgets with a connection (`clear`).
    private let onClear: () -> Void
    package init(connection: @escaping () -> HIDConnection, forwarding: @escaping () -> Bool = { false }, onClear: @escaping () -> Void = {}) {
        self.connection = connection; self.forwarding = forwarding; self.onClear = onClear
    }

    package lazy var makeHaptics: (ConnectionScheduler) -> HapticPlayback = { [unowned self] in HapticPlayback(scheduler: $0, write: { self.commitHaptics($0) }) }
    package private(set) lazy var haptics = HapticPlayback(write: { [unowned self] in commitHaptics($0) })
    private var buffering = false
    package var ready: Bool { connection().ready && !buffering }
    /// This computer's own feedback. While the other one drives the controller its reports are written instead
    /// (`Handoff.Owner.write`), so these are dropped; `ConnectionRuntime.forwardingChanged` restores them.
    @discardableResult package func send(_ report: [UInt8]) -> HIDResult {
        if forwarding() { return HIDCode.success }
        return buffering ? HIDCode.notReady : connection().send(report)
    }

    // MARK: The connection's side (ControllerFeedback)

    package func prepare(scheduler: ConnectionScheduler) {
        haptics.suspend(); buffering = true; clear()
        haptics = makeHaptics(scheduler)
    }
    package func restore(_ state: DesktopInput.State, at now: Double, light: Bool) {
        lightbarUsed = light
        if light {
            var feedback = LightFeedback(); feedback.update(state, at: now)
            let rgb = feedback.rgb(at: now, listening: false, level: nil, breathe: true, reactive: false)
            lightbar = (UInt8(max(0, min(1, rgb.r)) * 255), UInt8(max(0, min(1, rgb.g)) * 255), UInt8(max(0, min(1, rgb.b)) * 255))
        }
    }
    /// A new connection first sends the unlock report: it turns the voice coils back on if any program (an older
    /// DS Control included) switched them off with "rumble select" 0x02, which the controller keeps until replugged.
    @discardableResult package func commit() -> HIDResult {
        buffering = false
        if connection().transport != .usb { return write() }  // the other computer unlocks its own USB controller
        let unlocked = send(OutputReport.unlock())
        return unlocked == HIDCode.success ? write() : unlocked
    }
    package func resume(enabled: Bool) { haptics.resume(enabled: enabled) }
    /// The controller keeps a trigger's effect for whoever has it next (a game, or nobody after this program ends): it is let
    /// go of while the connection is still there.
    package func suspend() {
        haptics.suspend()
        guard ready, triggerLeft.mode != 0 || triggerRight.mode != 0 else { return }
        triggerLeft = (0, []); triggerRight = (0, [])
        write()
    }
    package func clear() {
        motors = (0, 0)
        triggerRight = (0, []); triggerLeft = (0, []); triggerRightUsed = true; triggerLeftUsed = true
        playerLEDs = nil; micLED = nil   // a reconnected controller starts with them dark: not written until turned on
        lightbarSetupSent = false        // and gets the light-out setup again in its first report
        LightPreview.shared.clear()      // CFG-LIGHT: a lost or new controller never keeps a preview
        onClear()
    }
    package func flush() { write() }
    package func front(app: String?, in configuration: Configuration) { haptics.front(app: app, in: configuration) }
    package func travel(l2: Float, r2: Float) { haptics.travel(l2: l2, r2: r2) }

    @discardableResult package func commitHaptics(_ frame: HapticFrame) -> Bool {
        guard frame.left.count == 11, frame.right.count == 11 else { return false }
        motors = (frame.strong, frame.weak)
        triggerLeft = (frame.left[0], Array(frame.left.dropFirst())); triggerLeftUsed = true
        triggerRight = (frame.right[0], Array(frame.right.dropFirst())); triggerRightUsed = true
        return write() == HIDCode.success
    }
    /// One trigger alone, outside `HapticPlayback` (tests and probes).
    @discardableResult package func apply(_ effect: TriggerEffect, side: TriggerSide) -> HIDResult {
        switch side {
        case .right: triggerRight = effect.modeAndParams; triggerRightUsed = true
        case .left: triggerLeft = effect.modeAndParams; triggerLeftUsed = true
        }
        return write()
    }

    package static func blankReport() -> [UInt8] {
        var report = [UInt8](repeating: 0, count: 63)
        report[0] = 0x02
        return report
    }

    // MARK: 完整输出状态
    //
    // 灯条、扳机共用同一种输出报告。如果各发各的"局部报告",
    // 后到的报告会把先到的字段盖成 0(例如 40 次/秒的灯条更新会把正在播放的震动冲掉)。
    // 所以这里维护一份完整状态,每次改动任何一项,都把整份状态一起发出去(像官方驱动一样)。

    private var lightbar: (r: UInt8, g: UInt8, b: UInt8) = (0, 0, 0)
    private var lightbarUsed = false
    /// The motor timeline of a playback without a voice-coil player (tests only). It goes in bytes 3/4 with no valid
    /// flag, so the controller ignores it; with the voice-coil player it is always 0.
    private var motors: (strong: UInt8, weak: UInt8) = (0, 0)
    private var triggerRight: (mode: UInt8, params: [UInt8]) = (0, [])
    private var triggerLeft: (mode: UInt8, params: [UInt8]) = (0, [])
    private var triggerRightUsed = false
    private var triggerLeftUsed = false

    /// 把完整状态组成一份报告并发送。只对"用过"的功能置 valid 标志,没用过的不去碰。
    @discardableResult
    package func write() -> HIDResult {
        var report = Self.blankReport()
        if lightbarUsed {
            report[2] |= 0x04         // valid_flag1:灯条
            // lightbar_setup「light out」每收到一次就重放一次开机动画的淡出，而那段动画管着**中间那颗玩家灯**：
            // 每 25 ms 发一次，中间那颗就一直被熄掉（CFG-LIGHT 真机验收 2026-11-25：正常状态 00100 不亮）。
            // 所以玩家灯开着时，每次连接只在第一份报告里发一次（同 Linux hid-playstation）；没开时照旧每份都发。
            if playerLEDs == nil || !lightbarSetupSent {
                report[39] |= 0x02    // valid_flag2:lightbar setup
                report[42] = 0x02     // lightbar_setup:取消开机动画,接受自定义颜色
                lightbarSetupSent = true
            }
            report[43] = 0x00         // 亮度:最亮
            report[45] = lightbar.r
            report[46] = lightbar.g
            report[47] = lightbar.b
        }
        // CFG-LIGHT: player lights (valid_flag1 0x10, byte 44: bits 0…4 left to right) and the microphone light (valid_flag1
        // 0x01, byte 9: 0 off, 1 on, 2 pulse) only once turned on in `light`; until then the report is as before. Only the
        // LED itself: power_save_control (byte 10, valid_flag1 0x02) — the real microphone mute — is never touched.
        if let playerLEDs {
            report[2] |= 0x10
            report[44] = playerLEDs & 0x1f
        }
        if let micLED {
            report[2] |= 0x01
            report[9] = micLED
        }
        // 震动走音圈(VoiceCoilHaptics.swift)。永不置 valid_flag0 0x01/0x02 或 valid_flag2 0x04:
        // 0x02「震动选择」会关掉音圈,而且手柄一直记住(docs/voice-coil/README.md)。
        report[3] = motors.weak
        report[4] = motors.strong
        if triggerRightUsed {
            report[1] |= 0x04
            report[11] = triggerRight.mode
            for (i, byte) in triggerRight.params.prefix(10).enumerated() { report[12 + i] = byte }
        }
        if triggerLeftUsed {
            report[1] |= 0x08
            report[22] = triggerLeft.mode
            for (i, byte) in triggerLeft.params.prefix(10).enumerated() { report[23 + i] = byte }
        }
        // TSK-REMIND: USB channels 1/2 go to the built-in speaker only while a reminder speaks (docs/voice-coil/README.md
        // section 3); afterwards one report sends them back to the headphone jack and the route is left alone again.
        if connection().transport == .usb {
            switch speakerRoute {
            case .speaker?: report[1] |= 0x80 | 0x20; report[2] |= 0x80; report[6] = 0x64; report[8] = 0x30; report[38] = 0x02
            case .headphones?: report[1] |= 0x80; report[8] = 0x00
            case nil: break
            }
        }
        let result = send(report)
        if speakerRoute == .headphones { speakerRoute = nil }
        return result
    }

    private var speakerRoute: SpeakerRoute?
    /// TSK-REMIND R1: USB only; Bluetooth speaks through `BluetoothSpeaker`.
    @discardableResult package func routeSpeaker(_ route: SpeakerRoute) -> HIDResult {
        speakerRoute = route
        return write()
    }

    // MARK: 灯条

    /// CFG-LIGHT: the player-light pattern and the microphone light for the next report (written with the bar, by
    /// `Feedback.rgb`). nil: the feature is off; once it was on it stays written (as dark) so turning it off clears it.
    private var playerLEDs: UInt8?
    /// The light-out setup went out on this connection (only matters once the player lights are on; see `flush`).
    private var lightbarSetupSent = false
    private var micLED: UInt8?
    package func stageIndicators(player: UInt8?, mic: UInt8?) {
        if let player { playerLEDs = player & 0x1f } else if playerLEDs != nil { playerLEDs = 0 }
        if let mic { micLED = min(mic, 2) } else if micLED != nil { micLED = 0 }
    }

    @discardableResult
    package func setLightbar(r: UInt8, g: UInt8, b: UInt8) -> HIDResult {
        lightbar = (r, g, b)
        lightbarUsed = true
        return write()
    }
}
