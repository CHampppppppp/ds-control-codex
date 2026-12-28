import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

// MARK: - 自适应扳机

package enum TriggerSide { case left, right }

package enum TriggerEffect {
    case off
    /// 二段"墙"(实测手感段落清晰,当前保险扳机用它):
    /// 前段几乎无阻力 → 中段(zone 3…6)明显的墙 → 扣穿后骤然释放。
    /// 实测 R2 从 0.5 到 0.7 要约 0.44 秒,而 0.3→0.5、0.7→0.9 各只要 0.04~0.1 秒。
    case wall
    /// 实验:阻尼 + 段落。前段阻尼逐步增大(zone 2…4),中段是墙(zone 5…6),之后释放。
    /// 使用 0x21 多区间反馈模式,尚未在真机上验证手感,细节后续再调。
    case damped
    /// 自定义 Weapon:start∈[2,7],end∈[start+1,8],strength∈[1,8]
    case weapon(start: Int, end: Int, strength: Int)

    package var modeAndParams: (UInt8, [UInt8]) {
        switch self {
        case .off:
            return (0x00, [])
        case .wall:
            return (0x25, TriggerEffect.weaponParams(start: 3, end: 6, strength: 8))
        case .damped:
            //                      zone: 0  1  2  3  4  5  6  7  8  9
            return (0x21, TriggerEffect.multiZoneParams([0, 0, 1, 2, 3, 7, 8, 0, 0, 0]))
        case let .weapon(start, end, strength):
            return (0x25, TriggerEffect.weaponParams(start: start, end: end, strength: strength))
        }
    }

    /// Weapon(0x25):参数 = 起止 zone 的位掩码(16 位)+ 力度-1
    package static func weaponParams(start: Int, end: Int, strength: Int) -> [UInt8] {
        let zones: UInt16 = (1 << UInt16(start)) | (1 << UInt16(end))
        return [UInt8(zones & 0xFF), UInt8(zones >> 8), UInt8(max(1, min(8, strength)) - 1)]
    }

    /// 多区间反馈(0x21):strengths 共 10 个区间,0=无阻力,1…8=力度。
    /// 参数 = 生效区间位掩码(16 位)+ 每区间 3 位力度-1(32 位)
    package static func multiZoneParams(_ strengths: [Int]) -> [UInt8] {
        var active: UInt16 = 0
        var packed: UInt32 = 0
        for (i, s) in strengths.prefix(10).enumerated() where s > 0 {
            active |= 1 << UInt16(i)
            packed |= UInt32((max(1, min(8, s)) - 1) & 0x7) << UInt32(3 * i)
        }
        return [UInt8(active & 0xFF), UInt8(active >> 8),
                UInt8(packed & 0xFF), UInt8((packed >> 8) & 0xFF),
                UInt8((packed >> 16) & 0xFF), UInt8((packed >> 24) & 0xFF)]
    }
}
