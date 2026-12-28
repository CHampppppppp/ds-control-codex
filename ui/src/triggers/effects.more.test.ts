// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/effects.more.test.ts 原样搬来。
// 扳机编码的补充测试（A8 补充，本仓新增）：上游自带用例在 effects.test.ts / curves.test.ts。
// 这里逐个效果类型覆盖编码、解码、预览曲线与预设文件解析的边界。
import { describe, expect, it } from 'vitest'
import {
  EFFECT_GROUPS, EFFECT_LABELS, TriggerMode, curveFrequency, curveValue, decodeTrigger, defaultEffect, effectGroup,
  effectProfile, encodeTrigger, toCurveEffect, type TriggerEffect, type TriggerEffectType,
} from './effects'
import { parsePresets, serializePresets } from './presets'

const TYPES = Object.keys(EFFECT_LABELS) as TriggerEffectType[]
const OFF = [TriggerMode.Off, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]

describe('trigger effects · every type', () => {
  it('every type has a group (unknown → raw) and a default that encodes to 11 valid bytes', () => {
    for (const t of TYPES) {
      expect(EFFECT_GROUPS.some((g) => g.id === effectGroup(t))).toBe(true)
      const b = encodeTrigger(defaultEffect(t))
      expect(b).toHaveLength(11)
      for (const x of b) expect(Number.isInteger(x) && x >= 0 && x <= 255).toBe(true)
    }
    expect(effectGroup('nope' as TriggerEffectType)).toBe('raw')
  })

  it('every type draws a preview within 0..1 of the requested length', () => {
    for (const t of TYPES) {
      const { force, vibration } = effectProfile(defaultEffect(t), 50)
      expect(force).toHaveLength(50)
      for (const v of [...force, ...vibration]) expect(v >= 0 && v <= 1).toBe(true)
    }
  })

  it('bow, galloping and machine put their parameters where the reference generator does', () => {
    expect(encodeTrigger({ type: 'bow', start: 1, end: 6, strength: 6, snapForce: 8 }))
      .toEqual([TriggerMode.Bow, 0x42, 0x00, 5 | (7 << 3), 0, 0, 0, 0, 0, 0, 0])
    expect(encodeTrigger({ type: 'galloping', start: 1, end: 9, firstFoot: 2, secondFoot: 5, frequency: 4 }))
      .toEqual([TriggerMode.Galloping, 0x02, 0x02, 5 | (2 << 3), 4, 0, 0, 0, 0, 0, 0])
    expect(encodeTrigger({ type: 'machine', start: 1, end: 9, amplitudeA: 4, amplitudeB: 7, frequency: 20, period: 8 }))
      .toEqual([TriggerMode.Machine, 0x02, 0x02, 4 | (7 << 3), 20, 8, 0, 0, 0, 0, 0])
  })

  it('zero strength, zero amplitude or zero frequency means off', () => {
    const offs: TriggerEffect[] = [
      { type: 'feedback', position: 3, strength: 0 },
      { type: 'weapon', start: 3, end: 6, strength: 0 },
      { type: 'vibration', position: 2, amplitude: 0, frequency: 30 },
      { type: 'vibration', position: 2, amplitude: 5, frequency: 0 },
      { type: 'multiFeedback', strengths: new Array(10).fill(0) },
      { type: 'multiVibration', frequency: 40, amplitudes: [] },
      { type: 'forceCurve', points: [] },
    ]
    for (const e of offs) expect(encodeTrigger(e)).toEqual(OFF)
  })

  it('raw bytes are clamped to 0..255 and padded to 11', () => {
    expect(encodeTrigger({ type: 'raw', bytes: [0x21, 300, -4, 1.4] })).toEqual([0x21, 255, 0, 1, 0, 0, 0, 0, 0, 0, 0])
  })

  it('a vibration curve picks the frequency of the zone the trigger is in', () => {
    const e: TriggerEffect = { type: 'vibrationCurve', frequency: 30, points: [{ x: 0, y: 6, f: 20 }, { x: 10, y: 6, f: 200 }] }
    expect(encodeTrigger(e, 0)[9]).toBeLessThan(encodeTrigger(e, 9)[9])
    expect(encodeTrigger(e)[9]).toBe(encodeTrigger(e, 0)[9])
  })
})

describe('trigger effects · decode', () => {
  it('decodes off, feedback, vibration and weapon; falls back to raw', () => {
    expect(decodeTrigger(OFF)).toEqual({ type: 'off' })
    expect(decodeTrigger(encodeTrigger({ type: 'multiVibration', frequency: 40, amplitudes: [0, 0, 2, 4, 6, 8, 6, 4, 2, 0] })))
      .toEqual({ type: 'multiVibration', frequency: 40, amplitudes: [0, 0, 2, 4, 6, 8, 6, 4, 2, 0] })
    expect(decodeTrigger(encodeTrigger({ type: 'weapon', start: 2, end: 5, strength: 8 }))).toEqual({ type: 'weapon', start: 2, end: 5, strength: 8 })
    // weapon with three zones set is not something we can express → raw
    const odd = [TriggerMode.Weapon, 0b1110, 0, 3, 0, 0, 0, 0, 0, 0, 0]
    expect(decodeTrigger(odd)).toEqual({ type: 'raw', bytes: odd })
    expect(decodeTrigger([TriggerMode.SimpleFeedback, 1])).toEqual({ type: 'raw', bytes: [TriggerMode.SimpleFeedback, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0] })
  })

  it('raw bytes of a known mode preview like the decoded effect', () => {
    const w: TriggerEffect = { type: 'weapon', start: 2, end: 5, strength: 8 }
    expect(effectProfile({ type: 'raw', bytes: encodeTrigger(w) })).toEqual(effectProfile(w))
    expect(effectProfile({ type: 'raw', bytes: [0x02, 1, 2] }).force.every((v) => v === 0)).toBe(true)
  })
})

describe('trigger effects · curves', () => {
  it('empty curves read as zero or the fallback; vertical steps take the later point', () => {
    expect(curveValue([], 3)).toBe(0)
    expect(curveFrequency([], 3, 77)).toBe(77)
    expect(curveFrequency([{ x: 1, y: 3 }], 3, 77)).toBe(77)
    expect(curveValue([{ x: 0, y: 0 }, { x: 2, y: 1 }, { x: 2, y: 7 }, { x: 5, y: 7 }], 2)).toBe(7)
  })

  it('only slider-style effects turn into curves', () => {
    for (const t of ['weapon', 'bow', 'galloping', 'machine', 'raw', 'off'] as const) {
      const e = defaultEffect(t)
      expect(toCurveEffect(e)).toBe(e)
    }
    expect(toCurveEffect({ type: 'feedback', position: 3, strength: 0 })).toEqual({ type: 'off' })
    expect(toCurveEffect(defaultEffect('multiVibration')).type).toBe('vibrationCurve')
  })
})

describe('trigger presets · file parsing', () => {
  it('accepts a bare array of byte arrays or of presets, and fills in names and triggers', () => {
    const fromBytes = parsePresets(JSON.stringify([encodeTrigger({ type: 'weapon', start: 2, end: 5, strength: 8 })]))
    expect(fromBytes[0]).toMatchObject({ name: 'Preset 1', trigger: 'both', effect: { type: 'weapon' } })
    const fromRaw = parsePresets(JSON.stringify([{ raw: encodeTrigger({ type: 'multiFeedback', strengths: [0, 0, 8, 8, 8, 8, 8, 8, 8, 8] }) }, {}]))
    expect(fromRaw[0].effect.type).toBe('forceCurve')
    expect(fromRaw[1]).toMatchObject({ name: 'Preset 2', trigger: 'both', effect: { type: 'off' } })
  })

  it('rejects files that are not preset files', () => {
    expect(() => parsePresets('{"hello":1}')).toThrow()
  })

  it('vibration curves keep their per-zone frequencies in the file', () => {
    const text = serializePresets([{ name: 'v', trigger: 'R2', effect: defaultEffect('vibrationCurve'), raw: [] }])
    expect(JSON.parse(text).presets[0].zoneFrequencies).toHaveLength(10)
  })
})
