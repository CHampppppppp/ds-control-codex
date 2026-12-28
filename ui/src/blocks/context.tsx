// TASTE-205 · 情境面板 (design.md §3.6 「选项 + 情境」, §3.11). On the slab, beside a list of option rows: the item the
// focus is on — its diagram, its name, one sentence, its default and its range. The rows carry no sentence (TASTE-204);
// this is where what an item does lives (principle 6: one home per kind of information).
//
// - Which item: the focused element's `data-setting` (every option row has one), looked up in the page's `items`;
//   inside a layer with no item of its own, the item of the row that went in (`data-layer-of`).
//   Focus on anything else keeps the last item: the panel never empties while the page is up, so it does not flash.
// - It changes in place: the same elements, new text and a new drawing; no remount, no fade through empty.
// - Diagrams are a set of small drawings registered by id (`registerDiagram`). UI-0.6.1: an item without one has no drawing
//   (one generic picture stood for the language, the theme and the confirm key alike, and said nothing about any).
// - Placed on the slab: top 96; left = the slab's left edge at its rightmost over the panel's height + 56; right end
//   g + 12 from the stage's right; at most 400 wide; the diagram 168, or 120 when the panel is under 300 wide.
//   Outside a `SlabProvider` it sits in the flow.
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react'
import { useSlabGeometry } from './Slab'
import { edgeAt } from './slabGeometry'
import type { SlabPlace } from './Slab'
import { windowLayout } from '../shell/windowLayout'
import { t } from '../i18n'
import './context.css'

export interface ContextItem {
  /** One sentence: what the item does. From a `….about.hint` key (the dictionary check holds those to one sentence). */
  about: string
  /** The default, as it is read (「1600」, 「开」). */
  default?: ReactNode
  /** The range, as it is read (「1–10000」). */
  range?: ReactNode
  /** A registered diagram's id: only a drawing that shows what this item does. None or unknown: no drawing, the name leads. */
  diagram?: string
  /** The name; default: the row's own name. */
  name?: ReactNode
  /** TASTE-507: what else is worth a glance, as it is read (「4 项」 for a row that goes one layer in). */
  meta?: ReactNode
  /** ST-14: a live drawing in place of the diagram (设置's stick trial: the real push and what the App makes of it). Its
   *  own words go in its own `aria-label`; without it the diagram is drawn as before. */
  figure?: ReactNode
}

type Draw = () => ReactNode
const diagrams = new Map<string, Draw>()

/** Adds a diagram to the set: SVG content in a 168 × 168 box. Classes: `l` thin line, `l3` thick quiet line, `w` filled,
 *  `wl` strong line, `a` filled in 光, `al` line in 光 (context.css colours them for the slab). */
export function registerDiagram(id: string, draw: Draw): void { diagrams.set(id, draw) }
export const hasDiagram = (id: string) => diagrams.has(id)
/** A registered diagram's SVG content (the help layer draws it too); unknown: nothing. */
export const drawDiagram = (id: string): ReactNode => diagrams.get(id)?.() ?? null

// The first set, from the mock (mock-window.html): stick speed, scrolling, inverted scrolling, key repeat, more, the
// stillness guard.
registerDiagram('stick', () => <><circle className="l" cx="84" cy="84" r="62" /><circle className="l" cx="84" cy="84" r="14" strokeDasharray="3 4" /><path className="al" d="M84 84 122 52" /><circle className="w" cx="122" cy="52" r="11" /></>)
registerDiagram('scroll', () => <><path className="l" d="M50 26h68v116H50z" /><path className="l3" d="M64 50h40M64 66h40M64 82h28" /><path className="al" d="M84 100v28m-9-9 9 9 9-9" /></>)
registerDiagram('invert', () => <><path className="wl" d="M62 120V48m-12 12 12-12 12 12" /><path className="al" d="M106 48v72m-12-12 12 12 12-12" /></>)
registerDiagram('repeat', () => <><path className="l" d="M22 84h124" /><path className="w" d="M24 64h10v40H24z" /><g className="a">{[80, 95, 110, 125, 140].map(x => <path key={x} d={`M${x} 70h7v28h-7z`} />)}</g></>)
registerDiagram('more', () => <><path className="l3" d="M44 58h80M44 84h80M44 110h80" /><circle className="w" cx="104" cy="58" r="8" /><circle className="w" cx="64" cy="84" r="8" /><circle className="a" cx="92" cy="110" r="8" /></>)
registerDiagram('guard', () => <><path className="w" d="M52 70c10-4 54-4 64 0 16 3 26 34 22 46-3 8-14 8-18 0l-8-14H56l-8 14c-4 8-15 8-18 0-4-12 6-43 22-46Z" /><path className="al" d="M30 50c-8 10-8 22 0 32M138 50c8 10 8 22 0 32" /><path className="al" opacity=".5" d="M18 42c-12 16-12 34 0 50M150 42c12 16 12 34 0 50" /></>)

/** How many sentences: ends of 。！？!? that have something after them, plus one. */
export const sentences = (text: string) => text.trim().split(/[。！？!?]+/).filter(part => part.trim()).length

interface Shown { key: string; name: ReactNode; item: ContextItem }

const rowName = (row: HTMLElement): string => row.querySelector('.b-opt-name')?.textContent ?? row.querySelector('.b-row-title')?.firstChild?.textContent ?? row.getAttribute('aria-label') ?? ''

/** Follows the focus to the item it is on, among `items`; keeps the last one when the focus leaves them. */
function useFocusedItem(items: Record<string, ContextItem>, first: string | undefined): Shown | null {
  const [shown, setShown] = useState<Shown | null>(null)
  const latest = useRef(items); latest.current = items
  const rowOf = (key: string) => [...document.querySelectorAll<HTMLElement>('[data-setting]')].find(element => element.dataset.setting === key)
  // Before anything is focused: the first item, so the panel is never empty (named once its row is on the page).
  useLayoutEffect(() => {
    if (!first || !latest.current[first]) return
    const row = rowOf(first), item = latest.current[first]
    setShown(before => before ?? { key: first, name: item.name ?? (row ? rowName(row) : ''), item })
  }, [first])
  useEffect(() => {
    const follow = (target: EventTarget | null) => {
      // The nearest row with an item; inside a layer (`LayerRow`) with none, the item of the row that went in.
      let row = target instanceof Element ? target.closest<HTMLElement>('[data-setting]') : null
      while (row && !latest.current[row.dataset.setting!]) row = row.parentElement?.closest<HTMLElement>('[data-setting]') ?? null
      const layer = !row && target instanceof Element ? target.closest<HTMLElement>('[data-layer-of]') : null
      if (layer) row = rowOf(layer.dataset.layerOf!) ?? null
      const key = row?.dataset.setting
      const item = key ? latest.current[key] : undefined
      if (!row || !key || !item) return
      // Rows can share a key (the theme list: every row is `theme.current`): the name follows the row, not only the key.
      const name = item.name ?? rowName(row)
      setShown(before => before?.key === key && before.name === name ? before : { key, name, item })
    }
    const onFocus = (event: FocusEvent) => follow(event.target)
    document.addEventListener('focusin', onFocus)
    follow(document.activeElement)
    return () => document.removeEventListener('focusin', onFocus)
  }, [])
  return shown
}

const TOP = 96, GAP = 56, MAX = 400, NARROW = 300

/** Where the panel goes on the slab, or null to sit in the flow. */
function usePlace(height: number, box: RefObject<HTMLElement | null>): { left: number; width: number; top: number } | null {
  const geometry = useSlabGeometry()
  if (!geometry || !geometry.left.shown) return null
  const { width: W, height: H } = geometry.frame
  const g = Math.min(48, Math.max(24, 0.027 * W))
  const right = W - (g + 12)
  const edge = Math.max(edgeAt(geometry.left, TOP, H), edgeAt(geometry.left, Math.min(H, TOP + height), H))
  const left = edge + GAP
  const width = Math.max(0, Math.min(MAX, right - left))
  // F-09: the geometry is the window's; the panel is placed in the page, which stands centred in a window wider than it.
  // Counted from the layout, not from where it is drawn: a page still sliding in would leave the panel off by the slide.
  let inset = 0
  for (let parent = box.current?.offsetParent; parent instanceof HTMLElement; parent = parent.offsetParent) inset += parent.offsetLeft
  return { left: right - width - inset, width, top: TOP }
}

export function ContextPanel({ items, first }: {
  /** The page's items, by the `setting` of their rows. */
  items: Record<string, ContextItem>
  /** Shown before the focus reaches an item; default: the first key of `items`. */
  first?: string
}) {
  const shown = useFocusedItem(items, first ?? Object.keys(items)[0])
  const box = useRef<HTMLElement>(null)
  const [height, setHeight] = useState(0)
  useLayoutEffect(() => {
    const element = box.current
    if (!element || typeof ResizeObserver === 'undefined') return
    const watch = new ResizeObserver(() => setHeight(element.offsetHeight))
    watch.observe(element)
    return () => watch.disconnect()
  }, [])
  const place = usePlace(height, box)
  // The item as the page has it now (its value or its state may have changed since the focus came to it).
  const item = shown ? items[shown.key] ?? shown.item : undefined
  useEffect(() => {
    if (import.meta.env.DEV && item && sentences(item.about) > 1) console.warn(`情境面板的说明多于一句：${item.about}`)
  }, [item])
  const draw = item?.diagram ? diagrams.get(item.diagram) : undefined
  const meta = [
    item?.default !== undefined ? t('context.default.label', { value: '\u0000' }) : null,
    item?.range !== undefined ? t('context.range.label', { range: '\u0000' }) : null,
  ]
  const art = place && place.width < NARROW ? 120 : 168
  return <aside ref={box} className="b-context" data-surface="slab" aria-label={t('context.label')} aria-live="polite" data-placed={place ? '' : undefined}
    data-diagram={draw ? item!.diagram : undefined}
    style={place ? { left: place.left, top: place.top, width: place.width, ['--b-context-art' as string]: `${art}px` } : undefined}>
    {item?.figure ?? (draw && <svg className="b-context-art" viewBox="0 0 168 168" aria-hidden="true">{draw()}</svg>)}
    <h2 className="b-context-name">{shown?.name}</h2>
    <p className="b-context-about">{item?.about}</p>
    <small className="b-context-meta">
      {meta[0] && <span>{fill(meta[0], item!.default)}</span>}
      {meta[1] && <span>{fill(meta[1], item!.range)}</span>}
      {item?.meta !== undefined && <span>{item.meta}</span>}
    </small>
  </aside>
}

/** The list beside a board: narrower than beside the context panel, so the board has room. */
export const boardListWidth = 380
/** 设置's slab with a board on it: its edge comes in by as much as the list is narrower. */
export const boardListSlab: SlabPlace = (frame, lean) => {
  const { slab, listW } = windowLayout(frame.width, frame.height, lean).settings
  return { ...slab, l: slab.l! - (listW - boardListWidth) }
}
export interface SlabBoardProps {
  /** Draws the board, `size` px square. */
  draw: (size: number) => ReactNode
  /** The line under it while the focus is on the board; on a row of the list it is that row's item. */
  says?: ReactNode
  /** The item shown before anything has the focus. */
  first?: string
}
/** What `SettingsColumn` puts on the slab for `board`: the square as large as the room right of the slab's edge takes, and
 *  under it the words the context panel would have said. */
export function SlabBoard({ items, draw, says, first }: SlabBoardProps & { items: Record<string, ContextItem> }) {
  const geometry = useSlabGeometry(), box = useRef<HTMLDivElement>(null)
  const shown = useFocusedItem(items, first ?? Object.keys(items)[0])
  const [on, setOn] = useState(false), [inset, setInset] = useState(0)
  useEffect(() => {
    const follow = (event: FocusEvent) => setOn(!!box.current?.contains(event.target as Node))
    document.addEventListener('focusin', follow); return () => document.removeEventListener('focusin', follow)
  }, [])
  // As `usePlace`: placed in the window, counted from the page (which may stand centred in it, or still be sliding in).
  useLayoutEffect(() => {
    let sum = 0
    for (let parent = box.current?.offsetParent; parent instanceof HTMLElement; parent = parent.offsetParent) sum += parent.offsetLeft
    setInset(sum)
  })
  const { width: W, height: H } = geometry?.frame ?? { width: 1180, height: 684 }
  const edge = geometry ? edgeAt(geometry.left, BOARD.top + (H - BOARD.top - BOARD.foot) / 2, H) : W / 2, room = W - edge
  const size = Math.round(Math.max(280, Math.min(H - BOARD.top - BOARD.foot, room - 72, 560)))
  const item = shown ? items[shown.key] ?? shown.item : undefined
  return <div ref={box} className="b-board" data-surface="slab" data-small={size < 400 || undefined} style={{ left: edge + (room - size) / 2 - inset + 8, top: BOARD.top, width: size, height: size + BOARD.foot }}>
    {draw(size)}
    <p className="b-board-says" role="status" style={{ top: size + 12 }}>{on && says !== undefined ? says : <>{item?.about}{item?.meta !== undefined && <small>{item.meta}</small>}</>}</p>
  </div>
}
const BOARD = { top: 56, foot: 84 }

/** A dictionary string with a node in place of its one placeholder. */
function fill(text: string, node: ReactNode): ReactNode {
  const [before, after = ''] = text.split('\u0000')
  return <>{before}{node}{after}</>
}
