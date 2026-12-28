// R3-07 · 样张 (design.md §3.13 D 「样张的标准」), redrawn by TB-02 (§3.14 第 4、5、7、9 条; mock-theme-2.html) and by
// ST-03 (STAGE design.md §3.2, approved-theme.png): the 扇盘总览, the first of the four scenes of 工坊 › 主题. The three
// others (键位、提醒、设置) are in themeScenes.tsx; the four together hold the colour pair table and every derived colour
// (TASTE §3.18 放宽「固定样章形态」; themeSample.test.tsx checks the union).
//
// A picture: nothing in it acts. Its words only say what each thing is. Three things are drawn the sample's own way
// (§3.14.7), not with the app's wheel, curve editor or button styles: the wheel is a ring of six wedges, the curve is drawn
// straight (on the paper here, on the slab in 设置), the buttons have a hard offset shadow. Nothing outside the sample
// changes for them. Not exported from blocks/index.ts: it imports the theme scope, which imports the blocks.
import { useLayoutEffect, useRef } from 'react'
import { Dices, Headphones, Moon, Sun, Timer, Zap, type LucideIcon } from 'lucide-react'
import { t } from '../i18n'
import { Slab, useSlab, useSlabGeometry, type SlabPlace } from './Slab'
import { edgeAt } from './slabGeometry'
import { clearLine, edgeGutter } from './edgeRoom'
import { SwitchRow, AmountRow } from './rows'
import { OptionGroup } from './options'
import { markFocus } from './slice'
import './themeSample.css'

/** The size a scene is laid out at in the showcase (工坊 › 主题 lays it out at its own box, never smaller than this). */
export const sceneSize = { width: 860, height: 500 } as const

/** The wheel, the overview's protagonist: the slab's edge turns about its middle. Drawn in a 264 box. */
const WHEEL = { left: 48, top: 0, size: 264 } as const
/** Six cells, clockwise from the top; concrete line icons, no words (approved-theme.png). */
const cells: readonly LucideIcon[] = [Headphones, Sun, Dices, Timer, Moon, Zap]
const CHOSEN = 0
/** The wedges: outer and inner radius, half the gap between two (the gap's sides are parallel), how far the chosen one stands out. */
const FAN = { outer: 128, inner: 60, gap: 4, push: 10, icon: 96 } as const
/** The title's row in the column (its top from the page's top): where the pointer line ends. */
const TITLE = { top: 24, height: 72 }
/** The value the 力度 row and the curve's flag say. */
const AMOUNT = 72

export const none = () => undefined

/** A point at `radius` and `degrees` (0 is right, clockwise) about the wheel's own middle. */
const polar = (radius: number, degrees: number) => {
  const a = degrees * Math.PI / 180
  return { x: WHEEL.size / 2 + Math.cos(a) * radius, y: WHEEL.size / 2 + Math.sin(a) * radius }
}
const middleOf = (n: number) => n * 60 - 90
type Point = { x: number; y: number }
/**
 * One wedge's four corners (TB-05, §3.14.10): its two sides are the slot's — each keeps `gap` from the line between two
 * cells, so the gap is as wide inside as outside — and `push` slides it out of the ring along its middle line, like a
 * drawer in its slot: the sides stay where they are (the same angle, the same gap), the two arcs move out by `push`.
 * Returned as `[outer start, outer end, inner end, inner start]` and the middle of the arcs (where the push went).
 */
export function wedgeCorners(n: number, push = 0, grow = 0) {
  const mid = middleOf(n) * Math.PI / 180, c = { x: WHEEL.size / 2, y: WHEEL.size / 2 }
  const shift = { x: Math.cos(mid) * push, y: Math.sin(mid) * push }
  /** Where the side at the slot's `edge` (degrees), `gap` inside it towards the middle, meets the arc of radius `r` about the pushed middle. */
  const meet = (edge: number, r: number): Point => {
    const a = edge * Math.PI / 180, d = { x: Math.cos(a), y: Math.sin(a) }
    const towards = Math.sign(middleOf(n) - edge), normal = { x: -d.y * towards, y: d.x * towards }
    const gap = FAN.gap - grow, w = { x: normal.x * gap - shift.x, y: normal.y * gap - shift.y }
    const dw = d.x * w.x + d.y * w.y, t = -dw + Math.sqrt(dw * dw - (w.x * w.x + w.y * w.y) + r * r)
    return { x: c.x + d.x * t + normal.x * gap, y: c.y + d.y * t + normal.y * gap }
  }
  const from = middleOf(n) - 30, to = middleOf(n) + 30, R = FAN.outer + grow, r = FAN.inner - grow
  return { corners: [meet(from, R), meet(to, R), meet(to, r), meet(from, r)] as const, shift }
}
/** One wedge as a path (its corners joined by the two arcs about the pushed middle). `grow`: the same wedge `grow` bigger on
 *  every side (its sides closer to the lines between cells, its arcs further out and in): the focus ring around it (TB-06). */
function wedge(n: number, push = 0, grow = 0) {
  const { corners: [a, b, e, f] } = wedgeCorners(n, push, grow), q = (p: Point) => `${p.x.toFixed(1)} ${p.y.toFixed(1)}`
  const R = FAN.outer + grow, r = FAN.inner - grow
  return `M${q(a)}A${R} ${R} 0 0 1 ${q(b)}L${q(e)}A${r} ${r} 0 0 0 ${q(f)}Z`
}

/** TB-06: the chosen wedge `grow` bigger on every side, in the wheel's own 264 box: 工坊 › 主题 rings it along its shape. */
export const chosenWedgeRing = (grow: number) => ({ d: wedge(CHOSEN, FAN.push, grow), size: WHEEL.size })

/** The wheel as a fan: six wedges, the chosen one 光 and pushed out with an outline and a shadow; the hub shows its icon. */
function Fan({ top, left, scale }: { top: number; left: number; scale: number }) {
  const Hub = cells[CHOSEN]
  return <div className="b-sample-fan" style={{ left, top, transformOrigin: '0 0', transform: `scale(${scale})`, width: WHEEL.size, height: WHEEL.size }} aria-hidden="true">
    <svg viewBox={`0 0 ${WHEEL.size} ${WHEEL.size}`}>
      {cells.map((_, n) => n === CHOSEN
        ? <g key={n} className="b-sample-fan-chosen"><path className="b-sample-fan-shade" d={wedge(n, FAN.push)} /><path className="b-sample-fan-on" d={wedge(n, FAN.push)} /></g>
        : <path key={n} className="b-sample-fan-off" d={wedge(n)} />)}
    </svg>
    {cells.map((Icon, n) => {
      // The icon moves with its wedge: the same shift, not a place of its own.
      const { shift } = wedgeCorners(n, n === CHOSEN ? FAN.push : 0), slot = polar(FAN.icon, middleOf(n)), at = { x: slot.x + shift.x, y: slot.y + shift.y }
      return <span key={n} className="b-sample-fan-icon" data-on={n === CHOSEN || undefined} style={{ left: at.x, top: at.y }}><Icon /></span>
    })}
    <span className="b-sample-fan-hub"><Hub /></span>
  </div>
}

/**
 * The curve drawn straight (§3.14.7): a soft area under it, a base line with ticks, and a 光 flag with the value on its point.
 * `on`: what it stands on — the slab (设置's response curve: 片 on 板) or the paper (the overview's, approved-theme.png).
 */
export function Curve({ on, box, value }: { on: 'slab' | 'paper'; box: { left: number; top: number; width: number; height: number }; value: number }) {
  const line = 'M0 100C90 98 110 20 220 8', point = { x: 128, y: 46 }
  return <svg className="b-sample-curve" data-on={on} viewBox="0 0 220 108" preserveAspectRatio="none" style={box} aria-hidden="true">
    {on === 'paper' && <path className="b-sample-curve-grid" d="M0 27H220M0 54H220M0 81H220M55 0V108M110 0V108M165 0V108" />}
    <path className="b-sample-curve-area" d={`${line}V108H0Z`} />
    <path className="b-sample-curve-base" d="M0 108h220M0 108v-6M55 108v-6M110 108v-6M165 108v-6M220 108v-6" />
    <path className="b-sample-curve-drop" d={`M${point.x} ${point.y}V108`} />
    <path className="b-sample-curve-line" d={line} />
    <g className="b-sample-flag" transform={on === 'paper'
      ? `translate(${point.x} ${point.y}) scale(${220 / box.width} ${108 / box.height}) translate(${-point.x} ${-point.y})`
      : undefined}>
      {on === 'slab' && <>
        <path d={`M${point.x} ${point.y}V10h44l-6 11 6 11h-44`} />
        <text x={point.x + 8} y="27">{value}</text>
      </>}
      <circle cx={point.x} cy={point.y} r="7" />
    </g>
  </svg>
}

/** Where a scene's column of rows starts: straight, clear of the slab's right edge over its whole height (SHAPE-02). */
export function useColumn(size: { width: number; height: number }) {
  const edge = useSlabGeometry()?.right
  const at = (y: number) => edge ? edgeAt(edge, y, size.height) : size.width / 2
  return { at, column: clearLine(at, 0, size.height, 'after', edgeGutter) }
}

/** One row marked the way the controller marks the focus (a slice of 光 behind it): the `index`th `.b-opt` in `rows`. */
export function useMarkedRow(rows: React.RefObject<HTMLElement | null>, index: number) {
  useLayoutEffect(() => {
    const row = rows.current?.querySelectorAll<HTMLElement>('.b-opt')[index]
    return row ? markFocus(row) : undefined
  }, [rows, index])
}

/** The slab's place in the overview: its right edge turns about the wheel's middle. */
const overviewSlab: SlabPlace = frame => ({ l: null, r: frame.width / 2, at: (frame.height - WHEEL.size) / 2 + WHEEL.size / 2 })

/**
 * 样章 · 扇盘总览 (approved-theme.png): on the slab the fan, its chosen wedge pointing at the column's title; on the paper the
 * title with its small line (what the part looked at wears, §3.14.10), a lit switch, an amount and the curve with its flag.
 * `size`: the scene's own size; `looking`: the colour's name of the part looked at, said in the title's small line.
 */
export function OverviewScene({ size = sceneSize, looking }: { size?: { width: number; height: number }; looking?: string | null }) {
  useSlab(overviewSlab)
  const rows = useRef<HTMLDivElement>(null)
  const { at, column: safeLeft } = useColumn(size)
  const column = Math.max(safeLeft, size.width * 0.59)
  const center = at(size.height / 2) / 2
  const scale = Math.min(size.height * 0.82, center * 1.48) / WHEEL.size
  const fanTop = (size.height - WHEEL.size * scale) / 2 + 4
  const fanLeft = center - WHEEL.size * scale / 2
  const inset = Math.max(TITLE.top, (size.height - 364) / 2)
  // The pointer: from the chosen wedge to the title, in 指向线 colour on the slab and 字 colour past its edge.
  const icon = polar(FAN.icon + FAN.push, middleOf(CHOSEN))
  const from = { x: fanLeft + scale * icon.x, y: fanTop + scale * icon.y }
  const end = { x: column - 14, y: inset + TITLE.height / 2 - 10 }
  const run = Math.hypot(end.x - from.x, end.y - from.y) || 1
  const start = { x: from.x + (end.x - from.x) / run * 30, y: from.y + (end.y - from.y) / run * 30 }
  const off = (p: Point) => p.x - at(p.y)
  const share = Math.min(1, Math.max(0, off(start) / (off(start) - off(end))))
  const cross = { x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share }
  const width = size.width - column - 24
  return <div className="b-sample-page" data-scene="overview">
    <div className="b-sample-slab" aria-hidden="true"><Slab /></div>
    <div className="b-sample-on-slab" data-surface="slab"><Fan top={fanTop} left={fanLeft} scale={scale} /></div>
    <svg className="b-sample-wire" viewBox={`0 0 ${size.width} ${size.height}`} aria-hidden="true">
      <line className="b-sample-wire-in" x1={start.x} y1={start.y} x2={cross.x} y2={cross.y} />
      <line className="b-sample-wire-out" x1={cross.x} y1={cross.y} x2={end.x} y2={end.y} />
      <circle className="b-sample-wire-dot" cx={end.x} cy={end.y} r="5" />
    </svg>
    <div className="b-sample-column" style={{ left: column, top: inset }}>
      <SceneTitle title={t('theme.sample.overview.title')} looking={looking} />
      <div ref={rows} className="b-sample-rows">
        <OptionGroup>
          <SwitchRow title={t('theme.sample.overview.switch.label')} checked onChange={none} />
          <AmountRow title={t('theme.sample.overview.amount.label')} value={AMOUNT} min={0} max={100} unit="%" onCommit={none} />
        </OptionGroup>
      </div>
      <Curve on="paper" value={AMOUNT} box={{ left: 0, top: 0, width: Math.max(160, width), height: Math.min(120, Math.max(72, size.height - 260)) }} />
    </div>
  </div>
}

/** A scene's title and its small line: the usage sentence, or (TB-05) which colour the part looked at wears. */
export function SceneTitle({ title, looking }: { title: string; looking?: string | null }) {
  return <div className="b-sample-title"><h3>{title}</h3><p>{looking ? t('theme.sample.hint.looking', { name: looking }) : t('theme.sample.hint')}</p></div>
}
