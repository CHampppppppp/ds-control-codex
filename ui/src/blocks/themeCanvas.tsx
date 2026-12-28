// FIX-1207 · 9 · 工坊 › 主题 is one interactive sample; ST-03 (STAGE design.md §3.2, approved-theme.png) gives it its
// final composition. From the top:
//
// - 操作条: the real actions of the theme looked at (the page gives them as `bar`), on the paper, never scrolled away and
//   never a place to colour. Nothing in the sample below acts, so the two cannot be taken for each other.
// - 样章 (about two thirds): a frame in the theme being looked at — the scene tabs (样章 · 键位 · 提醒 · 设置, the only
//   live thing in it: they change the scene and nothing else), the scene, a bottom bar. Every part a scene names
//   (themeScenes.tsx `sceneObjects`: a stable id, the colour it wears, its outline) is a place to colour: the mouse or the
//   controller on it rings it along its own shape (TB-06) and the title's small line says which of the five colours it
//   wears; ✕ or a click opens its colour's small spectrum (ST-04, colorSpectrum.tsx) beside it, and every move shows on
//   the sample at once (TB-05, §3.14.10). The slab's right edge is a handle the mouse drags for the lean.
// - 调色栏 (the third on the right): the five colours as five rows (a dot, the name, the value), each opening the same
//   spectrum; the lean (← → one degree) and the texture.
// - ST-04: one click opens the whole spectrum (no menu, no swatch row first, no 「更多」); closing it (a click outside, the
//   row again, a candidate, ✕ on the held plane) keeps the colour as one step; ○ / Esc puts back what it was. 按住对照
//   (CompareButton, below) shows the theme before editing while held. Where a spectrum opens is measured so it never
//   covers what it colours (the compact two-column one where the full one has no room).
// - 主题架 (under both): the page's rack.
//
// The scene shown and the colour being picked are this block's; what the colours are, the lean and the texture are the
// page's. The four scenes wear one draft. Not exported from blocks/index.ts (it imports the theme scope).
import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type PointerEvent as ReactPointerEvent, type ReactNode } from 'react'
import { CircleAlert } from 'lucide-react'
import { t } from '../i18n'
import { ThemeScope } from '../theme/ThemeScope'
import type { Theme } from '../theme'
import { Popover } from './popover'
import { type Swatch } from './fields'
import { Button } from './buttons'
import { ColorSpectrum } from './colorSpectrum'
import { AmountRow, ChoiceRow } from './rows'
import { OptionGroup } from './options'
import { usePaneHeight } from './layout'
import { chosenWedgeRing, sceneSize } from './themeSample'
import { Scene, SceneFrame, frameObjects, sceneObjects, type CanvasRole, type SceneId, type SceneObject } from './themeScenes'
import { clipPoints, ringCircle, ringPolygon, ringRect, ringSegment, union, type Pt, type Rect } from './canvasRing'
import { usePadCue } from '../pad/PadLayer'
import './themeSample.css'
import './themeCanvas.css'

export type { CanvasRole, SceneId } from './themeScenes'

export interface CanvasColor {
  /** The colour's name (底色、字色、面板、高光、警示): what a part is said to wear while it is looked at. */
  name: string
  value: string
  /** The swatches its strip offers, each named. */
  colors: readonly Swatch[]
  onCommit: (color: string) => void
  /** Guard readings about this colour that are under their floor: one short line each. */
  warnings?: readonly string[]
  /** ST-04: why a colour being tried will not show as picked, and what it shows as instead (the contrast guard). */
  guard?: (color: string) => string | null
}

/** ST-04: the colour being picked: where it was opened (a row's role or a part's id), the role, what it was, what is tried. */
interface Picking { key: string; role: CanvasRole; start: string; draft: string; cancelled: boolean
  /** The colour's keeping as it was when the spectrum opened: a click outside that closes it may also look at another
   *  theme (the rack), and the layer closes after that click; what was picked belongs to the theme it was picked on. */
  commit: (color: string) => void }

/** How much room above or below a part the full spectrum takes (its height, the gap and the edge's gutter). */
const SPECTRUM_ROOM = 320
/** The five colours in the order of the palette's rows (the share text's order). */
const roleOrder: readonly CanvasRole[] = ['paper', 'ink', 'slab', 'acid', 'alert']
/** Large grounds (the page, the slab): the mouse clicks them anywhere, the controller stops on a small anchor in their
 *  corner (a box as large as the page would swallow every step of the walk). */
const isBig = (part: SceneObject) => part.outline === 'page' || part.outline === 'slab'
/** Where a large ground's anchor sits in it (its own pixels). */
const anchorOf = (part: SceneObject, box: Box): Box => {
  const size = { width: 40, height: 24 }
  if (part.outline === 'page') return { left: box.width - size.width - 12, top: box.height - size.height - 12, ...size }
  return { left: 12, top: 12, ...size }
}
const find = (root: HTMLElement, part: SceneObject) => root.querySelectorAll(`.b-canvas-sample ${part.selector}`)[part.index ?? 0]

interface Box { left: number; top: number; width: number; height: number }
/** TB-06: the focus ring around a part, along what is seen of it (canvas pixels); `transform` maps a path drawn in the
 *  part's own frame (the wheel's 264 box). */
interface Ring { d: string; transform?: string }
interface Places { boxes: Record<string, Box>
  /** ST-04: the palette's five rows (canvas pixels), so a row's spectrum knows its room too. */
  rows: Record<string, Box>
  rings: Record<string, Ring>
  /** The slab's outline, and its right edge met with the scene's top and bottom (all in the canvas's own pixels). */
  slab: { points: [number, number][]; top: [number, number]; bottom: [number, number] } | null }

/** The page part's virtual size: laid out at the page's own size, never smaller than this (below it, scaled to fit). */
const LEAST = { width: sceneSize.width, height: 440 } as const
/** On a large page it grows with it (up to this), so the page is full of it rather than of empty slab. */
const MOST = 1.6

/** How the scene fills its box: laid out at the box's size over the scale, which keeps at least `LEAST` in it (up to `MOST`). */
function useFill(box: React.RefObject<HTMLElement | null>, scene: SceneId) {
  const [fill, setFill] = useState<{ width: number; height: number; scale: number }>({ width: LEAST.width, height: LEAST.height, scale: 1 })
  useLayoutEffect(() => {
    const element = box.current
    if (!element) return
    const measure = () => {
      const w = element.clientWidth, h = element.clientHeight
      if (w <= 0 || h <= 0) return
      const scale = Math.min(MOST, w / LEAST.width, h / (scene === 'overview' ? 350 : LEAST.height))
      setFill(now => now.scale === scale && now.width === w / scale && now.height === h / scale ? now : { width: w / scale, height: h / scale, scale })
    }
    measure()
    const watch = typeof ResizeObserver === 'function' ? new ResizeObserver(measure) : null
    watch?.observe(element)
    return () => watch?.disconnect()
  }, [box, scene])
  return fill
}

/** How far the ring's middle is from a part: a gap of 3 and half its line of 2 (§3.14.10). */
const RING = 4
/** The lines of text an element shows (not the box it stands in). */
function textRects(element: Element): DOMRect[] {
  // One text node at a time: a range over the element would also give the whole boxes of the blocks inside it.
  const rects: DOMRect[] = [], walk = document.createTreeWalker(element, NodeFilter.SHOW_TEXT), range = document.createRange()
  for (let node = walk.nextNode(); node; node = walk.nextNode()) {
    if (!node.textContent?.trim()) continue
    range.selectNodeContents(node)
    if (typeof range.getClientRects === 'function') rects.push(...range.getClientRects())
  }
  return rects
}
/** A slanted piece's outline in canvas pixels (its own clip-path, or its ::before's: the slice behind a button or a row). */
function shapeOf(element: HTMLElement, at: DOMRect, scale: number): Pt[] | null {
  const r = element.getBoundingClientRect()
  if (r.width <= 0 || r.height <= 0) return null
  const shape = [getComputedStyle(element).clipPath, getComputedStyle(element, '::before').clipPath].map(clip => clipPoints(clip, r.width, r.height, scale)).find(Boolean)
  return shape ? shape.map(q => ({ x: q.x + r.left - at.left, y: q.y + r.top - at.top })) : null
}
/** What is seen of a part, as a ring around it (TB-06): the words of a title, a wedge's outline, a slice's slant, a round
 *  thing's roundness; the box only for what is a box. `at`: the canvas's corner; `scale`: the sample's. */
function ringOf(part: SceneObject, found: Element, at: DOMRect, scale: number, box: Box): { ring: Ring; seen?: Box } {
  const local = (r: Rect): Box => ({ left: r.left - at.left, top: r.top - at.top, width: r.width, height: r.height })
  if (part.outline === 'wedge') {
    const svg = found.closest('svg')
    if (svg) {
      const r = svg.getBoundingClientRect(), wheel = chosenWedgeRing(0).size, k = r.width / wheel
      return { ring: { d: chosenWedgeRing(RING / k).d, transform: `translate(${(r.left - at.left).toFixed(1)} ${(r.top - at.top).toFixed(1)}) scale(${k.toFixed(4)})` } }
    }
  }
  if (part.outline === 'line' && found.tagName.toLowerCase() === 'line' && typeof DOMPoint === 'function') {
    const line = found as SVGLineElement, matrix = typeof line.getScreenCTM === 'function' ? line.getScreenCTM() : null
    if (matrix) {
      const end = (x: number, y: number) => { const q = new DOMPoint(x, y).matrixTransform(matrix); return { x: q.x - at.left, y: q.y - at.top } }
      return { ring: { d: ringSegment(end(line.x1.baseVal.value, line.y1.baseVal.value), end(line.x2.baseVal.value, line.y2.baseVal.value), RING) } }
    }
  }
  if (part.outline === 'text') {
    const seen = union(textRects(found).map(local))
    if (seen) return { ring: { d: ringRect(seen, RING) }, seen }
  }
  // The page itself: inside its edges (outside them is the window).
  if (part.outline === 'page') return { ring: { d: ringRect(box, -RING) } }
  if (found instanceof HTMLElement) {
    const r = found.getBoundingClientRect(), style = getComputedStyle(found)
    // A slanted piece: itself, or the slanted pieces inside a wrapper that is wider than they are (a field in its row, the
    // two halves of a page switch): the ring runs along the first one's left side and the last one's right side.
    const own = shapeOf(found, at, scale)
    const pieces = own ? [own] : [...found.querySelectorAll<HTMLElement>('*')]
      .map(inner => shapeOf(inner, at, scale)).filter((q): q is Pt[] => !!q && q.length === 4)
    if (pieces.length) {
      const sorted = [...pieces].sort((p, q) => Math.min(...p.map(v => v.x)) - Math.min(...q.map(v => v.x)))
      const first = sorted[0], last = sorted[sorted.length - 1]
      const quad = first === last ? first : [first[0], last[1], last[2], first[3]]
      return { ring: { d: ringPolygon(quad, RING) } }
    }
    const radius = parseFloat(style.borderTopLeftRadius) * scale || 0
    if (radius >= r.height / 2 - 0.5 && Math.abs(r.width - r.height) < 1) return { ring: { d: ringCircle(local(r), RING) } }
    return { ring: { d: ringRect(local(r), RING, radius) } }
  }
  return { ring: { d: ringRect(local(found.getBoundingClientRect()), RING) } }
}

/** Where every element is, in the canvas (again when the page resizes, the slab leans or the rows step back from it). */
function usePlaces(root: React.RefObject<HTMLDivElement | null>, scale: number, parts: readonly SceneObject[], scene: SceneId) {
  const [places, setPlaces] = useState<Places | null>(null)
  useLayoutEffect(() => {
    const element = root.current
    const sample = element?.querySelector('.b-canvas-sample')
    if (!element || !sample) return
    const measure = () => {
      const at = element.getBoundingClientRect()
      const boxes: Record<string, Box> = {}, rings: Record<string, Ring> = {}
      for (const part of parts) {
        const found = find(element, part)
        if (!found) continue
        const r = found.getBoundingClientRect()
        // A thin thing (the leader line) gets a hand's width to point at.
        const grow = (size: number) => Math.max(0, 16 - size) / 2
        boxes[part.id] = { left: r.left - at.left - grow(r.width), top: r.top - at.top - grow(r.height), width: Math.max(16, r.width), height: Math.max(16, r.height) }
        if (part.outline === 'slab') continue
        // The frame's parts stand outside the scaled scene.
        const { ring, seen } = ringOf(part, found, at, part.id.startsWith('frame.') ? 1 : scale, boxes[part.id])
        rings[part.id] = ring
        // A title is where its words are, not the whole row it stands in (the mouse finds it there too).
        if (seen) boxes[part.id] = seen
      }
      const slabPart = parts.find(part => part.outline === 'slab')
      const svg = slabPart ? find(element, slabPart) as SVGSVGElement | undefined : undefined, polygon = svg?.querySelector('polygon')
      let slab: Places['slab'] = null
      if (svg && polygon) {
        const r = svg.getBoundingClientRect(), numbers = (polygon.getAttribute('points') ?? '').trim().split(/[\s,]+/).map(Number)
        const points: [number, number][] = []
        for (let i = 0; i + 1 < numbers.length; i += 2) points.push([r.left - at.left + numbers[i] * scale, r.top - at.top + numbers[i + 1] * scale])
        if (points.length >= 3) {
          const top = r.top - at.top, bottom = r.bottom - at.top
          const [a, b] = [...points].sort((p, q) => q[0] - p[0]).slice(0, 2).sort((p, q) => p[1] - q[1])
          const x = (y: number) => a[0] + (b[0] - a[0]) * (y - a[1]) / ((b[1] - a[1]) || 1)
          slab = { points, top: [x(top), top], bottom: [x(bottom), bottom] }
          rings[slabPart!.id] = { d: ringPolygon(points.map(([px, py]) => ({ x: px, y: py })), RING) }
        }
      }
      const rows: Record<string, Box> = {}
      for (const row of element.querySelectorAll<HTMLElement>('.b-canvas-role[data-role]')) {
        const r = row.getBoundingClientRect()
        rows[row.dataset.role!] = { left: r.left - at.left, top: r.top - at.top, width: r.width, height: r.height }
      }
      const next: Places = { boxes, rings, rows, slab }
      setPlaces(now => JSON.stringify(now) === JSON.stringify(next) ? now : next)
    }
    measure()
    const resize = typeof ResizeObserver === 'function' ? new ResizeObserver(measure) : null
    resize?.observe(element)
    const watch = typeof MutationObserver === 'function' ? new MutationObserver(measure) : null
    watch?.observe(sample, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ['points', 'style'] })
    return () => { resize?.disconnect(); watch?.disconnect() }
  }, [root, scale, parts, scene])
  return places
}

const px = (box: Box): CSSProperties => ({ left: box.left, top: box.top, width: box.width, height: box.height })
const shape = (points: readonly (readonly [number, number])[], box: Box) =>
  ({ ['--b-spot-shape' as string]: points.map(([x, y]) => `${(x - box.left).toFixed(1)}px ${(y - box.top).toFixed(1)}px`).join(', ') }) as CSSProperties

/** TB-03 / ST-03: the real action bar's three groups. */
export interface CanvasBar {
  label: string
  /** Left: the name (or the box renaming it) and the pencil. */
  name: ReactNode
  /** After the name: the state tags (预设 / 自己的 · 正在用 · 没保存). */
  tags: ReactNode
  /** Right: 随机一套 · 撤销 · 重做 · 保存 · 用这套 · 复制一套 · 分享 · 删除. */
  actions: ReactNode
}

export function ThemeCanvas({ theme, label, colors, onDraft, angle, texture, bar, rack, keys, palette, scene: shownScene, onScene }: {
  /** What the sample wears (with the colour being tried, while one is). */
  theme: Theme
  label: string
  colors: Record<CanvasRole, CanvasColor>
  /** The colour being tried on a role (null: none; put back). */
  onDraft: (role: CanvasRole, color: string | null) => void
  /** The lean: its name (「斜度」), how a value is said (「右倾 12°」), set to a value; false when it did not move. */
  angle: { name: string; value: number; min: number; max: number; text: (value: number) => string; onSet: (value: number) => boolean }
  /** The texture: its name (「质感」), the choices, set one. */
  texture: { name: string; value: string; options: readonly { value: string; label: string }[]; onSet: (value: string) => void }
  /** The real actions above the sample. */
  bar: CanvasBar
  /** Under the sample and the palette: the rack. */
  rack: ReactNode
  /** The palette column's name for assistive technology. */
  palette: string
  /** TB-03: the page's own keys for the footer (`data-pad-keys`, 「save:保存;primary:用这套」). */
  keys?: string
  /** The scene shown, when the page holds it (default: this block does, starting on the overview). */
  scene?: SceneId
  onScene?: (scene: SceneId) => void
}) {
  const cue = usePadCue()
  const root = useRef<HTMLDivElement>(null), sceneBox = useRef<HTMLDivElement>(null)
  // From the page's top to the bottom bar, as every page (`--b-pane`).
  usePaneHeight(true, root, 48)
  const [ownScene, setOwnScene] = useState<SceneId>('overview')
  const scene = shownScene ?? ownScene
  const parts = useParts(scene)
  const fill = useFill(sceneBox, scene)
  const places = usePlaces(root, fill.scale, parts, scene)
  const [looking, setLooking] = useState<string | null>(null)
  /** The colour of the part looked at: said in the scene title's small line (§3.14.10). */
  const lookingRole = parts.find(part => part.id === looking)?.role ?? null
  const lastRole = useRef<CanvasRole | null>(null)
  const latestAngle = useRef(angle); latestAngle.current = angle
  // The slab's edge: a sideways drag, one degree a step.
  const lean = useDrag(step => { const now = latestAngle.current, moved = now.onSet(Math.max(now.min, Math.min(now.max, now.value + step))); cue(moved ? 'detent' : 'wall') }, 8)
  /** Looked at (the mouse, or the focus): outlined and named; a step onto another colour's part is felt. */
  const look = (part: SceneObject | null) => {
    setLooking(part?.id ?? null)
    if (part && lastRole.current && lastRole.current !== part.role) cue('edge')
    if (part) lastRole.current = part.role
  }
  const turn = (next: SceneId) => {
    if (next === scene) return
    // A new scene is a new page of the sample: the select cue, as turning the texture.
    setOwnScene(next); onScene?.(next); setLooking(null); cue('select')
  }
  useEffect(() => { setLooking(null) }, [scene])

  // ST-04 (handoff §1, acceptance T7): a row or a part opens the whole small spectrum at once, nothing in between. Every
  // move is worn by the sample at once (onDraft); closing keeps it as one step of the history (onCommit, once), unless it
  // was given up (○ / Esc), which puts back what it was. 「还原此色」 goes back to it without closing.
  const [picking, setPicking] = useState<Picking | null>(null)
  const pickingNow = useRef<Picking | null>(null); pickingNow.current = picking
  const latestColors = useRef(colors); latestColors.current = colors
  const opened = (key: string, role: CanvasRole) => (panel: DOMRect | null) => {
    const now = pickingNow.current
    if (panel) {
      if (now?.key === key) return
      const start = latestColors.current[role].value.toLowerCase()
      const next = { key, role, start, draft: start, cancelled: false, commit: latestColors.current[role].onCommit }
      pickingNow.current = next; setPicking(next)
      return
    }
    if (now?.key !== key) return
    pickingNow.current = null; setPicking(null)
    // No cue here: the layer closing says drawer-out for the same press (ST-15 input-spec §4 一下一个提示).
    if (!now.cancelled && now.draft !== now.start) now.commit(now.draft)
    onDraft(role, null)
  }
  const tryOn = (color: string) => {
    const now = pickingNow.current
    if (!now || color === now.draft) return
    const next = { ...now, draft: color }
    pickingNow.current = next; setPicking(next); onDraft(now.role, color)
  }
  /** The spectrum for a role, opened from `key` (a part's id or the row's role); `close` closes its layer, keeping it. */
  const strip = (key: string, role: CanvasRole, close: () => void, compact?: boolean) => {
    const color = colors[role], open = picking?.key === key
    const value = open ? picking.draft : color.value
    return <span className="b-canvas-strip"
      // ST-05: a candidate the controller walked onto is already the one tried (checked), so its own press changes nothing:
      // it still keeps it and closes, as a click on any other does.
      onClick={event => { if (open && (event.target as HTMLElement).closest('.b-swatches [role="radio"]')) close() }}
      onKeyDown={event => { if (event.key === 'Escape' && !event.defaultPrevented && pickingNow.current?.key === key) pickingNow.current = { ...pickingNow.current, cancelled: true } }}
      onFocus={event => {
        // A candidate the controller steps onto is tried at once (TB-05).
        const target = event.target as HTMLElement
        if (!target.closest('.b-swatches')) return
        const swatch = color.colors.find(item => item.name === target.getAttribute('aria-label'))
        if (swatch && open) { tryOn(swatch.value.toLowerCase()); cue('detent') }
      }}>
      <ColorSpectrum compact={compact} label={color.name} value={value} start={open ? picking.start : color.value} colors={color.colors} active={open}
        note={color.guard ? open ? color.guard(value) : null : undefined}
        onChange={tryOn} onPick={next => { tryOn(next.toLowerCase()); close() }} onDone={close} />
    </span>
  }
  /** Where a spectrum may open: the whole canvas (a row's reaches over the gap toward the sample and down over the rack,
   *  as approved-picker.png; a part's leaves the sample's frame rather than cover the part itself). */
  const canvasArea = () => root.current?.getBoundingClientRect()
  const closeIn = (selector: string) => () => {
    const details = root.current?.querySelector<HTMLDetailsElement>(`${selector} details`)
    if (!details?.open) return
    details.open = false
    details.querySelector<HTMLElement>('summary')?.focus({ preventScroll: true })
  }

  /** A part with less room above and below it in the canvas than the full spectrum needs gets the compact one (two
   *  columns, about 190px high), so the spectrum never covers the part it colours (acceptance: 小窗无取色条遮住目标).
   *  `inside`: a large ground's own box, which its anchor's box is measured in. */
  const short = (box: Box, inside: Box | null) => {
    const height = root.current?.clientHeight ?? 0, top = (inside?.top ?? 0) + box.top
    return Math.max(top, height - top - box.height) < SPECTRUM_ROOM
  }
  const spots = (p: Places) => parts.map(part => {
    const box = p.boxes[part.id]
    if (!box) return null
    const color = colors[part.role], big = isBig(part)
    const cut = part.outline === 'slab' && p.slab ? shape(p.slab.points, box) : undefined
    return <div key={part.id} className="b-canvas-spot" data-role={part.role} data-part={part.id} data-slab={part.outline === 'slab' || undefined}
      data-looking={looking === part.id || undefined} style={{ ...px(box), ...cut }}
      onMouseEnter={() => look(part)} onMouseLeave={() => look(null)} onFocus={() => look(part)} onBlur={() => look(null)}>
      {big && <div className="b-canvas-area" aria-hidden="true" onClick={() => {
        const details = root.current?.querySelector<HTMLDetailsElement>(`[data-part="${part.id}"] details`)
        if (details && !details.open) details.open = true
      }} />}
      <div className="b-canvas-anchor" style={big ? px(anchorOf(part, box)) : undefined}>
        <Popover across beside within={canvasArea} label={color.name}
          focus=".b-spectrum-plane" head={<span className="b-canvas-tag">{color.name}</span>} onOpen={opened(part.id, part.role)}>
          {strip(part.id, part.role, closeIn(`[data-part="${part.id}"]`), short(big ? anchorOf(part, box) : box, big ? box : null))}
        </Popover>
      </div>
    </div>
  })

  /** TB-06: one ring, around the part looked at, along its shape: a line of 字 with a line of 底 on each side. */
  const ring = (p: Places) => {
    const at = looking ? p.rings[looking] : undefined
    if (!at) return null
    return <svg className="b-canvas-ring" aria-hidden="true">
      {['out', 'in'].map(line => <path key={line} data-line={line} d={at.d} transform={at.transform} />)}
    </svg>
  }

  const marks = (p: Places) => roleOrder.map(role => {
    const warnings = colors[role].warnings ?? []
    const first = parts.find(part => part.role === role && !isBig(part) && p.boxes[part.id])
    const box = first && p.boxes[first.id]
    if (!warnings.length || !box) return null
    return <i key={role} className="b-canvas-warn" title={warnings.join(' · ')} style={{ left: box.left + box.width - 10, top: box.top - 10 }}><CircleAlert size={14} /></i>
  })

  const handles = (p: Places) => {
    if (!p.slab) return null
    const { top: [tx, ty], bottom: [bx, by] } = p.slab
    const strip = 12
    const edgeBox: Box = { left: Math.min(tx, bx) - strip, top: ty, width: Math.abs(tx - bx) + 2 * strip, height: by - ty }
    // The edge is the mouse's (a drag); the controller changes the lean on the palette's 斜度 row.
    return <button type="button" tabIndex={-1} data-pad-skip="" className="b-spot-edge b-canvas-edge" aria-hidden="true"
      data-looking={looking === 'angle' || undefined} style={{ ...px(edgeBox), ...shape([[tx - strip, ty], [tx + strip, ty], [bx + strip, by], [bx - strip, by]], edgeBox) }}
      onMouseEnter={() => setLooking('angle')} onMouseLeave={() => setLooking(null)}
      onPointerDown={lean.onPointerDown} onPointerMove={lean.onPointerMove} onPointerUp={lean.onPointerUp} />
  }

  return <div ref={root} className="b-canvas" data-layout="scene" data-pad-keys={keys} data-scene={scene}>
    <div className="b-canvas-bar" role="group" aria-label={bar.label}>
      <div className="b-canvas-bar-name">{bar.name}</div>
      <div className="b-canvas-bar-tags">{bar.tags}</div>
      <div className="b-canvas-bar-acts">{bar.actions}</div>
    </div>
    <ThemeScope theme={theme} className="b-canvas-sample b-sample" role="group" aria-label={label}>
      <SceneFrame scene={scene} onScene={turn}>
        <div ref={sceneBox} className="b-canvas-scene b-sample-body">
          <div className="b-canvas-frame" inert data-pad-skip="" style={{ width: fill.width, height: fill.height, transform: `scale(${fill.scale})` }}>
            <Scene id={scene} size={{ width: fill.width, height: fill.height }} looking={lookingRole ? colors[lookingRole].name : null} />
          </div>
        </div>
      </SceneFrame>
    </ThemeScope>
    <div className="b-canvas-side" role="group" aria-label={palette}>
      <div className="b-canvas-roles">
        {roleOrder.map(role => {
          const color = colors[role], warnings = color.warnings ?? []
          return <div key={role} className="b-canvas-role" data-role={role}>
            <Popover across beside within={canvasArea} label={color.name} focus=".b-spectrum-plane" onOpen={opened(role, role)}
              head={<span className="b-canvas-role-head">
                <i className="b-swatch-dot" aria-hidden="true" style={{ background: picking?.role === role ? picking.draft : color.value }} />
                <b>{color.name}</b>
                {warnings.length > 0 && <span className="b-canvas-role-warn" title={warnings.join(' · ')}><CircleAlert size={14} aria-label={warnings.join(' · ')} /></span>}
                <code>{(picking?.role === role ? picking.draft : color.value).toUpperCase()}</code>
              </span>}>
              {strip(role, role, closeIn(`.b-canvas-role[data-role="${role}"]`), places?.rows[role] ? short(places.rows[role], null) : false)}
            </Popover>
          </div>
        })}
      </div>
      <OptionGroup>
        <AmountRow title={angle.name} value={angle.value} min={angle.min} max={angle.max} step={1} format={angle.text}
          onCommit={next => { if (next !== undefined) angle.onSet(next) }} />
        <ChoiceRow title={texture.name} value={texture.value} options={texture.options} onChange={texture.onSet} />
      </OptionGroup>
    </div>
    <div className="b-canvas-shelf">{rack}</div>
    {places && <div className="b-canvas-spots" data-check-over="">{ring(places)}{spots(places)}{handles(places)}{marks(places)}</div>}
  </div>
}

/** The parts of a scene and the frame around it (one array per scene, so the measuring runs again only on a switch). */
function useParts(scene: SceneId): readonly SceneObject[] {
  const cache = useRef(new Map<SceneId, readonly SceneObject[]>())
  let parts = cache.current.get(scene)
  if (!parts) { parts = [...sceneObjects[scene], ...frameObjects]; cache.current.set(scene, parts) }
  return parts
}

/** A sideways drag: one step every `step` pixels. */
function useDrag(onStep: (step: -1 | 1) => void, step: number) {
  const latest = useRef(onStep); latest.current = onStep
  const from = useRef<number | null>(null)
  return {
    onPointerDown: (event: ReactPointerEvent<HTMLButtonElement>) => { from.current = event.clientX; event.currentTarget.setPointerCapture?.(event.pointerId) },
    onPointerMove: (event: ReactPointerEvent<HTMLButtonElement>) => {
      if (from.current === null) return
      const moved = event.clientX - from.current
      if (Math.abs(moved) < step) return
      latest.current(moved > 0 ? 1 : -1); from.current += Math.sign(moved) * step
    },
    onPointerUp: () => { from.current = null },
  }
}

/**
 * ST-04 · 按住对照 (STAGE design.md §3.2, approved-theme.png): while it is held the page shows what the theme was when
 * editing began; let go, and the draft is back. Held by the mouse (button down), the keyboard (space down) or the
 * controller (✕ picks it up, ✕ or ○ puts it down: `data-pad-hold`). Leaving it in any way lets go: the button up or
 * cancelled, the focus going elsewhere (a scene tab, another window), the controller walking off. It changes nothing:
 * the page only shows another theme while `on`; no draft, history or configuration is touched (acceptance T3).
 */
export function CompareButton({ label, release, on, disabled, onHold }: {
  label: string
  /** The controller hint while it is picked up (「松开」). */
  release: string
  on: boolean
  disabled?: boolean
  onHold: (on: boolean) => void
}) {
  const cue = usePadCue()
  const button = useRef<HTMLButtonElement>(null)
  const latest = useRef({ on, onHold }); latest.current = { on, onHold }
  /** `sound`: the mouse and the keyboard's space (the controller engine says its own open / close). */
  const hold = (next: boolean, sound: boolean) => {
    // D-01: React still sends pointerdown to a disabled button; nothing to compare, nothing to hold.
    if (next === latest.current.on || (next && button.current?.disabled)) return
    latest.current.on = next; latest.current.onHold(next)
    if (sound) cue(next ? 'open' : 'close')
  }
  useEffect(() => {
    const element = button.current
    if (!element) return
    const held = (event: Event) => hold((event as CustomEvent<boolean>).detail, false)
    const away = () => hold(false, false)
    element.addEventListener('padhold', held); window.addEventListener('blur', away)
    return () => { element.removeEventListener('padhold', held); window.removeEventListener('blur', away) }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- `hold` reads `latest`
  // Disabled while held (nothing left to compare): let go.
  useEffect(() => { if (disabled && latest.current.on) hold(false, false) }, [disabled])   // eslint-disable-line react-hooks/exhaustive-deps
  // Gone while held (the page left): let go.
  useEffect(() => () => { if (latest.current.on) latest.current.onHold(false) }, [])
  const up = () => hold(false, true)
  return <Button ref={button} kind="secondary" className="b-canvas-compare" pressed={on} disabled={disabled} data-pad-hold={`confirm:${release},back:${release}`}
    onPointerDown={event => { if (event.button !== 0) return; event.currentTarget.setPointerCapture?.(event.pointerId); hold(true, true) }}
    onPointerUp={up} onPointerCancel={up} onLostPointerCapture={up} onBlur={up}
    onKeyDown={event => { if (event.key === ' ') { event.preventDefault(); if (!event.repeat) hold(true, true) } else if (event.key === 'Escape' && latest.current.on) up() }}
    onKeyUp={event => { if (event.key === ' ') up() }}>{label}</Button>
}
