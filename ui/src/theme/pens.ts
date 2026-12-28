// TASTE-212: the pens the self-drawn editors paint with (the 音圈 curves, the 扳机 graph, the waveform, the light graph,
// the calibration scatter). Every colour and line width comes from the theme here, so those files hold no colour
// literal and a theme switch repaints them without a reload: `usePens()` re-renders on `subscribeTheme`, and a
// per-frame painter calls `pens()` each frame.
//
// A plot sits on one surface and paints that surface's colour as its ground, so its lines are readable whatever card
// it is in. The surface comes from where the plot is: an editor drawn straight on the slab (inside the `SlabPanel`
// block) paints with the slab's pens; elsewhere the default is 'bar' (字 in light themes, 底 lifted toward 字 in dark
// ones), dark in every preset, like the old cards.
import { createContext, useContext, useMemo, useSyncExternalStore } from 'react'
import { alpha, contrast, mix } from './color'
import { derive } from './model'
import { currentTheme, subscribeTheme } from './current'
import type { Theme } from './model'

export type Surface = 'paper' | 'slab' | 'bar'

export interface Pens {
  surface: Surface
  /** The plot's own background: the surface colour, solid. */
  ground: string
  /** Grid lines and the axis. */
  grid: string
  /** A guide drawn over the grid (the 100 % line), dashed by the caller. */
  guide: string
  /** Alternate stretches (every other clip). */
  band: string
  /** Axis words and other quiet text. */
  text2: string
  /** Point labels and values. */
  text: string
  /** Things drawn faintly behind the curve (what the App renders, silent audio). */
  quiet: string
  /** The curve being edited: 板, lifted until it reads on the ground. */
  line: string
  /** The area under {@link line}. */
  area: string
  /** A second series beside the first (音高 next to 强弱, vibration over force): the surface's text colour. */
  second: string
  /** The picked point, the grabbed ring and the live position: 光, the focus colour. */
  hot: string
  hotArea: string
  /** Text on a {@link hot} fill. */
  onHot: string
  /** Over a limit: 警. */
  alert: string
  alertArea: string
  /** Fill of a point that is not picked. */
  dot: string
  /** Line widths and point sizes, in CSS pixels. */
  width: { hair: number; line: number; bold: number }
  radius: { point: number; picked: number; ring: number }
  /** Canvas font at a size. */
  font: (px: number) => string
}

/** Contrast a curve needs against its ground (WCAG for graphics). */
export const GRAPHIC = 3

/** `color` moved toward `toward` in small steps until it reaches `need` against `ground` (or becomes `toward`). */
export function lift(color: string, toward: string, ground: string, need = GRAPHIC): string {
  for (let share = 0; share < 1; share += 0.05) {
    const next = mix(color, toward, share)
    if (contrast(next, ground) >= need) return next
  }
  return toward
}

export function makePens(theme: Theme, surface: Surface = 'bar'): Pens {
  const d = derive(theme)
  const [ground, ink] = surface === 'paper' ? [d.paper, d.ink] : surface === 'slab' ? [d.slabBase, d.onSlab] : [d.barBase, d.onBar]
  // R3-06 (design.md §3.13 C): the line is 字 (板 may sit close to the ground); the area under it is 板, moved toward 字
  // until it shows on the ground (on the slab 板 is the ground itself; in 混凝土 板 and the bar are nearly one); the point
  // to look at is 光.
  const line = ink
  const area = alpha(surface === 'slab' ? ink : lift(d.slab, ink, ground, 1.6), surface === 'slab' ? 0.24 : 0.45)
  const hot = lift(d.acid, ink, ground, 1.6)
  const alert = lift(d.alert, ink, ground)
  return {
    surface, ground,
    grid: alpha(ink, 0.13), guide: alpha(ink, 0.34), band: alpha(ink, 0.05),
    text2: mix(ground, ink, 0.64), text: ink, quiet: mix(ground, ink, 0.4),
    line, area,
    second: ink,
    hot, hotArea: alpha(hot, 0.3), onHot: contrast(ground, hot) >= contrast(ink, hot) ? ground : ink,
    alert, alertArea: alpha(alert, 0.2),
    dot: ground,
    width: { hair: 1, line: 2, bold: 3 },
    radius: { point: 4, picked: 6, ring: 11 },
    font: px => `${px}px system-ui`,
  }
}

const made = new WeakMap<Theme, Partial<Record<Surface, Pens>>>()

/** The pens for the current theme (cached per theme, so a per-frame painter can call it every frame). */
export function pens(surface: Surface = 'bar', theme: Theme = currentTheme()): Pens {
  const bySurface = made.get(theme) ?? {}
  made.set(theme, bySurface)
  return bySurface[surface] ??= makePens(theme, surface)
}

const SurfaceContext = createContext<Surface>('bar')
/** What the plots inside are drawn on (`SlabPanel` says 'slab'). */
export const PenSurface = SurfaceContext.Provider
/** The surface the plots here are drawn on: for a painter that asks `pens()` every frame. */
export function usePenSurface(): Surface { return useContext(SurfaceContext) }

/** The pens for the current theme, on `surface` or else the one the plot sits on (`PenSurface`); the component
 *  re-renders when the theme changes, so put the result in the draw effect's dependencies. */
export function usePens(surface?: Surface): Pens {
  const around = useContext(SurfaceContext)
  const on = surface ?? around
  const theme = useSyncExternalStore(subscribeTheme, currentTheme, currentTheme)
  return useMemo(() => pens(on, theme), [on, theme])
}
