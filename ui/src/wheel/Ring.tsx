// REFIT · 装备栏的轮, as the approved mock draws it (docs/design-mock.html 「装备栏」): two rings on the slab, one
// round cell a place, the chosen cell in 光 with an arc of 光 on the outer ring, and in the middle what the chosen cell is.
// The floating wheel a player opens in play is `Droplets` (TASTE-801); this is the page's picture of it, where each cell is
// a stop of the controller. Proportions are the mock's, of a wheel 500 across.
import { Plus } from 'lucide-react'
import { useRef, useState, type PointerEvent, type ReactNode } from 'react'
import { slotAngleIn, slotPosition, type WheelSlot } from '../core/wheel'
import type { DropletCell } from './Droplets'
import { SymbolGlyph } from './symbol'

/** Shares of the wheel's width: the outer and inner rings' radii, the radius the cells stand at. */
export const ringShape = { outer: 236 / 500, inner: 112 / 500, cells: 175 / 500, arc: 29.6 } as const

export function WheelRing({ size, cell, left, top, slots, places, cells, chosen, labelOf, onChoose, onOpen, hub, sub, onBack, backLabel, onMove }: {
  /** The wheel's width and height, and a cell's, in px (shell/windowLayout.ts `wheel.D`, `wheel.slot`). */
  size: number; cell: number
  /** Where the wheel stands in its figure (the window layout's `wheel.left`, `wheel.top`, taken into the figure's box). */
  left: number; top: number
  slots: number; places: readonly WheelSlot[]
  cells: Partial<Record<WheelSlot, DropletCell>>
  chosen: WheelSlot | null
  labelOf: (slot: WheelSlot) => string
  /** The focus came to a cell. */
  onChoose: (slot: WheelSlot) => void
  /** Enter or a click on a cell: edit it. */
  onOpen: (slot: WheelSlot) => void
  /** The middle: a name and one line under it. */
  hub: ReactNode; sub?: ReactNode
  /** Inside a folder: the middle goes one level up. */
  onBack?: () => void; backLabel?: string
  /** A filled cell can be dragged onto another place (the two change places when it is taken). */
  onMove?: (from: WheelSlot, to: WheelSlot) => void
}) {
  const half = size / 2, turn = chosen ? -slotAngleIn(chosen, slots) - ringShape.arc / 2 : 0
  const box = useRef<HTMLDivElement>(null), start = useRef<{ slot: WheelSlot; x: number; y: number } | null>(null), dragged = useRef(false)
  const [drag, setDrag] = useState<{ slot: WheelSlot; x: number; y: number; over: WheelSlot | null } | null>(null)
  const down = (slot: WheelSlot) => (event: PointerEvent<HTMLElement>) => {
    dragged.current = false
    if (!onMove || !cells[slot]) return
    start.current = { slot, x: event.clientX, y: event.clientY }; event.currentTarget.setPointerCapture(event.pointerId)
  }
  const move = (event: PointerEvent<HTMLElement>) => {
    const from = start.current
    if (!from || !box.current || (!dragged.current && Math.hypot(event.clientX - from.x, event.clientY - from.y) < 6)) return
    dragged.current = true
    const at = box.current.getBoundingClientRect(), x = event.clientX - at.left - half, y = event.clientY - at.top - half
    const near = places.find(place => { const p = slotPosition(place, ringShape.cells * size, slots); return Math.hypot(p.x - x, p.y - y) < cell * .8 }) ?? null
    setDrag({ slot: from.slot, x, y, over: near === from.slot ? null : near })
  }
  const up = () => { if (drag?.over) onMove?.(drag.slot, drag.over); start.current = null; setDrag(null) }
  const around = 2 * Math.PI * ringShape.outer * size
  return <div ref={box} className="wheel-ring" data-dragging={drag ? '' : undefined} style={{ left, top, width: size, height: size, ['--cell' as string]: `${cell}px` }}>
    <svg viewBox={`${-half} ${-half} ${size} ${size}`} aria-hidden="true">
      <circle className="wheel-ring-line" r={ringShape.outer * size} />
      <circle className="wheel-ring-line" r={ringShape.inner * size} />
      {chosen && !drag && <circle className="wheel-ring-arc" r={ringShape.outer * size} strokeDasharray={`${around * ringShape.arc / 360} ${around}`} style={{ transform: `rotate(${turn}deg)` }} />}
    </svg>
    {places.map(slot => {
      const lifted = drag?.slot === slot, at = lifted ? drag : slotPosition(slot, ringShape.cells * size, slots), held = cells[slot]
      return <button key={slot} type="button" className="wheel-slot" data-pad-round="" data-slot={slot} data-empty={held ? undefined : ''} data-movable={onMove && held ? '' : undefined} data-lifted={lifted ? '' : undefined} data-over={drag?.over === slot ? '' : undefined}
        onPointerDown={down(slot)} onPointerMove={move} onPointerUp={up} onPointerCancel={() => { start.current = null; setDrag(null) }}
        aria-pressed={chosen === slot} aria-label={labelOf(slot)}
        style={{ left: half + at.x, top: half + at.y, opacity: held?.off && chosen !== slot ? .5 : undefined }} onFocus={() => onChoose(slot)} onClick={() => { if (dragged.current) { dragged.current = false; return } onOpen(slot) }}>
        {held?.image ? <img src={held.image} alt="" /> : held?.symbol ? <SymbolGlyph name={held.symbol} size={Math.round(cell * 0.46)} /> : <Plus size={Math.round(cell * 0.36)} aria-hidden="true" />}
      </button>
    })}
    {onBack
      ? <button type="button" className="wheel-hub" aria-label={backLabel} title={backLabel} onClick={onBack}><b>{hub}</b>{sub && <span>{sub}</span>}</button>
      : <div className="wheel-hub"><b>{hub}</b>{sub && <span>{sub}</span>}</div>}
  </div>
}
