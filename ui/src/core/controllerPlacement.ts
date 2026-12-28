// TASTE-304: where the 3D controller stands on the keys page's slab (design.md §3.10 rule 5 「静止时是固定的正面姿势，和平面样稿
// 里那张图一致」). Pure geometry over blocks/slabGeometry: the box the scene is drawn in, in page coordinates (the slab's
// frame), centred on the slab at its pivot height. At the pivot the edges do not move with the lean, so turning the
// theme's angle never shifts the controller sideways; it only shrinks it when a leaning edge would cut a corner.
import { edgeAt, type SlabGeometry } from '../blocks/slabGeometry'
import type { ControllerInputId } from '../contracts'
import { FLAT_FRAME } from './dualsenseFlat'

/** The scene's fitting box (DualSenseScene FIT_WIDTH × FIT_HEIGHT): the host has this shape, so the camera fits it exactly. */
export const SCENE_ASPECT = FLAT_FRAME.world.width / FLAT_FRAME.world.height
/** Clear space between the scene's box and the slab's edges, in page pixels. */
export const SLAB_MARGIN = 16
/** At most this share of the slab's width at the pivot: the mock's 520 of 600. */
export const SLAB_SHARE = 520 / 600

export interface PageBox { left: number; top: number; width: number; height: number }

/**
 * The scene's box on `slab`: centred between the edges at the pivot height, as wide as `SLAB_SHARE` of that span, and
 * narrower where a leaning edge would come within `SLAB_MARGIN` of a corner. A side with no edge (the slab runs off the
 * page) is bounded by the page instead.
 */
export function controllerBox(slab: SlabGeometry, margin = SLAB_MARGIN): PageBox {
  const { at, frame } = slab
  const left = slab.left.shown ? edgeAt(slab.left, at, frame.height) : 0
  const right = slab.right.shown ? edgeAt(slab.right, at, frame.height) : frame.width
  const kl = slab.left.shown ? Math.abs(slab.left.k) : 0, kr = slab.right.shown ? Math.abs(slab.right.k) : 0
  const centre = (left + right) / 2, half = Math.max(0, (right - left) / 2 - margin)
  // A corner at half-height h/2 = w / (2·aspect) above or below the pivot moves in by k·h/2:
  // w/2 + k·w/(2·aspect) ≤ half  ⇒  w ≤ 2·half / (1 + k/aspect).
  const width = Math.min(SLAB_SHARE * (right - left), 2 * half / (1 + kl / SCENE_ASPECT), 2 * half / (1 + kr / SCENE_ASPECT))
  const height = width / SCENE_ASPECT
  return { left: centre - width / 2, top: at - height / 2, width, height }
}

/**
 * ST-06 (STAGE 整幅展示): the scene's box on a board, where the slab covers the page and the labels stand in two straight
 * columns (`boardColumns`). Centred between the columns' inner ends at the pivot `at`, `SLAB_MARGIN` clear of the
 * room the labels keep (`figure` is that room's width), and no wider than `cap` (the keys page's window size for the pad).
 */
export function boardBox(frame: { width: number }, at: number, columns: { inner: { l: number; r: number }; figure: number }, cap: number, margin = SLAB_MARGIN): PageBox {
  const width = Math.max(0, Math.min(cap, columns.figure - 2 * margin)), height = width / SCENE_ASPECT
  const centre = (columns.inner.l + columns.inner.r) / 2
  return { left: Math.min(Math.max(0, centre - width / 2), frame.width - width), top: at - height / 2, width, height }
}

/**
 * Where a part is drawn now: its centre and its radius on screen. In the scene's own pixels (its host's), or, with
 * `page`, already in page coordinates: a scene whose canvas bleeds to the page area (core/stage.ts `bleedTo`) draws in
 * the slab's frame, so the pixel the camera puts the part at is the page point itself.
 */
export interface SceneAnchor { x: number; y: number; r: number; page?: boolean }
/** Projects a part (any input; it is mapped to its physical part) as drawn now, or null when it is not seen. */
export type SceneAnchors = (input: ControllerInputId) => SceneAnchor | null

/** A label's pointer end (blocks/keyLabels.tsx `PointerEnd`): page coordinates, the slab's frame. */
export interface PagePoint { x: number; y: number; r?: number }

/**
 * The key labels' anchor for one input on the scene standing at `box`: a function the labels call once a frame. The
 * scene's own pixels are the box's (its host is exactly the box), so a part's page point is the box's corner plus it;
 * a bleeding scene answers in page coordinates and nothing is added.
 * Null while the scene has no projector (loading, gone) or the part is not seen.
 */
export const pageAnchor = (box: PageBox, project: { current: SceneAnchors | null }, input: ControllerInputId) =>
  (): PagePoint | null => {
    const at = project.current?.(input)
    return !at ? null : at.page ? { x: at.x, y: at.y, r: at.r } : { x: box.left + at.x, y: box.top + at.y, r: at.r }
  }
