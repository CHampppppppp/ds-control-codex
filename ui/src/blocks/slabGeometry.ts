// TASTE-202: the slab's geometry, without any DOM. One slab for the whole app; each page declares where its two edges
// stand and the height they turn about (design.md §3.9 「板的两条边绕着那一页主角的中心转」). The edges lean with the
// theme's shape and angle (theme/model.ts `lean`). Page coordinates: x from the page's left, y from its top.
// Exposed for what has to follow the edges: the 3D compositing (TASTE-304), labels and pointer lines (TASTE-210).
import type { Lean } from '../theme'

/** Where a page puts the slab. `l` / `r`: the edge's x at height `at`; `null` runs the slab off that side of the page. */
export interface SlabSpec { l: number | null; r: number | null; at: number }
export interface SlabFrame { width: number; height: number }

/** How far past the page an open side reaches, so its edge never shows. */
export const SLAB_OVERHANG = 40

/** A page without a slab: parked as a thin strip off the right, at the mock's resting place. */
export const restSlab = (frame: SlabFrame, k = 0): SlabSpec => {
  // R3-03: however it leans, the strip reaches no further in than 30 (§3.13 A.1: it never cuts into the page).
  const at = frame.height * (366 / 684)
  return { l: frame.width - 30 + Math.abs(k) * Math.max(at, frame.height - at), r: null, at }
}

/** The mock's three pages at its fixed 1180 × 684 page (docs/design-mock.html `slabs`). TASTE-404 computes them per window size. */
export const mockSlabs = {
  keys: { l: 290, r: 890, at: 290 },
  wheel: { l: null, r: 620, at: 334 },
  settings: { l: 700, r: null, at: 366 },
} as const satisfies Record<string, SlabSpec>
export const mockFrame: SlabFrame = { width: 1180, height: 684 }

/** One edge: its x at the top and bottom of the page, and its slope (x per unit of height, positive leaning right). */
export interface SlabEdge { top: number; bottom: number; k: number
  /** False when the slab runs off the page on this side: the edge is not on screen. */
  shown: boolean }

export interface SlabGeometry {
  left: SlabEdge
  right: SlabEdge
  /** The height both edges turn about (the page's protagonist). */
  at: number
  frame: SlabFrame
  /** Top-left, top-right, bottom-right, bottom-left, as x, y pairs: what the SVG draws. */
  points: number[]
}

/** The x of one edge at height `y`. */
export function edgeX(spec: SlabSpec, side: 'l' | 'r', y: number, lean: Pick<Lean, 'l' | 'r'>, frame: SlabFrame): number {
  const x = spec[side]
  if (x === null) return side === 'l' ? -SLAB_OVERHANG : frame.width + SLAB_OVERHANG
  return x + lean[side] * (spec.at - y)
}

export function slabGeometry(spec: SlabSpec | null, lean: Pick<Lean, 'l' | 'r'>, frame: SlabFrame): SlabGeometry {
  const s = spec ?? restSlab(frame, lean.l), bottom = frame.height
  const edge = (side: 'l' | 'r'): SlabEdge => ({
    top: edgeX(s, side, 0, lean, frame), bottom: edgeX(s, side, bottom, lean, frame),
    k: s[side] === null ? 0 : lean[side], shown: s[side] !== null,
  })
  const left = edge('l'), right = edge('r')
  return { left, right, at: s.at, frame, points: [left.top, 0, right.top, 0, right.bottom, bottom, left.bottom, bottom] }
}

/** The x where an edge crosses height `y`, from a geometry (labels that follow the edge). */
export const edgeAt = (edge: SlabEdge, y: number, height: number): number => edge.top + (edge.bottom - edge.top) * (y / height)

/** Ease-out quart, the mock's slab easing. */
export const slabEase = (t: number) => 1 - (1 - t) ** 4

/** `from` moved toward `to` by `share` (0…1), point by point. */
export const tweenPoints = (from: readonly number[], to: readonly number[], share: number): number[] => to.map((v, i) => from[i] + (v - from[i]) * share)
