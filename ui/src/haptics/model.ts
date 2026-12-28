// CFG-HAPTIC 工作台: the data of the 「音圈」 page — one cue drawn as curves (`envelope` layer, HapticEnvelope.swift):
// reading the curves the way the App plays them (to draw them), moving / adding / removing points within their
// neighbours, names, edit history, and the event groups of design 4.4 (for the settings' event table).
import type { AmpPoint, CueDefinition, Envelope, FreqPoint } from '../contracts/haptics'
import { t } from '../i18n'

export const cueSeconds = 3
export const maxValue = 1.5
export const hzRange: [number, number] = [20, 1000]
export const bendRange: [number, number] = [0.1, 10]
export const maxPoints = 16
export const harmonicCount = 8
/** The smallest gap between two points (1 ms). */
const gap = 0.001

export type Curve = 'amp' | 'freq'

/** The workbench edits a cue made of one envelope layer; anything else (built-in copies, layers, assets) is read-only here. */
export function envelopeOf(cue: CueDefinition | null | undefined): Envelope | null {
  const layer = cue?.layers.length === 1 ? cue.layers[0] : null
  return layer?.envelope && !layer.at && !layer.muted ? layer.envelope : null
}
export function cueOf(envelope: Envelope, label?: string): CueDefinition {
  return { ...(label ? { label } : {}), layers: [{ envelope: stored(envelope) }] }
}
/** As the configuration stores it: defaults left out, numbers rounded. */
export function stored(e: Envelope): Envelope {
  const out: Envelope = {
    amp: e.amp.map(p => ({ t: round(p.t), v: round(p.v), ...(p.bend !== undefined && p.bend !== 1 ? { bend: round(p.bend) } : {}) })),
    freq: e.freq.map(p => ({ t: round(p.t), hz: Math.round(p.hz) })),
  }
  const harmonics = (e.harmonics ?? [1]).map(round)
  while (harmonics.length > 1 && harmonics[harmonics.length - 1] === 0) harmonics.pop()
  if (!(harmonics.length === 1 && harmonics[0] === 1)) out.harmonics = harmonics
  if (e.noise) out.noise = round(e.noise)
  if (e.pan) out.pan = round(e.pan)
  return out
}
export const round = (value: number) => Math.round(value * 1000) / 1000

export const seconds = (e: Envelope) => e.amp[e.amp.length - 1]?.t ?? 0
const shape = (x: number, bend: number) => 1 - Math.pow(1 - Math.max(0, Math.min(1, x)), bend)
export function ampAt(e: Envelope, t: number): number {
  const first = e.amp[0]
  if (!first || t < first.t) return 0
  for (let i = 1; i < e.amp.length; i++) {
    const a = e.amp[i - 1], b = e.amp[i]
    if (t <= b.t) return a.v + (b.v - a.v) * shape((t - a.t) / Math.max(1e-9, b.t - a.t), b.bend ?? 1)
  }
  return 0
}
export function freqAt(e: Envelope, t: number): number {
  const first = e.freq[0]
  if (!first) return 100
  if (t <= first.t) return first.hz
  for (let i = 1; i < e.freq.length; i++) {
    const a = e.freq[i - 1], b = e.freq[i]
    if (t <= b.t) return a.hz * Math.pow(b.hz / a.hz, (t - a.t) / Math.max(1e-9, b.t - a.t))
  }
  return e.freq[e.freq.length - 1].hz
}

type Point = AmpPoint | FreqPoint
const points = (e: Envelope, curve: Curve): Point[] => curve === 'amp' ? e.amp : e.freq
/** Where a point may move: after the one before it, before the one after it (the last amplitude point is the end, ≤ 3 s). */
export function timeRange(e: Envelope, curve: Curve, index: number): [number, number] {
  const list = points(e, curve)
  return [index > 0 ? round(list[index - 1].t + gap) : 0, index < list.length - 1 ? round(list[index + 1].t - gap) : cueSeconds]
}
const clampTo = (value: number, [low, high]: [number, number]) => Math.max(low, Math.min(high, value))
/** A point moved / changed; the time stays between its neighbours, the value within range. */
export function setPoint(e: Envelope, curve: Curve, index: number, patch: { t?: number; v?: number; hz?: number; bend?: number }): Envelope {
  const t = patch.t === undefined ? undefined : round(clampTo(patch.t, timeRange(e, curve, index)))
  if (curve === 'amp') return { ...e, amp: e.amp.map((p, i) => i !== index ? p : {
    ...p, ...(t !== undefined ? { t } : {}), ...(patch.v !== undefined ? { v: round(clampTo(patch.v, [0, maxValue])) } : {}),
    ...(patch.bend !== undefined ? { bend: round(clampTo(patch.bend, bendRange)) } : {}) }) }
  return { ...e, freq: e.freq.map((p, i) => i !== index ? p : {
    ...p, ...(t !== undefined ? { t } : {}), ...(patch.hz !== undefined ? { hz: Math.round(clampTo(patch.hz, hzRange)) } : {}) }) }
}
/** A new point after `index`: halfway to the next one, or 0.1 s after the last (kept within 3 s). Returns the new index. */
export function addPoint(e: Envelope, curve: Curve, index: number): [Envelope, number] | null {
  const list = points(e, curve)
  if (list.length >= maxPoints) return null
  const a = list[index], b = list[index + 1]
  // After the last pitch point: halfway to the strength's end when there is room, so the new point is heard.
  const end = seconds(e)
  const t = round(b ? (a.t + b.t) / 2 : curve === 'freq' && end - a.t >= 2 * gap ? (a.t + end) / 2 : Math.min(cueSeconds, a.t + 0.1))
  if (t - a.t < gap || (b && b.t - t < gap) || (!b && t <= a.t)) return null
  const next = [...list.slice(0, index + 1)]
  if (curve === 'amp') next.push({ t, v: round(ampAt(e, t)) }); else next.push({ t, hz: Math.round(freqAt(e, t)) })
  next.push(...list.slice(index + 1))
  return [curve === 'amp' ? { ...e, amp: next as AmpPoint[] } : { ...e, freq: next as FreqPoint[] }, index + 1]
}
/** A point added where the mouse double-clicked (time `t`, value read off the curve). Returns the new index. */
export function insertAt(e: Envelope, curve: Curve, t: number): [Envelope, number] | null {
  const list = points(e, curve)
  const time = round(Math.max(0, Math.min(cueSeconds, t)))
  const after = list.findIndex(p => p.t > time)
  if (list.length >= maxPoints || after === 0) return null
  const index = after < 0 ? list.length : after
  if (list.some(p => Math.abs(p.t - time) < gap)) return null
  const next = [...list]
  next.splice(index, 0, curve === 'amp' ? { t: time, v: round(ampAt(e, time)) } : { t: time, hz: Math.round(freqAt(e, time)) })
  return [curve === 'amp' ? { ...e, amp: next as AmpPoint[] } : { ...e, freq: next as FreqPoint[] }, index]
}

/** How a segment of the amplitude curve gets from one point to the next — three choices instead of a number. */
export type Shape = 'fast' | 'even' | 'slow'
export const shapes: Array<{ id: Shape; label: string; bend: number }> = [
  { id: 'fast', label: t('haptics.ease.out.name'), bend: 3 }, { id: 'even', label: t('haptics.ease.linear.name'), bend: 1 }, { id: 'slow', label: t('haptics.ease.in.name'), bend: 0.33 }]
export const shapeOf = (bend = 1): Shape => bend >= 1.5 ? 'fast' : bend <= 0.67 ? 'slow' : 'even'
/** One controller step in time: finer when the cue is short. */
export const timeStep = (view: number) => view <= 0.15 ? 0.002 : view <= 0.4 ? 0.005 : view <= 1.2 ? 0.01 : 0.05
/** One step up or down: 5 % of strength, or about a semitone of pitch (at least 1 Hz). */
export function nudgeValue(e: Envelope, curve: Curve, index: number, direction: 1 | -1): Envelope {
  if (curve === 'amp') return setPoint(e, 'amp', index, { v: e.amp[index].v + direction * 0.05 })
  const hz = e.freq[index].hz, next = hz * Math.pow(2, direction / 12)
  return setPoint(e, 'freq', index, { hz: Math.abs(next - hz) < 1 ? hz + direction : next })
}
export function nudgeTime(e: Envelope, curve: Curve, index: number, direction: 1 | -1, step: number): Envelope {
  return setPoint(e, curve, index, { t: points(e, curve)[index].t + direction * step })
}

export function canRemove(e: Envelope, curve: Curve) { return points(e, curve).length > (curve === 'amp' ? 2 : 1) }
export function removePoint(e: Envelope, curve: Curve, index: number): Envelope {
  if (!canRemove(e, curve)) return e
  return curve === 'amp' ? { ...e, amp: e.amp.filter((_, i) => i !== index) } : { ...e, freq: e.freq.filter((_, i) => i !== index) }
}
export function setHarmonic(e: Envelope, index: number, value: number): Envelope {
  const harmonics = Array.from({ length: harmonicCount }, (_, i) => (e.harmonics ?? [1])[i] ?? 0)
  harmonics[index] = round(clampTo(value, [0, 1]))
  return { ...e, harmonics }
}
/** The configuration refuses a timbre with every harmonic at 0. */
export const silentTimbre = (e: Envelope) => !(e.harmonics ?? [1]).some(h => h > 0)

/** A name the configuration accepts (`^[a-z0-9][a-z0-9-]{0,39}$`). */
export function cueNameProblem(name: string, taken: string[]): string | null {
  if (!name) return t('haptics.name.missing.error')
  if (!/^[a-z0-9][a-z0-9-]{0,39}$/.test(name)) return t('haptics.name.pattern.error')
  if (taken.includes(name)) return t('haptics.name.taken.error')
  return null
}
/** A free name like `boom`, `boom-2`, …. */
export function freeName(base: string, taken: string[]): string {
  const clean = base.toLowerCase().replace(/[^a-z0-9-]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 34) || 'cue'
  if (!taken.includes(clean)) return clean
  for (let i = 2; ; i++) if (!taken.includes(`${clean}-${i}`)) return `${clean}-${i}`
}

export interface History { past: Envelope[]; present: Envelope; future: Envelope[] }
export const begin = (e: Envelope): History => ({ past: [], present: e, future: [] })
export const commit = (history: History, from: Envelope): History =>
  JSON.stringify(from) === JSON.stringify(history.present) ? history : { past: [...history.past.slice(-49), from], present: history.present, future: [] }
export const undo = (history: History): History => history.past.length
  ? { past: history.past.slice(0, -1), present: history.past[history.past.length - 1], future: [history.present, ...history.future] } : history

/** Design 4.4's groups, by the event's name. */
export const eventGroups: Array<{ id: string; match: (name: string) => boolean }> = [
  { id: 'desktop', match: name => /^(desktop|sticks|self-test|return-armed)/.test(name) },
  { id: 'dictation', match: name => /^(speech|page-speech|macro-layer)/.test(name) },
  { id: 'handoff', match: name => /^(handoff|memo)/.test(name) },
  { id: 'app', match: name => /^app-/.test(name) },
  { id: 'agentPick', match: name => /^(agent-pick|tool)-/.test(name) },
  { id: 'agent', match: name => /^agent-/.test(name) },
  { id: 'tutorial', match: name => /^page-tutorial/.test(name) },
  { id: 'page', match: name => /^web-(page|section|drawer|moment|ratchet|theme-roll)/.test(name) },
  { id: 'web', match: name => /^web-/.test(name) },
  { id: 'wheel', match: name => /^wheel-/.test(name) },
  { id: 'reminder', match: name => /^reminder-/.test(name) },
  { id: 'workshop', match: name => /^(workshop|haptic)-/.test(name) },
  { id: 'trigger', match: name => /^trigger-/.test(name) },
  { id: 'keyboard', match: name => /^keyboard-/.test(name) },
  { id: 'aida', match: name => /^aida-/.test(name) },
  { id: 'confirm', match: name => /^confirm-/.test(name) },
  { id: 'config', match: name => /^(config|setup|factory-reset)-/.test(name) },
  { id: 'lab', match: name => /^lab-/.test(name) },
]
/** The group's id (`'other'` when none claims the event); its name is `haptics.group.<id>.name`. */
export function groupOf(name: string): string { return eventGroups.find(group => group.match(name))?.id ?? 'other' }

/** What an event is called on the page, inside its group; one the dictionary does not know shows as its id. */
export const eventName = (name: string) => t.has('haptics.event', `${name}.name`) ? t.of('haptics.event', `${name}.name`) : name
/** What a built-in cue is called in a list of all of them: most are one event's own, so its group comes first. */
export const cueName = (name: string) => t.has('haptics.cue', `${name}.name`) ? t.of('haptics.cue', `${name}.name`)
  : t.has('haptics.event', `${name}.name`) ? t('haptics.cue.ofGroup.name', { group: t.of('haptics.group', `${groupOf(name)}.name`), name: eventName(name) }) : name
