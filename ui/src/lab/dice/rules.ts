// LAB-DICE: what a throw means. The simulation says which face of each solid is up; this turns that into the reading —
// plain values, one number from several dice (their sum, the highest, the lowest…), or one of the player's own options — and
// keeps the tally.
import { sides, type Kind } from './shapes'
import { MAX_BODIES } from './physics'

/** How several dice are read: each on its own, their sum, the highest or the lowest of them, or the sum without the lowest. */
export const modes = ['each', 'sum', 'highest', 'lowest', 'dropLowest'] as const
export type Mode = typeof modes[number]
/** What is thrown and how it is read. */
export interface Plan {
  kind: Kind
  count: number
  mode: Mode
  /** The player's own outcomes, one per value; empty: the values themselves are the reading. */
  options: string[]
}
export const plain = (kind: Kind, count: number, mode: Mode = 'each'): Plan => ({ kind, count: kind === 'd100' ? 1 : Math.max(1, Math.min(MAX_BODIES, count)), mode, options: [] })
/** Whether the way of reading makes a difference: more than one die, not coins, not the player's options. */
export const hasModes = (plan: Plan) => plan.count > 1 && plan.kind !== 'coin' && plan.kind !== 'd100' && !plan.options.length

/** The solid that decides between `n` options: the smallest whose faces divide evenly among them; failing that, the
 *  smallest with at least that many faces (a face beyond the list means: throw again). */
export function solidFor(n: number): Kind {
  const order: Kind[] = ['coin', 'd4', 'd6', 'd8', 'd10', 'd12', 'd20', 'd100']
  return order.find(kind => sides[kind] % n === 0) ?? order.find(kind => sides[kind] >= n) ?? 'd100'
}

/** One throw as it reads. */
export interface Throw {
  /** What is shown and copied. */
  text: string
  /** The values thrown (a percentile pair as its one number; a coin as 1 or 0). */
  faces: number[]
  /** Their total as the plan counts it. */
  total: number
}

/**
 * Reads a throw: `values` are the simulation's, one per solid (0: not lying flat). Null when any is not flat, or the
 * face has no option — as at the table: thrown again.
 */
export function read(plan: Plan, values: number[]): Throw | null {
  if (!values.length || values.includes(0)) return null
  if (plan.kind === 'coin' && !plan.options.length) {
    const faces: number[] = values.map(value => value === 1 ? 1 : 0)
    return { text: faces.join(''), faces, total: faces.reduce((sum, face) => sum + face, 0) }
  }
  // The percentile pair: tens then units, each marked 0–9 with its 0 counted as ten; 00 and 0 together are 100.
  const faces = plan.kind === 'd100' ? [(values[0] % 10) * 10 + values[1] % 10 || 100] : plan.kind === 'coin' ? values.map(value => value === 1 ? 1 : 2) : values
  if (plan.options.length) {
    const n = plan.options.length, face = faces[0]
    const pick = sides[plan.kind] % n === 0 ? plan.options[(face - 1) % n] : plan.options[face - 1]
    return pick === undefined ? null : { text: pick, faces: [face], total: face }
  }
  const sum = faces.reduce((all, face) => all + face, 0)
  if (!hasModes(plan) || plan.mode === 'each') return { text: faces.join(' '), faces, total: sum }
  const total = plan.mode === 'highest' ? Math.max(...faces) : plan.mode === 'lowest' ? Math.min(...faces) : plan.mode === 'dropLowest' ? sum - Math.min(...faces) : sum
  // The one number, and what made it.
  return { text: `${total} ← ${faces.join(' ')}`, faces, total }
}
/** What is copied for a throw: the one number when the plan computes one, otherwise the reading as shown. */
export const copied = (plan: Plan, thrown: Throw) => hasModes(plan) && plan.mode !== 'each' ? String(thrown.total) : thrown.text

/** How a throw came to rest: every die on its highest value (or three or more coins all alike), every die on 1, or neither. */
export function outcomeOf(plan: Plan, thrown: Throw | null): 'crit' | 'fumble' | null {
  if (!thrown || plan.options.length) return null
  if (plan.kind === 'coin') return thrown.faces.length >= 3 && thrown.faces.every(face => face === thrown.faces[0]) ? 'crit' : null
  return thrown.faces.every(face => face === sides[plan.kind]) ? 'crit' : thrown.faces.every(face => face === 1) ? 'fumble' : null
}

/**
 * What the throws so far add up to: how often each value came up, in columns (coins: 0 and 1; percentile: by tens),
 * each with its label; the mean total; and for coins the share of 1s.
 */
export function tally(kind: Kind, throws: Throw[]): { columns: { label: string; seen: number }[]; mean: number; ones: number } {
  const coin = kind === 'coin', wide = kind === 'd100'
  const columns = Array.from({ length: coin ? 2 : wide ? 10 : sides[kind] }, (_, i) => ({ label: coin ? String(i) : wide ? String((i + 1) * 10) : String(i + 1), seen: 0 }))
  let total = 0, all = 0, ones = 0
  for (const thrown of throws) {
    total += thrown.total
    for (const face of thrown.faces) {
      const at = coin ? (face === 1 ? 1 : 0) : wide ? Math.ceil(face / 10) - 1 : face - 1
      if (columns[at]) columns[at].seen += 1
      all += 1; if (face === 1) ones += 1
    }
  }
  return { columns, mean: throws.length ? total / throws.length : 0, ones: all ? ones / all : 0 }
}
