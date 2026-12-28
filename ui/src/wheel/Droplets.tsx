import { useEffect, useId, useRef, useState, type CSSProperties } from 'react'
import { allWheelSlots, slotLayout, slotPosition, type WheelSlot } from '../core/wheel'
import type { WheelLook } from '../contracts/wheel'
import { SymbolGlyph } from './symbol'
import './droplets.css'

/** One droplet's content: a symbol (TB-04, a name in symbols.json) or, instead, `image` (CFG-WHEEL: a URL, e.g. the data URL
 *  of an `assets/wheel/` picture). */
export interface DropletCell { symbol?: string; name: string; image?: string; off?: boolean }

export interface DropletsProps {
  /** What sits in each place; a missing place is drawn as a faint little droplet. */
  cells: Partial<Record<WheelSlot, DropletCell>>
  /** Shown in the centre droplet (inside a folder: the folder). */
  center?: DropletCell | null
  /** The right stick, -1…1, `y` up. */
  stick: { x: number; y: number }
  selected: WheelSlot | null
  open: boolean
  /** Changes when the picked droplet is run: it gives a little hop before the wheel closes. */
  fired?: number
  /** Changes when a folder is entered or left: the ring sinks into the centre and the new one wells out. */
  level?: string
  /** Width and height in CSS pixels. */
  size?: number
  /** CFG-WHEEL: how many places (4, 6 as shipped, 8). */
  slots?: number
  /** CFG-WHEEL: colour, opacity, size, border and labels; absent parts as shipped. */
  look?: Partial<WheelLook>
}

/** A damped spring: a little overshoot, then it settles. */
interface Spring { value: number; velocity: number }
const spring = (value = 0): Spring => ({ value, velocity: 0 })
function step(s: Spring, target: number, dt: number, stiffness: number, damping: number) {
  s.velocity += (stiffness * (target - s.value) - damping * s.velocity) * dt
  s.value += s.velocity * dt
}

interface Body { x: Spring; y: Spring; r: Spring }
const body = (): Body => ({ x: spring(), y: spring(), r: spring() })

const ring = 92, cellRadius = 25, pickedRadius = 30, emptyRadius = 9, centerRadius = 19

const reducedMotion = () => typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches

/** TSK-WHEEL: the skill wheel as flat round droplets — an image, not a simulation. They well out of the cursor with a
 * little spring and rest as still circles; the picked one just grows a little. Flat colour, a hairline edge, no shadow. */
export function Droplets({ cells, center, stick, selected, open, fired = 0, level = '', size = 300, slots = 6, look = {} }: DropletsProps) {
  const places = slotLayout(slots), scale = look.size ?? 1, border = look.border ?? 1, labels = look.labels ?? 'selected'
  const id = useId().replace(/:/g, '')
  const props = useRef({ cells, center, stick, selected, open, slots, scale })
  props.current = { cells, center, stick, selected, open, slots, scale }
  const bodies = useRef({ center: body(), ring: Object.fromEntries(allWheelSlots.map(slot => [slot, body()])) as Record<WheelSlot, Body> })
  // While a folder swaps in, the ring sinks into the centre first; the cells shown change halfway.
  const [shown, setShown] = useState({ cells, center })
  const sinking = useRef(0)
  const lastLevel = useRef(level)
  const [, setFrame] = useState(0)

  useEffect(() => {
    if (level === lastLevel.current) { if (!sinking.current) setShown({ cells, center }); return }
    lastLevel.current = level
    sinking.current = performance.now() + 140
  }, [level, cells, center])

  useEffect(() => {
    if (!fired) return
    const picked = props.current.selected
    if (picked) bodies.current.ring[picked].r.velocity += 260
  }, [fired])

  useEffect(() => {
    let frame = 0, last = performance.now()
    const calm = reducedMotion()
    const tick = (now: number) => {
      const dt = Math.min(0.05, (now - last) / 1000); last = now
      const { selected, open, slots, scale } = props.current, shownPlaces = new Set(slotLayout(slots))
      if (sinking.current && now >= sinking.current) { sinking.current = 0; setShown({ cells: props.current.cells, center: props.current.center }) }
      const sink = sinking.current !== 0
      const { center: c, ring: rings } = bodies.current
      const k = calm ? 400 : 230, damping = calm ? 40 : 19
      // Sub-steps keep the springs steady at any frame rate.
      for (let i = 0; i < 4; i++) {
        const h = dt / 4
        step(c.r, open ? centerRadius * scale : 0, h, k, damping)
        for (const slot of allWheelSlots) {
          const b = rings[slot], filled = Boolean(props.current.cells[slot]), picked = slot === selected && filled
          const here = open && !sink && shownPlaces.has(slot)
          const home = slotPosition(slot, here ? ring * scale : 0, slots)
          step(b.x, home.x, h, k * (filled ? 1 : 0.8), damping)
          step(b.y, home.y, h, k * (filled ? 1 : 0.8), damping)
          step(b.r, here ? (picked ? pickedRadius : filled ? cellRadius : emptyRadius) * scale : 0, h, k, damping)
        }
      }
      setFrame(f => f + 1)
      frame = requestAnimationFrame(tick)
    }
    frame = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(frame)
  }, [])

  const half = size / 2
  const { center: c, ring: rings } = bodies.current
  const circle = (b: Body) => ({ cx: half + b.x.value, cy: half + b.y.value, r: Math.max(0, b.r.value) })
  const label = selected ? shown.cells[selected] : null
  const labelBody = selected ? rings[selected] : null

  const glyph = (cell: DropletCell, b: Body, key?: string) => cell.image
    ? <image key={key} href={cell.image} x={half + b.x.value - b.r.value * 0.62} y={half + b.y.value - b.r.value * 0.62} width={b.r.value * 1.24} height={b.r.value * 1.24} preserveAspectRatio="xMidYMid meet" />
    : cell.symbol ? <SymbolGlyph key={key} name={cell.symbol} x={half + b.x.value - b.r.value * 0.5} y={half + b.y.value - b.r.value * 0.5}
      width={b.r.value} height={b.r.value} opacity={cell.off ? 0.5 : undefined} data-picked={key !== undefined && key === selected && !cell.off ? '' : undefined} /> : null
  const style = { ...(look.color ? { '--droplet': look.color } : {}), ...(look.opacity !== undefined && look.opacity !== 1 ? { opacity: look.opacity } : {}) } as CSSProperties

  return <svg className="droplets" width={size} height={size} viewBox={`0 0 ${size} ${size}`} aria-hidden="true" style={style}>
    <defs>
      {/* Blur, then sharpen the alpha again: droplets melt together only while they well out of the centre. */}
      <filter id={`goo-${id}`} x="-20%" y="-20%" width="140%" height="140%">
        <feGaussianBlur in="SourceGraphic" stdDeviation="7" result="blur" />
        <feColorMatrix in="blur" mode="matrix" values="1 0 0 0 0  0 1 0 0 0  0 0 1 0 0  0 0 0 22 -9" result="goo" />
        {/* Flat: no shadow, no gradient; a hairline grey edge keeps the near-white droplets apart from a white window. */}
        <feMorphology in="goo" operator="dilate" radius={Math.max(border, 0.01)} result="wide" />
        <feFlood floodColor="#000" floodOpacity={border > 0 ? 0.16 : 0} />
        <feComposite in2="wide" operator="in" result="edge" />
        <feMerge><feMergeNode in="edge" /><feMergeNode in="goo" /></feMerge>
      </filter>
    </defs>
    <g className="droplet-fill" filter={`url(#goo-${id})`}>
      <circle {...circle(c)} />
      {places.filter(slot => shown.cells[slot] && !shown.cells[slot]!.off).map(slot => <circle key={slot} {...circle(rings[slot])} />)}
    </g>
    {/* TB-04: the picked droplet is 光 (as on the page's ring), drawn crisp over the melt; its symbol takes 光's text colour. */}
    <g className="droplet-picked">
      {selected && shown.cells[selected] && !shown.cells[selected]!.off && rings[selected].r.value > 6 && <circle {...circle(rings[selected])} />}
    </g>
    {/* Empty places stay outside the melt (its alpha threshold would erase anything faint). */}
    <g className="droplet-empty">
      {places.filter(slot => !shown.cells[slot] || shown.cells[slot]!.off).map(slot => <circle key={slot} {...circle(rings[slot])} />)}
    </g>
    <g className="droplet-glyph">
      {shown.center && c.r.value > 6 && glyph(shown.center, c)}
      {places.map(slot => {
        const cell = shown.cells[slot], b = rings[slot]
        return cell && b.r.value > 6 && glyph(cell, b, slot)
      })}
    </g>
    {labels === 'always' && places.map(slot => {
      // Every name, small, under its droplet (the picked one's opens on the outside as usual).
      const cell = shown.cells[slot], b = rings[slot]
      return cell && slot !== selected && b.r.value > 12 && <foreignObject key={`name-${slot}`} x={half + b.x.value - 60} y={half + b.y.value + b.r.value + 1} width={120} height={22}>
        <div className="droplet-label small"><span>{cell.name}</span></div>
      </foreignObject>
    })}
    {labels !== 'none' && label && labelBody && selected && labelBody.r.value > 20 && (() => {
      // The full name opens on the outer side of the droplet, away from the centre, so it never covers another one.
      const out = slotPosition(selected, 1, slots), gap = labelBody.r.value + 8
      const x = half + labelBody.x.value + out.x * gap + (Math.abs(out.x) > 0.1 ? Math.sign(out.x) * 90 : 0)
      const y = half + labelBody.y.value + out.y * gap + (Math.abs(out.x) > 0.1 ? 0 : Math.sign(out.y) * 15)
      return <foreignObject key={selected} x={x - 90} y={y - 15} width={180} height={30}>
        <div className={`droplet-label ${out.x > 0.1 ? 'start' : out.x < -0.1 ? 'end' : ''}`} data-picked={label.off ? undefined : ''}><span>{label.name}</span></div>
      </foreignObject>
    })()}
    {labels !== 'none' && shown.center && !selected && c.r.value > 12 && <foreignObject x={half - 90} y={half + c.r.value + 4} width={180} height={30}>
      <div className="droplet-label quiet"><span>{shown.center.name}</span></div>
    </foreignObject>}
  </svg>
}
