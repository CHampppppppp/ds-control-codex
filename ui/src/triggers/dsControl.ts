// DS Control 的扳机预设，搬到试验程序的扳机页里用上游的效果模型编辑与试听（R6）。
//
// dsControlPresets.json 是 DS Control Sources/ds-pad/HapticPresets.swift 内置 JSON 里 trigger 不为空的条目，原样抽出
// （name / feel / purpose / trigger）。CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）搬来，按 main（e4367fa，
// 24 个，多了 pad-section-step）重新抽出；SETTINGS-REACH 补上 pad-drawer-pull（25 个）。Swift 侧 TriggerZoneEffectTests 断言这 24 个经新模型字节不变。
// dsControlBytes 逐行移植 HapticTrigger.bytes()，toEffect 把它映射到上游 TriggerEffect；
// dsControl.test.ts 断言两者编码出的 11 字节一致（唯一差别：「关」DS Control 发模式 0x00，上游发 0x05）。

import type { TriggerEffect } from './effects'
import { encodeTrigger } from './effects'
import presets from './dsControlPresets.json'
import { t } from '../i18n'

export type DsTrigger =
  | { kind: 'off' }
  | { kind: 'feedback'; position: number; strength: number }
  | { kind: 'weapon'; start: number; end: number; strength: number }
  | { kind: 'vibration'; position: number; amplitude: number; frequencyHz: number }
  | { kind: 'slope'; start: number; end: number; startStrength: number; endStrength: number }
  | { kind: 'multiPosition'; strengths: number[] }
  | { kind: 'bow'; start: number; end: number; strength: number; snapForce: number }
  | { kind: 'galloping'; start: number; end: number; firstFoot: number; secondFoot: number; frequency: number }
  | { kind: 'machine'; start: number; end: number; amplitudeA: number; amplitudeB: number; frequency: number; period: number }

export interface DsPreset {
  name: string
  feel: string
  purpose: string
  trigger: DsTrigger
}

/** The table is data shared with the app (bytes checked against it); the name shown comes from the dictionary
 *  (`trigger.preset.<name>.name`), the table's own `feel` only when the dictionary has none. */
export const DS_CONTROL_PRESETS = (presets as DsPreset[]).map(preset => ({ ...preset, feel: t.has('trigger.preset', `${preset.name}.name`) ? t.of('trigger.preset', `${preset.name}.name`) : preset.feel }))

/** HapticTrigger.bytes() 的移植。参数范围由 DS Control 解码时校验，这里假定已合法。 */
export function dsControlBytes(t: DsTrigger): number[] {
  const block = new Array(11).fill(0)
  if (t.kind === 'off') return block
  if (t.kind === 'bow' || t.kind === 'galloping' || t.kind === 'machine') {
    const mask = (1 << t.start) | (1 << t.end)
    block[1] = mask & 255
    block[2] = mask >> 8
    if (t.kind === 'bow') {
      block[0] = 0x22
      block[3] = (t.strength - 1) | ((t.snapForce - 1) << 3)
    } else if (t.kind === 'galloping') {
      block[0] = 0x23
      block[3] = t.secondFoot | (t.firstFoot << 3)
      block[4] = t.frequency
    } else {
      block[0] = 0x27
      block[3] = t.amplitudeA | (t.amplitudeB << 3)
      block[4] = t.frequency
      block[5] = t.period
    }
    return block
  }
  if (t.kind === 'weapon') {
    if (t.strength <= 0) return block
    const zones = (1 << t.start) | (1 << t.end)
    block[0] = 0x25
    block[1] = zones & 255
    block[2] = zones >> 8
    block[3] = t.strength - 1
    return block
  }
  let zones = new Array(10).fill(0)
  switch (t.kind) {
    case 'feedback':
      for (let i = t.position; i <= 9; i++) zones[i] = t.strength
      break
    case 'vibration':
      if (t.frequencyHz <= 0) return block
      for (let i = t.position; i <= 9; i++) zones[i] = t.amplitude
      break
    case 'multiPosition':
      zones = [...t.strengths]
      break
    case 'slope':
      for (let i = t.start; i <= 9; i++) {
        const f = (Math.min(i, t.end) - t.start) / (t.end - t.start)
        zones[i] = Math.round(t.startStrength + f * (t.endStrength - t.startStrength))
      }
      break
  }
  let active = 0
  let packed = 0
  zones.forEach((s, i) => {
    if (s > 0) {
      active |= 1 << i
      packed = (packed + (s - 1) * 2 ** (3 * i)) >>> 0
    }
  })
  if (active === 0) return block
  block[0] = t.kind === 'vibration' ? 0x26 : 0x21
  block[1] = active & 255
  block[2] = active >> 8
  for (let i = 0; i < 4; i++) block[3 + i] = Math.floor(packed / 2 ** (8 * i)) & 255
  if (t.kind === 'vibration') block[9] = t.frequencyHz
  return block
}

/** 映射到上游效果，保留可编辑的参数形状（多段 → multiFeedback，其余同名）。 */
export function toEffect(t: DsTrigger): TriggerEffect {
  switch (t.kind) {
    case 'off':
      return { type: 'off' }
    case 'feedback':
      return { type: 'feedback', position: t.position, strength: t.strength }
    case 'weapon':
      return { type: 'weapon', start: t.start, end: t.end, strength: t.strength }
    case 'vibration':
      return { type: 'vibration', position: t.position, amplitude: t.amplitude, frequency: t.frequencyHz }
    case 'slope':
      return { type: 'slope', start: t.start, end: t.end, startStrength: t.startStrength, endStrength: t.endStrength }
    case 'multiPosition':
      return { type: 'multiFeedback', strengths: [...t.strengths] }
    case 'bow':
      return { type: 'bow', start: t.start, end: t.end, strength: t.strength, snapForce: t.snapForce }
    case 'galloping':
      return { type: 'galloping', start: t.start, end: t.end, firstFoot: t.firstFoot, secondFoot: t.secondFoot, frequency: t.frequency }
    case 'machine':
      return { type: 'machine', start: t.start, end: t.end, amplitudeA: t.amplitudeA, amplitudeB: t.amplitudeB, frequency: t.frequency, period: t.period }
  }
}

/** 「关」的两种写法都算关：DS Control 全 0，上游模式 0x05。 */
export function isOff(bytes: number[]) {
  return (bytes[0] === 0x00 || bytes[0] === 0x05) && bytes.slice(1).every((b) => b === 0)
}

/** 比较两段扳机字节，忽略「关」的写法差别。 */
export function sameTrigger(a: number[], b: number[]) {
  return (isOff(a) && isOff(b)) || (a.length === b.length && a.every((v, i) => v === b[i]))
}

export const encodePreset = (p: DsPreset) => encodeTrigger(toEffect(p.trigger))
