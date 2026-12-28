// SHAPE-02 · 板边旁的一列 (design.md §3.17「文字列全直」). A column beside one of the slab's leaning edges is straight: its
// rows' ends make one upright line, clear of the edge by 留白 where the edge comes furthest in over the column's height.
// The triangle between that line and the edge stays empty. The page never writes an offset: the layouts here and the
// window layout place the column, and the slab, from `splitAt`.
//
// The one thing that still touches the edge is the selected or focused row of a list on the paper (`ReachBands`): a strip
// from the window's left that runs past the slab's edge by `reachPast` and is cut there at the theme's angle, floating on
// the slab with the third shadow (--lift-3). Rows standing on the slab are a straight strip of their own.
import { useLayoutEffect, useRef, type RefObject } from 'react'
import { slabOf, useSlabGeometry } from './Slab'
import { edgeAt } from './slabGeometry'

/** Clear room between a column and the slab's edge (design.md §3.13 A.1 留白). */
export const edgeGutter = 24
/** How far the selected row of a list runs past the slab's edge (§3.17: 约 28px). */
export const reachPast = 28

/**
 * The upright line a column spanning `top`–`bottom` stands at: `after` the edge (the column is right of it) → its start;
 * `before` → its end. `edgeX` is the edge's x at a height.
 */
export function clearLine(edgeX: (y: number) => number, top: number, bottom: number, side: 'before' | 'after', gutter = edgeGutter): number {
  const a = edgeX(top), b = edgeX(bottom)
  return side === 'after' ? Math.max(a, b) + gutter : Math.min(a, b) - gutter
}

/**
 * §3.13 A.5 板让位: where the slab's edge stands between a straight column of rows and a hard block (an editor, a scene, a
 * bench). The region runs from `from` to `to` (page-frame x); `band` is how far the edge travels across the page's height
 * (|lean| × height). Between the two stands `apart`: 留白, the band, 留白. First the hard block keeps `hardWant`; the rows
 * take what is left, at most `rowsWant`; under `rowsMin` (240) the rows keep 240 and the hard block gives way down to
 * `hardMin`. Null: even that does not fit, the page stacks (§3.11). `at`: the edge's x at the page's middle height.
 */
export interface Split { at: number; rows: number; hard: number; apart: number }
export function splitAt({ from, to, band, rowsSide, rowsWant, rowsMin = 240, hardWant, hardMin, gutter = edgeGutter }: {
  from: number; to: number; band: number; rowsSide: 'before' | 'after'; rowsWant: number; rowsMin?: number; hardWant: number; hardMin: number; gutter?: number
}): Split | null {
  const total = to - from - 2 * gutter - Math.abs(band)
  let rows = Math.min(rowsWant, total - hardWant)
  if (rows < rowsMin) rows = rowsMin
  const hard = total - rows
  if (hard < hardMin) return null
  const half = rows + gutter + Math.abs(band) / 2
  return { at: rowsSide === 'before' ? from + half : to - half, rows, hard, apart: 2 * gutter + Math.abs(band) }
}

/** What a band is for: the row the detail shows (板色), or the row the focus is on (光). */
type Reach = 'current' | 'focus'
const rowSelector = '.b-opt'
const currentSelector = `${rowSelector}[aria-current="true"]`, focusSelector = `${rowSelector}[data-pad-focus]`

/**
 * The bands of a list `pane` on the paper beside the slab's `edge` (the list is `before` it). Drawn outside the pane (it
 * scrolls, and would cut them), under the pane's rows and over the slab. Each band follows its row as it scrolls, as the
 * window or the slab changes; a row with a band carries `data-reach` (blocks.css hands its colour and shadow to the band).
 */
export function ReachBands({ pane, edge = 'l' }: { pane: RefObject<HTMLElement | null>; edge?: 'l' | 'r' }) {
  const current = useRef<HTMLDivElement>(null), focus = useRef<HTMLDivElement>(null)
  const geometry = useSlabGeometry()
  const line = geometry && (edge === 'l' ? geometry.left : geometry.right)
  const key = line ? `${line.shown}:${line.top}:${line.bottom}:${geometry.frame.width}:${geometry.frame.height}` : ''
  const held = useRef(geometry); held.current = geometry
  useLayoutEffect(() => {
    const root = pane.current, geometry = held.current
    const bands: Record<Reach, HTMLDivElement | null> = { current: current.current, focus: focus.current }
    const marked = new Set<HTMLElement>()
    const hide = () => { for (const band of Object.values(bands)) if (band) band.hidden = true; for (const row of marked) row.removeAttribute('data-reach'); marked.clear() }
    const slab = root && slabOf(root)
    const side = geometry && (edge === 'l' ? geometry.left : geometry.right)
    if (!root || !geometry || !slab || !side?.shown) return hide
    const place = () => {
      const svg = slab.getBoundingClientRect(), scale = svg.width / geometry.frame.width || 1
      const edgeX = (y: number) => svg.left + edgeAt(side, (y - svg.top) / scale, geometry.frame.height) * scale
      const pane = root.getBoundingClientRect()
      // A list wholly on the other side of the edge (stacked under the detail in a narrow window): no edge to reach.
      const beside = edge === 'l' ? pane.right <= Math.min(edgeX(pane.top), edgeX(pane.bottom)) : pane.left >= Math.max(edgeX(pane.top), edgeX(pane.bottom))
      const focused = root.querySelector<HTMLElement>(focusSelector), chosen = root.querySelector<HTMLElement>(currentSelector)
      const rows: [Reach, HTMLElement | null][] = [['focus', focused], ['current', chosen && chosen !== focused ? chosen : null]]
      for (const row of [...marked]) if (!rows.some(([, r]) => r === row)) { row.removeAttribute('data-reach'); marked.delete(row) }
      for (const [reach, row] of rows) {
        const band = bands[reach]
        if (!band) continue
        const box = row?.getBoundingClientRect()
        // Scrolled out of the pane: no band (it would float over the bar above or the bottom bar).
        if (!row || !box || !beside || box.height === 0 || box.bottom <= pane.top || box.top >= pane.bottom) { band.hidden = true; if (row) { row.removeAttribute('data-reach'); marked.delete(row) }; continue }
        row.setAttribute('data-reach', reach); marked.add(row)
        band.hidden = false
        const host = band.offsetParent?.getBoundingClientRect() ?? { left: 0, top: 0 }
        const top = edgeX(box.top), bottom = edgeX(box.bottom)
        // From the window's left (the list's side) to past the edge: the right end follows the edge, so it is cut at the
        // theme's angle. A list right of an edge (`r`) mirrors it.
        const start = edge === 'l' ? 0 : Math.min(top, bottom) - reachPast, end = edge === 'l' ? Math.max(top, bottom) + reachPast : window.innerWidth
        const width = end - start
        band.style.left = `${(start - host.left).toFixed(1)}px`; band.style.top = `${(box.top - host.top).toFixed(1)}px`
        band.style.width = `${width.toFixed(1)}px`; band.style.height = `${box.height.toFixed(1)}px`
        // Half scrolled out of the pane: cut where the pane ends, so it does not cover the buttons above the list (ST-16G).
        // Elsewhere the inset is negative: the shadow stays whole.
        const over = pane.top - box.top, under = box.bottom - pane.bottom
        band.style.clipPath = over > 0 || under > 0 ? `inset(${over > 0 ? over.toFixed(1) : -64}px -64px ${under > 0 ? under.toFixed(1) : -64}px -64px)` : ''
        const cut = (x: number) => `${(edge === 'l' ? x + reachPast - start : x - reachPast - start).toFixed(1)}px`
        band.style.setProperty('--b-reach-top', cut(top)); band.style.setProperty('--b-reach-bottom', cut(bottom))
      }
    }
    let frame = 0, live = true
    const soon = () => { if (live && !frame) frame = requestAnimationFrame(() => { frame = 0; place() }) }
    // The page slides in (`ds-page-in`) with the list on it: while it slides the list can stand past the edge, so its band
    // is hidden. Place again once every slide under the list stops, however it stops: a cancelled one sends no animationend.
    const waited = new WeakSet<Animation>()
    const afterSlides = () => {
      for (const animation of document.getAnimations?.() ?? []) {
        const target = (animation.effect as KeyframeEffect | null)?.target
        if (animation.playState !== 'running' || !target?.contains(root) || waited.has(animation)) continue
        waited.add(animation)
        animation.finished.then(soon, soon)
      }
    }
    place(); afterSlides()
    // The focus moves (and the open row changes) by attributes: place the bands right away, before the next paint.
    const marks = new MutationObserver(place)
    marks.observe(root, { subtree: true, attributes: true, attributeFilter: ['data-pad-focus', 'aria-current'] })
    // The pane's own height is fixed (`--b-pane`) and it scrolls: rows that grow or arrive above the chosen one (fonts, data)
    // move it without the pane changing size. Watch what the pane holds too.
    const sizes = new ResizeObserver(soon)
    sizes.observe(root)
    for (const child of root.children) sizes.observe(child)
    const rowsChange = new MutationObserver(() => { for (const child of root.children) sizes.observe(child); soon() })
    rowsChange.observe(root, { subtree: true, childList: true })
    root.addEventListener('scroll', soon, { passive: true })
    window.addEventListener('resize', soon)
    // A page slides in (and the slab slides to it) after it mounts: place again once that has settled.
    for (const event of ['transitionend', 'animationend'] as const) document.addEventListener(event, soon, { capture: true, passive: true })
    document.addEventListener('animationstart', afterSlides, { capture: true, passive: true })
    return () => {
      cancelAnimationFrame(frame); marks.disconnect(); rowsChange.disconnect(); sizes.disconnect()
      root.removeEventListener('scroll', soon); window.removeEventListener('resize', soon)
      for (const event of ['transitionend', 'animationend'] as const) document.removeEventListener(event, soon, { capture: true })
      document.removeEventListener('animationstart', afterSlides, { capture: true })
      live = false
      hide()
    }
  }, [pane, edge, key])   // eslint-disable-line react-hooks/exhaustive-deps -- the geometry by value (`key`)
  return <>
    <div ref={current} className="b-reach" data-reach="current" data-edge={edge} aria-hidden="true" hidden><i /></div>
    <div ref={focus} className="b-reach" data-reach="focus" data-edge={edge} aria-hidden="true" hidden><i /></div>
  </>
}
