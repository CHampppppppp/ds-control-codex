import { StrictMode, useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { say } from '../core/panelChannel'
import type { WheelSlot } from '../core/wheel'
import type { WheelLook } from '../contracts/wheel'
import { Droplets, type DropletCell } from './Droplets'
import { receiveNativeTheme } from '../theme'
import '../pad/theme.css'   // TASTE-801: the scale and theme variables the droplets read (no preflight: the page stays transparent)

/** What the app pushes on every wheel event (TSK-WHEEL; CFG-WHEEL adds the wheel's places, confirm mode and look). */
export interface OverlayState {
  open: boolean
  cells: Partial<Record<WheelSlot, DropletCell & { folder?: boolean }>>
  center: DropletCell | null
  selected: WheelSlot | null
  level: string
  fired: number
  slots?: number
  confirm?: 'release' | 'click'
  look?: Partial<WheelLook>
  /** The pictures (data URLs) not told since the wheel opened; a cell's `image` is the name of one. */
  pictures?: Record<string, string>
}
const closed: OverlayState = { open: false, cells: {}, center: null, selected: null, level: '', fired: 0 }
/** The panel's size (`WheelOverlay.size`): room for the largest look (×1.4) and the names around it. */
export const overlaySize = 520

declare global { interface Window { __dsWheel?: { update(state: OverlayState): boolean } } }

/** The floating wheel: a transparent page in a panel at the cursor; the app drives it, nothing here is clickable. */
function Overlay() {
  const [state, setState] = useState(closed)
  const seen = useRef<{ open: boolean; pictures: Record<string, string> }>({ open: false, pictures: {} })
  useEffect(() => {
    window.__dsWheel = { update: next => {
      const { open, pictures } = seen.current
      seen.current = { open: next.open, pictures: { ...(next.open && !open ? {} : pictures), ...next.pictures } }
      const drawn = <C extends DropletCell>(cell: C): C => ({ ...cell, image: cell.image && seen.current.pictures[cell.image] })
      setState({ ...next, center: next.center && drawn(next.center), cells: Object.fromEntries(Object.entries(next.cells).map(([slot, cell]) => [slot, drawn(cell)])) })
      return true
    } }
    say({ type: 'ready' })
    return () => { delete window.__dsWheel }
  }, [])
  return <Droplets cells={state.cells} center={state.center} stick={{ x: 0, y: 0 }} selected={state.selected}
    open={state.open} fired={state.fired} level={state.level} size={overlaySize} slots={state.slots ?? 6} look={state.look ?? {}} />
}

// TASTE-103: the theme native code hands over goes on this page's root.
receiveNativeTheme()
createRoot(document.getElementById('root')!).render(<StrictMode><Overlay /></StrictMode>)
