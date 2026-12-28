import type { ControllerInputId } from '../contracts'
import { physicalInput } from './controllerSurfaces'

/**
 * PROFILE-VIEW §4.2–4.3, PF-01 (design.md §3.15.5): the lines from a key's callout to the key on the picture, and where
 * the callouts and the picture go. Pure geometry, in the figure's own pixels, so it is tested without a GPU.
 */
export type Box = readonly [left: number, top: number, width: number, height: number]
/** Where a key's callout starts: the inner edge of its column, level with its first line. */
export interface Anchor { input: ControllerInputId; side: 'left' | 'right'; x: number; y: number }
export interface Leader { input: ControllerInputId; points: ReadonlyArray<readonly [number, number]> }

/** How far out from the controller a line runs level before it turns towards its key. */
const RUN_IN = 12

/**
 * PF-01 §3.15.5: how a page lays the figure out. A column of callouts on each side (`side` wide, `gap` from the
 * picture's box); everything left over goes to the picture, which must keep `min`. Below that the callouts go under it.
 * The model leaves about a twentieth of its box empty at each side, so a negative `gap` lets the box run under a column.
 * A callout's words take two lines of at most `line` characters (CJK; a Latin letter about half) before they are cut.
 */
export interface FigureColumns { side: number; gap: number; min: number; step: number; line: number }
/** The profile board's columns (§3.15.5: 136 / 124 wide, two lines of about 7 characters; a picture of 460 / 340). */
export const boardColumns = { wide: { side: 136, gap: -12, min: 400, step: 44, line: 7 }, narrow: { side: 124, gap: -12, min: 280, step: 42, line: 6 } } as const satisfies Record<string, FigureColumns>

/** The picture's place across the figure: between the two columns, or the whole width (null: the columns do not fit). */
export function pictureSpan(width: number, columns: FigureColumns): { left: number; width: number } | null {
  const left = columns.side + columns.gap, rest = width - 2 * left
  return rest >= columns.min ? { left, width: rest } : null
}

/** How wide a piece of text is, in CJK characters (a Latin letter, digit or space about half of one). */
export const textUnits = (text: string) => [...text].reduce((sum, char) => sum + (/[\u0000-\u024f\u2000-\u206f]/.test(char) ? 0.55 : 1), 0)
/**
 * PF-01 §3.15.5: words that fit two lines of `line` characters with `tail` (a press tag at the end of the second
 * line) after them; longer, cut with …. Callouts never shrink their type to fit.
 */
export function twoLines(text: string, line: number, tail = 0): string {
  const room = 2 * line - tail
  if (textUnits(text) <= room) return text
  let cut = '', used = 0
  for (const char of text) { const unit = textUnits(char); if (used + unit > room - 1) break; cut += char; used += unit }
  return `${cut.trimEnd()}…`
}

/**
 * Where a column's callouts stand: each as near its key's height (`wants`, top to bottom) as it can, `step` apart,
 * between `top` and `bottom` (the callouts' middles). Only as many as fit are placed; the rest (the last ones) go
 * under the picture. In order, so two lines of one column never cross.
 */
export function placeCallouts(wants: readonly number[], top: number, bottom: number, step: number): number[] {
  const fit = Math.max(0, Math.min(wants.length, Math.floor((bottom - top) / step) + 1))
  const ys = wants.slice(0, fit).map(want => Math.min(bottom, Math.max(top, want)))
  for (let i = 1; i < ys.length; i++) ys[i] = Math.max(ys[i], ys[i - 1] + step)
  for (let i = ys.length - 1; i >= 0; i--) ys[i] = Math.min(ys[i], i === ys.length - 1 ? bottom : ys[i + 1] - step)
  return ys
}

/** The point a line ends on: a stick direction on that edge of the stick, any other key on its side facing the callout. */
export function leaderTarget(input: ControllerInputId, side: Anchor['side'], [left, top, width, height]: Box): readonly [number, number] {
  const middle = [left + width / 2, top + height / 2] as const
  if (/Stick(Up|Down|Left|Right)$/.test(input)) {
    if (input.endsWith('Up')) return [middle[0], top]
    if (input.endsWith('Down')) return [middle[0], top + height]
    return [input.endsWith('Left') ? left : left + width, middle[1]]
  }
  return [side === 'left' ? left : left + width, middle[1]]
}

/** The controller's own left and right edge in the picture: the outermost parts (the picture's box is wider). */
function partsSpan(boxes: ReadonlyMap<ControllerInputId, Box>): [number, number] | null {
  let left = Infinity, right = -Infinity
  for (const [x, , width] of boxes.values()) { left = Math.min(left, x); right = Math.max(right, x + width) }
  return left < right ? [left, right] : null
}

/**
 * One line per anchor: level from the callout to just outside the controller, then straight to the key. `drawing` is
 * the picture's box and `boxes` the parts' boxes inside it (the scene's own pixels, physical inputs).
 */
export function leaderLines(anchors: readonly Anchor[], drawing: Box, boxes: ReadonlyMap<ControllerInputId, Box>): Leader[] {
  const [left, top, width] = drawing, span = partsSpan(boxes)
  const inner = span ? [left + span[0] - RUN_IN, left + span[1] + RUN_IN] : [left + RUN_IN, left + width - RUN_IN]
  return anchors.flatMap(anchor => {
    const box = boxes.get(physicalInput(anchor.input))
    if (!box) return []
    const [x, y] = leaderTarget(anchor.input, anchor.side, box)
    const end = [left + x, top + y] as const
    const turn = anchor.side === 'left' ? Math.max(anchor.x, Math.min(inner[0], end[0])) : Math.min(anchor.x, Math.max(inner[1], end[0]))
    return [{ input: anchor.input, points: [[anchor.x, anchor.y], [turn, anchor.y], end] }]
  })
}

/** Whether two segments cross (touching ends do not count). */
const crosses = (a: readonly [number, number], b: readonly [number, number], c: readonly [number, number], d: readonly [number, number]) => {
  const turn = (p: readonly [number, number], q: readonly [number, number], r: readonly [number, number]) => Math.sign((q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]))
  return turn(a, b, c) * turn(a, b, d) < 0 && turn(c, d, a) * turn(c, d, b) < 0
}
/** Whether two leaders cross anywhere. */
export function leadersCross(one: Leader, other: Leader): boolean {
  for (let i = 0; i < one.points.length - 1; i++) for (let j = 0; j < other.points.length - 1; j++)
    if (crosses(one.points[i], one.points[i + 1], other.points[j], other.points[j + 1])) return true
  return false
}

/**
 * PF-01 §3.15.5 「不交叉」: a column's callouts in its slots (`ys`, top to bottom), swapped with a neighbour wherever the
 * two lines cross (two keys at one height, □ and ○: the farther one takes the slot nearer the key's height). `x` is
 * where the column's lines start, or where at a height (a column that follows the slab's lean).
 */
export function untangle<T>(items: readonly T[], inputOf: (item: T) => ControllerInputId, side: Anchor['side'], x: number, ys: readonly number[],
  drawing: Box, boxes: ReadonlyMap<ControllerInputId, Box>): T[] {
  const order = [...items]
  const line = (at: number) => leaderLines([{ input: inputOf(order[at]), side, x, y: ys[at] }], drawing, boxes)[0]
  for (let pass = 0; pass < order.length; pass++) {
    let swapped = false
    for (let i = 0; i + 1 < order.length; i++) {
      const a = line(i), b = line(i + 1)
      if (!a || !b || !leadersCross(a, b)) continue
      ;[order[i], order[i + 1]] = [order[i + 1], order[i]]
      swapped = true
    }
    if (!swapped) break
  }
  return order
}
