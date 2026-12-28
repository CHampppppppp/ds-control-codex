// 移植自音圈实验室 `ds-control-voicecoil` @ 9f0ab4e 的 `lab-ui/src/protocol.ts`：参数类型、取值范围、clamp 与
// cleanGrain / cleanClip / cleanVoicing。只取触感参数部分（实验室的消息、输入帧、连续声部不搬）；范围按硬件底线收紧
// （CFG-HAPTIC 需求 5，与 HapticCueLibrary.swift 的 HapticLimits 一致）：单个提示 ≤ 3 秒、振幅 ≤ 1.5、片段时长 ≤ 3 秒。
// 页面按它夹紧；原生侧用同样的范围校验，越界整份拒收。

export type Waveform = 'sine' | 'square' | 'triangle' | 'saw'
export type PulseGrain = 'tap' | 'thump' | 'impact'

export const RANGES = {
  /** 颗粒 / 撞击振幅：合成器最后软限幅；上限收紧到 1.5（实验室 4） */
  amp: [0, 1.5],
  pan: [-1, 1],
  pitch: [0.25, 4],
  freq: [10, 2000],
  duration: [0.001, 2],
  decay: [0.0005, 2],
  attack: [0, 0.5],
  noise: [0, 1],
  partial: [0.5, 8],
  delay: [0, 3],
  q: [0.1, 30],
  amRate: [0, 200],
  amDepth: [0, 1],
  voicingHz: [20, 1000],
  attackMS: [0, 50],
  releaseMS: [0, 200],
  /** 片段时长：收紧到 3 秒（实验室 10） */
  clipDuration: [0.01, 3],
  clipGain: [0, 3],
  /** 片段起音 / 释放：收紧到 3 秒（实验室 10） */
  clipEnvelope: [0, 3],
  releaseCurve: [0.1, 10],
  pulseRate: [0.1, 100],
  unit: [0, 1],
  /** 素材层增益 */
  gain: [0, 2],
  /** 事件力度倍数 */
  eventGain: [0.1, 1.5],
  /** 层的起点 */
  at: [0, 3],
} as const satisfies Record<string, readonly [number, number]>

export type RangeName = keyof typeof RANGES

export interface Grain {
  freq: number
  freqEnd?: number
  duration: number
  attack?: number
  decay: number
  amp: number
  pan: number
  noise?: number
  partial?: number
  delay?: number
}

/** 马达手感的载波与包络（实验室的 Voicing；增益由力度给，所以这里不存）。 */
export interface Voicing { lowHz: number; highHz: number; attackMS: number; releaseMS: number; gain?: number }

export type ClipSource =
  | { kind: 'tone'; wave: Waveform; freqStart: number; freqEnd: number; amRate: number; amDepth: number }
  | { kind: 'noise'; freqStart: number; freqEnd: number; q: number; amRate: number; amDepth: number }
  | { kind: 'pulses'; grain: PulseGrain; material: string; rateStart: number; rateEnd: number; jitter: number; spread: number; doublet: boolean; pitch: number }

export interface Clip {
  name: string
  duration: number
  gain: number
  attack: number
  release: number
  releaseCurve: number
  panStart: number
  panEnd: number
  source: ClipSource
}

export function clamp(v: number, name: RangeName): number {
  const [lo, hi] = RANGES[name]
  if (!Number.isFinite(v)) return lo
  return Math.min(hi, Math.max(lo, v))
}

const GRAIN_RANGES: Record<keyof Grain, RangeName> = {
  freq: 'freq', freqEnd: 'freq', duration: 'duration', attack: 'attack', decay: 'decay',
  amp: 'amp', pan: 'pan', noise: 'noise', partial: 'partial', delay: 'delay',
}

/** 夹紧颗粒参数；可选字段为 undefined 时不出现。 */
export function cleanGrain(g: Grain): Grain {
  const out: Record<string, number> = {}
  for (const key of Object.keys(GRAIN_RANGES) as (keyof Grain)[]) {
    const v = g[key]
    if (v !== undefined) out[key] = clamp(v, GRAIN_RANGES[key])
  }
  return out as unknown as Grain
}

export function cleanVoicing(v: Voicing): Voicing {
  return {
    lowHz: clamp(v.lowHz, 'voicingHz'), highHz: clamp(v.highHz, 'voicingHz'),
    attackMS: clamp(v.attackMS, 'attackMS'), releaseMS: clamp(v.releaseMS, 'releaseMS'),
  }
}

export function cleanClip(c: Clip): Clip {
  const s = c.source
  let source: ClipSource
  switch (s.kind) {
    case 'tone':
      source = { kind: 'tone', wave: s.wave, freqStart: clamp(s.freqStart, 'freq'), freqEnd: clamp(s.freqEnd, 'freq'),
        amRate: clamp(s.amRate, 'amRate'), amDepth: clamp(s.amDepth, 'amDepth') }
      break
    case 'noise':
      source = { kind: 'noise', freqStart: clamp(s.freqStart, 'freq'), freqEnd: clamp(s.freqEnd, 'freq'), q: clamp(s.q, 'q'),
        amRate: clamp(s.amRate, 'amRate'), amDepth: clamp(s.amDepth, 'amDepth') }
      break
    case 'pulses':
      source = { kind: 'pulses', grain: s.grain, material: s.material, rateStart: clamp(s.rateStart, 'pulseRate'),
        rateEnd: clamp(s.rateEnd, 'pulseRate'), jitter: clamp(s.jitter, 'unit'), spread: clamp(s.spread, 'unit'),
        doublet: s.doublet, pitch: clamp(s.pitch, 'pitch') }
      break
  }
  return {
    name: c.name || 'clip', duration: clamp(c.duration, 'clipDuration'), gain: clamp(c.gain, 'clipGain'),
    attack: clamp(c.attack, 'clipEnvelope'), release: clamp(c.release, 'clipEnvelope'), releaseCurve: clamp(c.releaseCurve, 'releaseCurve'),
    panStart: clamp(c.panStart, 'pan'), panEnd: clamp(c.panEnd, 'pan'), source,
  }
}
