// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/dsControl.test.ts 搬来；现在有 25 个带扳机的预设（多了 pad-section-step 和 pad-drawer-pull）。
import { describe, expect, it } from 'vitest'
import { decodeTrigger, encodeTrigger, toCurveEffect } from './effects'
import { DS_CONTROL_PRESETS, dsControlBytes, encodePreset, isOff, sameTrigger, toEffect, type DsTrigger } from './dsControl'

const block = (head: number[]) => [...head, ...new Array(11 - head.length).fill(0)]

describe('DS Control 扳机编码移植', () => {
  // DS Control main Tests/ds-padTests/HapticPresetsTests.swift 里写死的期望字节，原样搬来
  const fixed: [DsTrigger, number[]][] = [
    [{ kind: 'off' }, block([0])],
    [{ kind: 'feedback', position: 2, strength: 2 }, block([0x21, 252, 3, 64, 146, 36, 9])],
    [{ kind: 'weapon', start: 3, end: 6, strength: 8 }, block([0x25, 72, 0, 7])],
    [{ kind: 'vibration', position: 2, amplitude: 1, frequencyHz: 8 }, [0x26, 252, 3, 0, 0, 0, 0, 0, 0, 8, 0]],
    [{ kind: 'slope', start: 2, end: 8, startStrength: 1, endStrength: 5 }, block([0x21, 252, 3, 0, 18, 109, 36])],
    [{ kind: 'multiPosition', strengths: [0, 0, 1, 2, 3, 7, 8, 0, 0, 0] }, block([0x21, 124, 0, 0, 34, 31, 0])],
    [{ kind: 'feedback', position: 9, strength: 8 }, block([0x21, 0, 2, 0, 0, 0, 56])],
    [{ kind: 'weapon', start: 2, end: 8, strength: 1 }, block([0x25, 4, 1, 0])],
    [{ kind: 'vibration', position: 9, amplitude: 8, frequencyHz: 255 }, [0x26, 0, 2, 0, 0, 0, 56, 0, 0, 255, 0]],
    [{ kind: 'bow', start: 0, end: 1, strength: 1, snapForce: 1 }, block([0x22, 3, 0, 0])],
    [{ kind: 'bow', start: 7, end: 8, strength: 8, snapForce: 8 }, block([0x22, 128, 1, 63])],
    [{ kind: 'bow', start: 1, end: 7, strength: 5, snapForce: 8 }, block([0x22, 130, 0, 60])],
    [{ kind: 'galloping', start: 0, end: 1, firstFoot: 0, secondFoot: 1, frequency: 1 }, block([0x23, 3, 0, 1, 1])],
    [{ kind: 'galloping', start: 8, end: 9, firstFoot: 6, secondFoot: 7, frequency: 255 }, block([0x23, 0, 3, 55, 255])],
    [{ kind: 'galloping', start: 2, end: 9, firstFoot: 1, secondFoot: 5, frequency: 20 }, block([0x23, 4, 2, 13, 20])],
    [{ kind: 'machine', start: 0, end: 1, amplitudeA: 0, amplitudeB: 0, frequency: 1, period: 0 }, block([0x27, 3, 0, 0, 1, 0])],
    [{ kind: 'machine', start: 8, end: 9, amplitudeA: 7, amplitudeB: 7, frequency: 255, period: 255 }, block([0x27, 0, 3, 63, 255, 255])],
    [{ kind: 'machine', start: 1, end: 9, amplitudeA: 1, amplitudeB: 7, frequency: 35, period: 10 }, block([0x27, 2, 2, 57, 35, 10])],
  ]

  it.each(fixed)('DS Control 写死的期望字节 %j', (t, expected) => {
    expect(dsControlBytes(t)).toEqual(expected)
  })

  it.each(fixed)('映射到上游效果后编码一致 %j', (t, expected) => {
    expect(sameTrigger(encodeTrigger(toEffect(t)), expected)).toBe(true)
  })

  it('强度 0 / 频率 0 / 全 0 段落都编码成关', () => {
    const offs: DsTrigger[] = [
      { kind: 'feedback', position: 0, strength: 0 },
      { kind: 'weapon', start: 2, end: 8, strength: 0 },
      { kind: 'vibration', position: 0, amplitude: 0, frequencyHz: 255 },
      { kind: 'vibration', position: 0, amplitude: 8, frequencyHz: 0 },
      { kind: 'multiPosition', strengths: new Array(10).fill(0) },
    ]
    for (const t of offs) {
      expect(dsControlBytes(t)).toEqual(block([0]))
      expect(isOff(encodeTrigger(toEffect(t)))).toBe(true)
    }
  })
})

describe('DS Control 扳机预设', () => {
  it('抽出了全部 25 个带扳机的预设，名字不重复', () => {
    expect(DS_CONTROL_PRESETS).toHaveLength(25)
    expect(new Set(DS_CONTROL_PRESETS.map((p) => p.name)).size).toBe(25)
    expect(DS_CONTROL_PRESETS[0]).toMatchObject({ name: 'confirm-wall', feel: '确认墙' })
  })

  it.each(DS_CONTROL_PRESETS.map((p) => [p.name, p] as const))('%s：上游编码 = DS Control 编码', (_, p) => {
    const bytes = encodePreset(p)
    expect(bytes).toEqual(dsControlBytes(p.trigger))
    expect(isOff(bytes)).toBe(false)
  })

  it('解码再编码不变（上游编辑器打开后不改参数，发出去的字节与 DS Control 一样）', () => {
    for (const p of DS_CONTROL_PRESETS) {
      const bytes = encodePreset(p)
      expect(encodeTrigger(decodeTrigger(bytes))).toEqual(bytes)
    }
  })

  it('转成曲线（扳机页 setEffect 的做法）字节不变', () => {
    for (const p of DS_CONTROL_PRESETS) expect(encodeTrigger(toCurveEffect(toEffect(p.trigger)))).toEqual(dsControlBytes(p.trigger))
  })

  it('关的两种写法', () => {
    expect(isOff(block([0]))).toBe(true)
    expect(isOff(block([5]))).toBe(true)
    expect(isOff(block([5, 1]))).toBe(false)
    expect(sameTrigger(block([0]), block([5]))).toBe(true)
    expect(sameTrigger(block([0x21, 1]), block([0x21, 2]))).toBe(false)
  })
})
