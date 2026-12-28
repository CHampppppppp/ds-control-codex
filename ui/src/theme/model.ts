// TASTE-101: the theme model. A theme is exactly eight values (design.md §3.9): shape, angle, texture and five colours.
// Everything else the interface paints is derived here, in one place. No DOM, no React.
import { alpha, best, BLACK, contrast, distance, isHex, lum, LIGHT_READABLE, mix, readable, READABLE, wantsLight, WHITE } from './color'

/**
 * The slab's shape. REFIT (2026-12-05): a parallelogram and nothing else. The two trapezoids left seams wherever a
 * slab met a drawer or a bar leaning the other way, so they are gone. The field stays in a theme (config.json, the
 * share text) so that what was saved or shared before still reads: `readShape` takes the old names for a parallelogram.
 */
export type Shape = 'para'
/** How the slab is drawn: solid; translucent with scan lines and a thin edge; only a glowing edge. */
export type Texture = 'flat' | 'holo' | 'glow'

export interface Palette {
  /** 底: the window. */
  paper: string
  /** 字: text and the top rule; in light themes also the footer and drawer. */
  ink: string
  /** 板: the slab and the selected tab. */
  slab: string
  /** 光: focus, the light bar, the pointer line. Small areas only. */
  acid: string
  /** 警: full-screen warnings and the reminder count. */
  alert: string
}

export interface Theme {
  shape: Shape
  /** Degrees, −20…20; 0 is upright, positive leans right. */
  angle: number
  tex: Texture
  colors: Palette
}

export const shapes: readonly Shape[] = ['para']
/** The shape a stored or shared theme names, or null for a word that never was one. The trapezoids of old read as 'para'. */
export const readShape = (value: unknown): Shape | null => value === 'para' || value === 'trap' || value === 'inv' ? 'para' : null
export const textures: readonly Texture[] = ['flat', 'holo', 'glow']
export const roles: readonly (keyof Palette)[] = ['paper', 'ink', 'slab', 'acid', 'alert']
export const ANGLE_MIN = -20
export const ANGLE_MAX = 20

/**
 * The lowest contrast 警 may have against 底 (WCAG non-text 3:1). The only hard floor among the eight values:
 * editing stops at it (design.md §3.9, guard 3). Every preset clears it.
 */
export const ALERT_FLOOR = 3

/** Below this contrast against the slab, the white controller gets an outline (mock.html `shell-line`). */
export const NEAR = 1.7

/**
 * Below this colour distance (ΔE) from 底 or the slab, the focus chip gets an outline (design.md §3.9, guard 2).
 * Distance, not contrast: 晴空's lime 光 on white is only 1.16:1 yet plainly visible, while 光网's 光 is its slab colour.
 */
export const FOCUS_NEAR = 25

export interface Lean {
  /** Slope of the slab's left / right edge: horizontal shift per unit of height, positive leaning right. */
  l: number
  r: number
  /** How far each corner of a small piece (tab, focus chip, button) is cut, as a share of its height: top-left, top-right, bottom-right, bottom-left. */
  cut: [number, number, number, number]
}

/** The angle → the slab's edge slopes and the four corner cuts of small pieces (mock.html `lean()`, the parallelogram). */
export function lean(angle: number): Lean {
  const k = Math.tan(angle * Math.PI / 180)
  // `+ 0` turns −0 into 0 so an upright theme has no signed zeros.
  return { l: k, r: k, cut: [Math.max(0, k), Math.max(0, -k) + 0, Math.max(0, k), Math.max(0, -k) + 0] }
}

/** Where an edge with slope `k`, passing through `x` at height `at` (the page's pivot), is at height `y`. */
export const slantX = (x: number, k: number, at: number, y: number): number => x + k * (at - y)

/**
 * 警 held at the floor against 底: unchanged when it already reaches {@link ALERT_FLOOR}; otherwise moved toward
 * black or white (whichever gets away from 底) just far enough to reach it.
 */
export const holdAlert = (paper: string, alert: string): string => holdOn(paper, alert, ALERT_FLOOR)

/** `color` held at `floor` against `ground`: moved toward black or white, whichever gets away from it, no further than needed. */
export function holdOn(ground: string, color: string, floor: number): string {
  if (contrast(color, ground) >= floor) return color
  const toward = contrast(BLACK, ground) >= contrast(WHITE, ground) ? BLACK : WHITE
  let lo = 0, hi = 1
  for (let i = 0; i < 24; i++) {
    const midway = (lo + hi) / 2
    if (contrast(mix(color, toward, midway), ground) >= floor) hi = midway
    else lo = midway
  }
  // Rounding to whole channels can land a hair short; step until it is truly over.
  let share = hi, out = mix(color, toward, share)
  while (contrast(out, ground) < floor && share < 1) { share = Math.min(1, share + 1 / 255); out = mix(color, toward, share) }
  return out
}

/**
 * ST-16F F-21, F-22: the least share of `text` over `ground` (from `from`, never past `to`) that still reads at `floor`:
 * a quiet level is as quiet as its theme allows, never a fixed share that some theme cannot read. `veil`: it is read on
 * the fields and cards that stand on `ground` too, a share of `text` darker (or lighter) than it.
 */
export function quietShare(ground: string, text: string, from: number, to: number, floor: number, veil = 0): number {
  let share = from
  while (share < to && contrast(mix(ground, text, share), mix(ground, text, veil)) < floor) share = Math.min(to, share + 0.01)
  return Math.round(share * 100) / 100
}

const clampAngle = (angle: number) => Number.isFinite(angle) ? Math.min(ANGLE_MAX, Math.max(ANGLE_MIN, angle)) : 0

/** Any input brought inside the model's ranges: known shape and texture, angle clamped, colours lower-case `#rrggbb`, 警 at the floor. */
export function normalize(theme: Theme): Theme {
  const colors = Object.fromEntries(roles.map(role => {
    const value = theme.colors?.[role]
    if (typeof value !== 'string' || !isHex(value)) throw new Error(`theme colour ${role} must be #rrggbb, got ${String(value)}`)
    return [role, value.toLowerCase()]
  })) as unknown as Palette
  colors.alert = holdAlert(colors.paper, colors.alert)
  return {
    shape: 'para',
    angle: clampAngle(theme.angle),
    tex: textures.includes(theme.tex) ? theme.tex : 'flat',
    colors,
  }
}

/** Every value the interface paints, derived from the eight. Names follow the CSS variables of mock.html. */
export interface Derived {
  /** 底比字深 is a dark theme; there is no separate switch. */
  dark: boolean
  darkest: string
  lightest: string
  paper: string
  ink: string
  slab: string
  acid: string
  /** 警, held at the floor against 底. */
  alert: string
  /** The two grey text levels and the divider: 字 mixed into 底. */
  ink2: string
  ink3: string
  rule: string
  /** The colour text on the slab actually sits on (the slab as drawn by the texture). */
  slabBase: string
  slabFill: string
  /** The big page numeral on the slab. */
  slabTint: string
  onSlab: string
  onSlab2: string
  /** Text on a solid plate of 板 colour (the selected tab). */
  onPlate: string
  onAcid: string
  onAlert: string
  /** Footer and drawer: 字 in light themes; 底 lifted a tenth toward 字 in dark ones. */
  bar: string
  /** The bar's colour without its translucency, for contrast. */
  barBase: string
  onBar: string
  onBar2: string
  /** The quietest text on the bar and in a drawer. */
  onBar3: string
  /** ST-16F F-18, F-23: 警 as words and marks on 底, on the slab and on the bar: held at {@link READABLE} there. The plate stays `alert`. */
  alertInk: string
  alertSlab: string
  alertBar: string
  /** The line from a label to the controller. */
  wire: string
  /** The slab's colour as thin strokes or letters on 底 (the App's name): held at 3:1, unless `shellLine` outlines it. */
  slabInk: string
  /** Outline around the white controller when the slab is too light; `transparent` otherwise. */
  shellLine: string
  /** Outline around the focus chip when 光 is too close to 底 or the slab; `transparent` otherwise. */
  focusLine: string
  slotBg: string
  slotFg: string
  slotLine: string
  /** Highlights in the context-panel art. */
  artHi: string
  dialZone: string
  dialDot: string
  /** Around the window (the mock's page background). */
  outside: string
  tex: Texture
  lean: Lean
}

// Fixed text candidates the mock offers for 光 and 警 (晴空's ink and white); kept so 晴空 derives identically.
const MOCK_INK = '#0b1026'

export function derive(input: Theme): Derived {
  const theme = normalize(input)
  const { paper, slab, acid, alert } = theme.colors, tex = theme.tex, flat = tex === 'flat'
  // TASTE-604, guard 1 (字自动挑): 字 too close to 底 to read is swapped for black or white, so the page always reads.
  const ink = inkOn(paper, theme.colors.ink)
  const dark = lum(paper) < lum(ink), darkest = dark ? paper : ink, lightest = dark ? ink : paper
  // The glass slab is slab at `glass` over the page. 辉光 also glows (scope.css --tex-slab-filter: a drop-shadow in slab,
  // then one at 70% of what that made) and the glow shows through the glass, so its middle is denser than the glass alone.
  // slabBase is what the slab looks like in its middle: what stands on it in 板 colour (the action row over scrolled
  // content) matches it (SHAPE-FIX; measured in Chrome: 0.189 of the slab for 0.06 of glass).
  const glass = tex === 'holo' ? 0.16 : 0.06
  const glowed = 1 - (1 - glass) * (1 - glass)
  const seen = tex === 'glow' ? 1 - (1 - glowed) * (1 - glowed * 0.7) : glass
  const slabBase = flat ? slab : mix(paper, slab, seen)
  const onSlab = readable(slabBase, [lightest, darkest]), onAlert = readable(alert, [MOCK_INK, WHITE, darkest, lightest])
  const onAcid = readable(acid, [darkest, lightest, MOCK_INK, WHITE])
  const barBase = dark ? mix(paper, ink, 0.1) : ink
  const onBar = readable(barBase, [dark ? ink : paper])
  // F-21: the quietest level is read too (group names, placeholders). It also stands in a writing box, whose ground is
  // 5% of 字 (inputs.css), so it is asked for a little over READABLE.
  const quiet = 5
  const ink2 = quietShare(paper, ink, 0.64, 0.9, READABLE + 0.05, 0.1)
  // The bar's cards and fields are lighter than the bar (10% of its text).
  const quietOnBar = 6.2
  // F-22: text on the slab may be light on a saturated colour (color.ts `readable`); a chosen row lightens the slab a little.
  const onSlabFloor = wantsLight(slabBase) ? LIGHT_READABLE + 0.5 : quiet
  return {
    dark, darkest, lightest, paper, ink, slab, acid, alert,
    ink2: mix(paper, ink, ink2), ink3: mix(paper, ink, quietShare(paper, ink, 0.4, ink2, READABLE + 0.05, 0.06)), rule: alpha(ink, 0.13),
    slabBase,
    slabFill: flat ? slab : alpha(slab, glass),
    slabTint: flat ? mix(slab, onSlab, 0.17) : alpha(slab, 0.26),
    onSlab, onSlab2: alpha(onSlab, quietShare(slabBase, onSlab, 0.78, 1, onSlabFloor)),
    onPlate: readable(slab, [lightest, darkest]), onAcid, onAlert,
    bar: dark && tex === 'holo' ? alpha(barBase, 0.86) : barBase, barBase, onBar, onBar2: alpha(onBar, 0.66),
    onBar3: mix(barBase, onBar, quietShare(barBase, onBar, 0.45, 0.8, quietOnBar)),
    alertInk: holdOn(paper, alert, quiet), alertSlab: holdOn(slabBase, alert, READABLE), alertBar: holdOn(barBase, alert, READABLE),
    wire: contrast(ink, slabBase) > 2.2 ? ink : onSlab,
    slabInk: contrast(WHITE, slabBase) < NEAR ? slab : holdOn(paper, slab, ALERT_FLOOR),
    shellLine: contrast(WHITE, slabBase) < NEAR ? darkest : 'transparent',
    // 底 and the slab colour, not slabBase: a glass slab's base is the glow seen through it (SHAPE-FIX), not where 光 lands.
    focusLine: [paper, slab].some(under => distance(acid, under) < FOCUS_NEAR) ? onAcid : 'transparent',
    slotBg: flat ? onSlab : alpha(slab, 0.1),
    slotFg: flat ? readable(onSlab, [darkest, lightest]) : onSlab,
    slotLine: flat ? 'transparent' : alpha(onSlab, 0.6),
    artHi: contrast(acid, slabBase) > 1.6 ? acid : onSlab,
    dialZone: contrast(acid, onAlert) > 1.6 ? acid : alert,
    dialDot: best(onAlert, [WHITE, MOCK_INK]),
    outside: dark ? BLACK : mix(paper, ink, 0.12),
    tex, lean: lean(theme.angle),
  }
}

/**
 * TASTE-214: 警 too close to 光 or the slab (混凝土: 警 = 光). A red bin must not read as only the focus colour then:
 * the delete marks get an outline in 墨 (`data-alert="near"` on the root, blocks.css).
 */
export function alertNear(input: Theme): boolean {
  const { alert, acid, slab } = normalize(input).colors
  return [acid, slab].some(near => distance(alert, near) < FOCUS_NEAR)
}

/** 字 as painted: the player's 字 when it reads on 底, black or white otherwise (TASTE-604, guard 1). */
export const inkOn = (paper: string, ink: string): string => contrast(ink, paper) >= READABLE ? ink : readable(paper, [ink, BLACK, WHITE])

/**
 * TASTE-604: a theme as the editor and the importer keep it — 警 stopped at its floor against 底 (guard 3). The other
 * two guards (字自动挑, 焦点自动描边) are in `derive` and need no change to the eight values.
 */
export function guardTheme(input: Theme): Theme {
  const theme = normalize(input)
  return { ...input, colors: { ...input.colors, alert: theme.colors.alert } }
}

/** What the guards did to a theme, or colours too close to tell apart: said in the editor, never refused. */
export type ThemeWarning = 'ink' | 'focus' | 'alertFloor' | 'slab' | 'alertNear'
export function themeWarnings(input: Theme): ThemeWarning[] {
  const theme = normalize(input), { paper, ink, slab, alert } = theme.colors, d = derive(theme)
  const out: ThemeWarning[] = []
  if (contrast(ink, paper) < READABLE) out.push('ink')
  if (d.focusLine !== 'transparent') out.push('focus')
  if (contrast(alert, paper) < ALERT_FLOOR + 0.05) out.push('alertFloor')
  if (distance(slab, paper) < FOCUS_NEAR) out.push('slab')
  if (alertNear(theme)) out.push('alertNear')
  return out
}

/** Every pair of (text, the solid block it sits on) the model promises is readable. */
export function textOnBlocks(d: Derived): [name: string, text: string, block: string][] {
  const pairs: [string, string, string][] = [
    ['ink', d.ink, d.paper],
    ['onSlab', d.onSlab, d.slabBase], ['onPlate', d.onPlate, d.slab], ['onAcid', d.onAcid, d.acid],
    ['onAlert', d.onAlert, d.alert], ['onBar', d.onBar, d.barBase],
  ]
  if (d.tex === 'flat') pairs.push(['slotFg', d.slotFg, d.slotBg])
  return pairs
}

/** R3-08 · 护栏的六个读数 (design.md §3.13 D 「一套主题怎样算配好了」 1). */
export type GuardId = 'inkPaper' | 'inkSlab' | 'inkAcid' | 'inkAlert' | 'acidFound' | 'alertLoud'
export interface GuardReading {
  id: GuardId
  /** The reading: a contrast ratio, or for 光找得到 the smaller colour distance ÷ 10 (so all six read on one scale). */
  value: number
  /** At or over its floor. */
  ok: boolean
  /** The pair it measures (the text or mark, and what it sits on), for the little sample beside the reading. */
  fg: string
  bg: string
}
/** The floors: 字压底 / 板 / 光 4.5, 字压警 3.5, 光对底和板的色差 20, 警对底 2.4. */
export const guardFloors: Record<GuardId, number> = { inkPaper: 4.5, inkSlab: 4.5, inkAcid: 4.5, inkAlert: 3.5, acidFound: 2, alertLoud: 2.4 }

export function guardReadings(input: Theme): GuardReading[] {
  const d = derive(input)
  const found = Math.min(distance(d.acid, d.paper), distance(d.acid, d.slabBase)) / 10
  const reading = (id: GuardId, value: number, fg: string, bg: string): GuardReading => ({ id, value, ok: value >= guardFloors[id], fg, bg })
  return [
    reading('inkPaper', contrast(d.ink, d.paper), d.ink, d.paper),
    reading('inkSlab', contrast(d.onSlab, d.slabBase), d.onSlab, d.slabBase),
    reading('inkAcid', contrast(d.onAcid, d.acid), d.onAcid, d.acid),
    reading('inkAlert', contrast(d.onAlert, d.alert), d.onAlert, d.alert),
    reading('acidFound', found, d.acid, d.slabBase),
    reading('alertLoud', contrast(d.alert, d.paper), d.alert, d.paper),
  ]
}
