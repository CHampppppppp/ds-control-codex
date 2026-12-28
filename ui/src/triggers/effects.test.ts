// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/effects.test.ts 原样搬来。
// 移植自上游 DualSense Haptic Designer（提交 e4653e82，MIT）tests/protocol.test.ts 的「trigger effects」一段，用例原样，只改 import。
// 其余各段不移植：crc32 与蓝牙报告（蓝牙不在范围内）；USB 输出报告与输入报告由 Swift 侧覆盖
// （Tests/VoiceCoilTests 的 OutputReport / InputReport 测试）。

import { describe, expect, it } from 'vitest'
import { decodeTrigger, effectProfile, encodeTrigger, slopeStrengths } from './effects'
import { makePreset, parsePresets, serializePresets } from './presets'

describe('trigger effects', () => {
  it('encodes Off', () => {
    expect(encodeTrigger({ type: 'off' })).toEqual([0x05, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
  })

  it('encodes Feedback(position 0, strength 8) like the reference generator', () => {
    // all 10 zones active (0x3FF), force 7 in every 3-bit slot
    const b = encodeTrigger({ type: 'feedback', position: 0, strength: 8 })
    expect(b[0]).toBe(0x21)
    expect(b[1] | (b[2] << 8)).toBe(0x3ff)
    const packed = (b[3] | (b[4] << 8) | (b[5] << 16) | (b[6] << 24)) >>> 0
    expect(packed).toBe(0x3fffffff)
  })

  it('encodes Weapon start/end/strength', () => {
    expect(encodeTrigger({ type: 'weapon', start: 2, end: 5, strength: 8 })).toEqual([0x25, 0x24, 0x00, 7, 0, 0, 0, 0, 0, 0, 0])
  })

  it('encodes Vibration with frequency at byte 9', () => {
    const b = encodeTrigger({ type: 'vibration', position: 5, amplitude: 4, frequency: 40 })
    expect(b[0]).toBe(0x26)
    expect(b[1] | (b[2] << 8)).toBe(0b1111100000)
    expect(b[9]).toBe(40)
  })

  it('round-trips multi-feedback through decode', () => {
    const strengths = [0, 1, 2, 3, 4, 5, 6, 7, 8, 0]
    const d = decodeTrigger(encodeTrigger({ type: 'multiFeedback', strengths }))
    expect(d).toEqual({ type: 'multiFeedback', strengths })
  })

  it('slope ramps between strengths', () => {
    expect(slopeStrengths(0, 9, 1, 8)).toEqual([1, 2, 3, 4, 5, 5, 6, 7, 8, 8].map((_, i) => Math.round(1 + (7 * i) / 9)))
  })

  it('profile graph is zero before feedback start', () => {
    const { force } = effectProfile({ type: 'feedback', position: 5, strength: 8 }, 100)
    expect(force[10]).toBe(0)
    expect(force[90]).toBe(1)
  })

  it('preset JSON round-trips bytes', () => {
    const list = [
      makePreset('Pistol', 'R2', { type: 'weapon', start: 4, end: 7, strength: 8 }),
      makePreset('Ramp', 'L2', { type: 'forceCurve', points: [{ x: 1, y: 0 }, { x: 9, y: 8 }] }),
      makePreset('Gallop', 'both', { type: 'galloping', start: 0, end: 9, firstFoot: 2, secondFoot: 5, frequency: 3 }),
    ]
    const back = parsePresets(serializePresets(list))
    expect(back.map((p) => p.raw)).toEqual(list.map((p) => encodeTrigger(p.effect)))
  })
})
