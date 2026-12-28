// TASTE-210 · 键位标签和指向线（design.md §3.6 总览图，§3.4 窗口尺寸「键位」）。
//
// Labels stand in two columns along the slab's two edges, one key each: a column is centred on the slab's pivot (the
// protagonist's middle), its top row no higher than 64, rows 52 apart; each label keeps 留白 (24) from the edge and follows it
// as it leans. A label is as wide as the window lets it be (to the margin g) and then ends in an ellipsis.
// While a label has the focus (controller, keyboard or the mouse over it), one line runs from its inner end to the part it
// names, with a ring round the part.
//
// ── Where a line ends: `PointerAnchor` (the interface TASTE-304 plugs into) ──
// All in page coordinates: the same frame as the slab (`useSlabGeometry().frame`), origin at the page area's top left.
//   • A fixed point `{ x, y, r? }`: a flat figure. `figurePoint(figure, part)` turns a part recorded as fractions of the
//     figure's width (design.md: 「坐标按手柄宽的比例记」) into one, so the line stays on the part as the figure grows.
//   • A function `() => { x, y, r? } | null`: a part of the 3D controller projected onto the screen. It is called once per
//     animation frame while its label has the focus, so the line follows the model as it turns; `null` hides the line
//     (the part is behind the model or off screen). 304 passes, for each part, a function that projects the part's
//     world position with the stage camera and subtracts the page area's top left.
import { clearLine, edgeGutter } from './edgeRoom'
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { useSlabGeometry } from './Slab'
import { edgeAt } from './slabGeometry'
import { boardColumns } from './prototypes'
import './keyLabels.css'

/** One end of a pointer line, in page coordinates; `r` is the ring round the part (0 or missing: no ring). */
export interface PointerEnd { x: number; y: number; r?: number }
/** A fixed point (a flat figure) or a projection read every frame (a 3D part). See the top of this file. */
export type PointerAnchor = PointerEnd | (() => PointerEnd | null)

/** A part of a flat figure, recorded as fractions of the figure's width, placed where the figure is now. */
export function figurePoint(figure: { left: number; top: number; width: number }, part: { x: number; y: number; r?: number }): PointerEnd {
  return { x: figure.left + part.x * figure.width, y: figure.top + part.y * figure.width, r: part.r === undefined ? undefined : part.r * figure.width }
}

export interface KeyLabel {
  id: string
  /** The key, drawn (`<PadKey id="cross" />`). */
  glyph: ReactNode
  /** What it does in the layer shown; none: the label says `empty`. */
  text?: string
  /** The part it points at. */
  anchor?: PointerAnchor
  /** ST-06: a short mark after the text that is never cut with it (a difference mark, 「12 个 App」): a long action
   *  name ends in an ellipsis before the mark does. Read with the label. */
  mark?: ReactNode
  /** ST-06: said in the quieter ink (an action this scope only inherits). */
  quiet?: boolean
}

/** The fixed numbers of design.md §3.4 「键位」. */
export const labelLayout = { row: 52, compactRow: 46, edgeGap: edgeGutter, top: 64, height: 42 } as const
/** Reserve the section tabs and the 42px action strip, including its breathing room.
 * Both the absolute labels and the in-flow spacer must use the same last row. */
export function boardRows(height: number, pivot: number, count: number, compact: boolean) {
  const bottom = height - 58
  const pitch = Math.max(38, Math.min(compact ? labelLayout.compactRow : labelLayout.row,
    Math.floor((bottom - labelLayout.top) / Math.max(1, count))))
  return { pitch, at: Math.min(pivot, bottom - count * pitch / 2) }
}

/** The window margin g = 夹(24, 0.027W, 48). */
export const pageMargin = (width: number) => Math.round(Math.min(48, Math.max(24, width * 0.027)))

export interface PlacedLabel { id: string; side: 'l' | 'r'; y: number; edge: number; inner: number; outer: number; width: number }

/**
 * Where each label goes: its row's middle `y`, the slab edge at that height, its inner end (`edge ∓ gap`, where the line
 * starts) and its outer limit (the margin). Pure, so it is tested without a layout.
 */
export function placeLabels(counts: { l: number; r: number }, geometry: { at: number; frame: { width: number; height: number }; edge: (side: 'l' | 'r', y: number) => number }, row: number = labelLayout.row) {
  const { width } = geometry.frame, g = pageMargin(width)
  const place = (side: 'l' | 'r', count: number): Omit<PlacedLabel, 'id'>[] => {
    const top = Math.max(labelLayout.top, geometry.at - count * row / 2)
    const ys = Array.from({ length: count }, (_, i) => top + i * row + row / 2)
    // SHAPE-02 (§3.17 文字列全直): one straight column, 留白 clear of the edge where it comes furthest in over the column.
    const inner = clearLine(at => geometry.edge(side, at), top + row / 2 - labelLayout.height / 2, top + (count - 0.5) * row + labelLayout.height / 2, side === 'l' ? 'before' : 'after', labelLayout.edgeGap)
    const outer = side === 'l' ? g : width - g
    return ys.map(y => ({ side, y, edge: geometry.edge(side, y), inner, outer, width: Math.max(0, Math.abs(inner - outer)) }))
  }
  return { l: place('l', counts.l), r: place('r', counts.r) }
}

const read = (anchor: PointerAnchor | undefined): PointerEnd | null => typeof anchor === 'function' ? anchor() : anchor ?? null

/**
 * The line from a label's inner end to its part. Follows a projected anchor every frame. REFIT: the part marks itself
 * (the 3D part lights, `onPoint`), so the line only ends in a small dot at the part's centre; it draws no ring.
 */
function Pointer({ from, anchor }: { from: { x: number; y: number; side: 'l' | 'r' }; anchor: PointerAnchor }) {
  const [end, setEnd] = useState<PointerEnd | null>(() => read(anchor))
  useEffect(() => {
    setEnd(read(anchor))
    if (typeof anchor !== 'function') return
    let id = 0
    const tick = () => { setEnd(now => { const next = anchor(); return now && next && now.x === next.x && now.y === next.y ? now : next }); id = requestAnimationFrame(tick) }
    id = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(id)
  }, [anchor])
  if (!end) return null
  return <g className="b-pointer" data-side={from.side}>
    <line x1={from.x} y1={from.y} x2={end.x} y2={end.y} />
    <circle cx={end.x} cy={end.y} r={pointerDot} />
  </g>
}
/** The dot a pointer line ends in. */
export const pointerDot = 3.5

/**
 * The two columns of key labels, over the slab (inside the same positioned page area as `<Slab>`). Needs a
 * `SlabProvider`; without one it draws nothing.
 */
export function KeyLabels({ label, left, right, empty, compact, onOpen, onPoint, board }: {
  /** The group's name for screen readers (「键位」). */
  label: string
  left: readonly KeyLabel[]; right: readonly KeyLabel[]
  /** What a label without an action says (「未设置」). */
  empty: string
  /** Rows 46 apart instead of 52 (a short window, design.md §3.4). */
  compact?: boolean
  /** ✕ / a click on a label: open its editor (TASTE-209). */
  onOpen?: (id: string) => void
  /** The label that has the focus or the mouse over it (null: none): the figure lights the part it names. */
  onPoint?: (id: string | null) => void
  /** ST-01 (STAGE 整幅展示): the slab covers the page, so the labels are two straight columns at the stage's sides
   *  (`boardColumns`), each a quarter of it, not along the slab's edges. */
  board?: boolean
}) {
  const geometry = useSlabGeometry()
  const [active, setActive] = useState<string | null>(null)
  const report = useRef(onPoint); report.current = onPoint
  useEffect(() => { report.current?.(active) }, [active])
  useEffect(() => () => report.current?.(null), [])
  const hovered = useRef<string | null>(null)
  if (!geometry) return null
  const { frame } = geometry
  // A board's columns stand where an upright edge 留白 past their inner ends would (`placeLabels` keeps 留白 from the edge).
  const columns = board ? boardColumns(frame) : null
  const edge = columns ? (side: 'l' | 'r') => side === 'l' ? columns.inner.l + labelLayout.edgeGap : columns.inner.r - labelLayout.edgeGap
    : (side: 'l' | 'r', y: number) => edgeAt(side === 'l' ? geometry.left : geometry.right, y, frame.height)
  const layout = board && boardRows(frame.height, geometry.at, Math.max(left.length, right.length), !!compact)
  const pitch = layout ? layout.pitch : compact ? labelLayout.compactRow : labelLayout.row
  const height = Math.min(labelLayout.height, pitch)
  const placed = placeLabels({ l: left.length, r: right.length }, { at: layout ? layout.at : geometry.at, frame, edge }, pitch)
  const spots = columns ? { l: placed.l.map(spot => ({ ...spot, width: Math.min(spot.width, columns.width) })), r: placed.r.map(spot => ({ ...spot, width: Math.min(spot.width, columns.width) })) } : placed
  const all = [...left.map((item, i) => ({ item, spot: spots.l[i] })), ...right.map((item, i) => ({ item, spot: spots.r[i] }))]
  const shown = all.find(({ item }) => item.id === active)
  return <div className="b-keylabels" role="group" aria-label={label} data-board={board || undefined}>
    <svg className="b-keylabels-wires" viewBox={`0 0 ${frame.width} ${frame.height}`} preserveAspectRatio="none" aria-hidden="true">
      {/* ST-16E E-05: a hairline between the board's rows, so each column stands as one block beside the controller. */}
      {board && [spots.l, spots.r].flatMap(side => side.slice(1).map(spot => <line key={`${spot.side}${spot.y}`} className="b-keylabel-rule" x1={spot.side === 'l' ? spot.inner - spot.width : spot.inner} x2={spot.side === 'l' ? spot.inner : spot.inner + spot.width} y1={spot.y - pitch / 2} y2={spot.y - pitch / 2} />))}
      {shown?.item.anchor && <Pointer from={{ x: shown.spot.inner, y: shown.spot.y, side: shown.spot.side }} anchor={shown.item.anchor} />}
    </svg>
    {all.map(({ item, spot }) => <button key={item.id} type="button" className="b-keylabel" data-side={spot.side} data-key={item.id} data-empty={item.text ? undefined : ''} data-quiet={item.quiet || undefined} data-pointed={item.id === active || undefined}
      style={{ height, top: spot.y - height / 2, ...(board ? { width: spot.width } : { maxWidth: spot.width }), ...(spot.side === 'l' ? { right: frame.width - spot.inner } : { left: spot.inner }) }}
      onFocus={() => setActive(item.id)} onBlur={() => setActive(now => now === item.id && hovered.current !== item.id ? null : now)}
      onPointerEnter={() => { hovered.current = item.id; setActive(item.id) }}
      onPointerLeave={() => { hovered.current = null; setActive(now => now === item.id && document.activeElement?.getAttribute('data-key') !== item.id ? null : now) }}
      onClick={() => onOpen?.(item.id)}>
      {spot.side === 'r' && item.glyph}<span className="b-keylabel-text" title={typeof item.text === 'string' ? item.text : undefined}>{item.text || empty}</span>{item.mark && <span className="b-keylabel-mark">{item.mark}</span>}{spot.side === 'l' && item.glyph}
    </button>)}
  </div>
}
