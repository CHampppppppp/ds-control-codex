// ST-14 · 设置 › 光标与按键 › 试推光标摇杆 (STAGE §4.7): push the cursor stick and see what the App makes of it, with the
// real dead zone, outer ring, axis drop and curve (`stickShape.ts` = `Desktop.shaped`, held to the same cases as Swift).
//
// - With a controller: while the layer is open the page has the sticks (`labCapture`, the Lab's claim: the App sends no
//   stick steps or scroll, and the window in front moves no pointer), so a push never walks the page. The push is the
//   App's own live input (`liveInput`). Leaving the layer, the window or the controller gives the sticks back; a stick
//   still pushed is given back only once it has come home, so it cannot turn into a step.
// - Without one: marked 模拟; the mouse pushes the drawing like a stick, and lets go to the centre.
// The rows next to it are the page's own parameter rows: same steps, cross-checks, undo and moment of applying.
import { useEffect, useRef, useSyncExternalStore, type PointerEvent as ReactPointerEvent } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { LabCommands } from '../contracts/lab'
import { useBridge } from '../workshop/bridge'
import { usePadCue } from '../pad/PadLayer'
import { t } from '../i18n'
import { cursorStickSide, rings, shapeOf, shaped, type StickPoint } from './stickShape'

/** Back within this, a stick is home (the App's `stickRecentre`, WebLayer.swift): only then are the sticks given back. */
export const recentre = 0.35
/** How often the claim is renewed: the App lets it go after 1.5 s without a read (`Lab.idleTimeout`). */
const renewEvery = 250
/** The longest a pushed stick keeps the claim after the layer closed. */
const holdAtMost = 3000

export type TrialSource = 'pad' | 'mouse'
interface TrialState { open: boolean; source: TrialSource; push: StickPoint }
let state: TrialState = { open: false, source: 'mouse', push: { x: 0, y: 0 } }
const listeners = new Set<() => void>()
const publish = (next: Partial<TrialState>) => { state = { ...state, ...next }; for (const listener of listeners) listener() }
const subscribe = (listener: () => void) => { listeners.add(listener); return () => { listeners.delete(listener) } }
/** The trial as the drawing reads it. */
export const useTrial = () => useSyncExternalStore(subscribe, () => state)
/** Whether the trial layer is open (the page attaches the drawing to its rows only then). */
export const useTrialOpen = () => useSyncExternalStore(subscribe, () => state.open)
/** Tests: back to closed and centred. */
export const resetTrial = () => publish({ open: false, source: 'mouse', push: { x: 0, y: 0 } })

const centre = { x: 0, y: 0 }
const at = (values: Partial<Record<string, number>>, side: 'left' | 'right'): StickPoint => ({
  x: (values[`${side}StickRight`] ?? 0) - (values[`${side}StickLeft`] ?? 0),
  y: (values[`${side}StickUp`] ?? 0) - (values[`${side}StickDown`] ?? 0),
})
/** A real controller the App reads (not one handed to the other Mac). */
export const hasController = (model: DSControlModel) => model.snapshot?.connection.state === 'connected' && model.snapshot.connection.transport !== 'remote'

/**
 * Mounted while the trial layer is open: claims the sticks and follows the cursor stick; plays `detent` when the push
 * leaves the dead zone and `edge` when it reaches full speed (both sides of the pan, like the scroll's edge).
 */
export function useStickTrial(model: DSControlModel) {
  const client = useBridge(), cue = usePadCue()
  const device = hasController(model) && model.active
  const parameters = model.draft?.parameters ?? {}
  const live = useRef({ parameters, cue, device }); live.current = { parameters, cue, device }
  useEffect(() => {
    publish({ open: true })
    return () => publish({ open: false, push: centre })
  }, [])
  // Feedback from the push, whoever makes it (the controller or the mouse).
  useEffect(() => {
    let was: 'still' | 'moving' | 'full' = 'still'
    return subscribe(() => {
      if (!state.open) { was = 'still'; return }
      const out = shaped(state.push.x, state.push.y, shapeOf(live.current.parameters, 'cursor')), length = Math.hypot(out.x, out.y)
      const now = length === 0 ? 'still' : length >= 0.999 ? 'full' : 'moving'
      if (now === was) return
      const pan = Math.max(-1, Math.min(1, state.push.x))
      if (now === 'full') live.current.cue('edge', pan)
      else if (was === 'still') live.current.cue('detent', pan)
      was = now
    })
  }, [])
  useEffect(() => {
    publish({ source: device ? 'pad' : 'mouse', push: centre })
    if (!device) return
    const request = <K extends keyof LabCommands>(type: K, payload: LabCommands[K]['payload']) => client.request<LabCommands[K]['result']>(type, payload)
    let open = true, gone = false, letGo = 0
    const side = () => cursorStickSide(live.current.parameters)
    const follow = () => {
      const stick = side()
      publish({ push: open && stick ? at(model.activeValuesRef.current ?? {}, stick) : centre })
    }
    const pushed = () => {
      const values = model.activeValuesRef.current ?? {}
      return Math.max(Math.hypot(at(values, 'left').x, at(values, 'left').y), Math.hypot(at(values, 'right').x, at(values, 'right').y)) > recentre
    }
    const release = () => { if (gone) return; gone = true; clearInterval(timer); unfollow(); void request('labCapture', { on: false }).catch(() => undefined) }
    const claim = () => void request('labCapture', { on: true, effect: 'off' }).catch(() => undefined)
    claim()
    const unfollow = model.subscribeActiveValues(() => { follow(); if (!open && !pushed()) release() })
    const timer = setInterval(() => {
      if (!open && (!pushed() || performance.now() - letGo > holdAtMost)) { release(); return }
      void request('labRead', {}).then(result => { if (!gone && !result.capturing) claim() }).catch(() => undefined)
    }, renewEvery)
    follow()
    return () => {
      open = false; letGo = performance.now()
      publish({ push: centre })
      // The controller went or the window left: at once. The layer closed (still connected): once the stick is home.
      if (!live.current.device || !pushed()) release()
    }
  }, [device, client, model.activeValuesRef, model.subscribeActiveValues])
}

// ST-16E E-06: the drawing is what the layer is for, so it is as large as the slab has room for (the generic diagram is
// 168), and its box ends just past the knob at the rim.
const R = 62, C = 72, box = 2 * C
const artSize = 'min(100%, clamp(168px, 100vh - 470px, 340px))'
/** Where a pointer on the drawing pushes the stick (the rim is a full push; past it, the push stays at the rim). */
export function pushAt(on: { left: number; top: number; width: number; height: number }, clientX: number, clientY: number): StickPoint {
  const scale = box / Math.min(on.width, on.height)
  const x = ((clientX - on.left) * scale - C) / R, y = -((clientY - on.top) * scale - C) / R
  const length = Math.hypot(x, y)
  return length > 1 ? { x: x / length, y: y / length } : { x, y }
}
const percent = (value: number) => Math.round(value * 100)

/** The drawing on the context panel: the stick's rim, the dead zone, the outer ring, the axis bands, the push and the result. */
export function StickTrialFigure({ model }: { model: DSControlModel }) {
  const trial = useTrial()
  const parameters = model.draft?.parameters ?? {}
  const shape = shapeOf(parameters, 'cursor'), side = cursorStickSide(parameters)
  const { inner, outer } = rings(shape)
  const out = side ? shaped(trial.push.x, trial.push.y, shape) : centre
  const length = Math.min(1, Math.hypot(out.x, out.y)), push = Math.min(1, Math.hypot(trial.push.x, trial.push.y))
  const speed = Math.round(length * (typeof parameters.cursorSpeed === 'number' ? parameters.cursorSpeed : 1600))
  const mouse = trial.source === 'mouse'
  const dragging = useRef(false)
  const move = (event: ReactPointerEvent<SVGSVGElement>) => {
    if (!mouse || !dragging.current) return
    publish({ push: pushAt(event.currentTarget.getBoundingClientRect(), event.clientX, event.clientY) })
  }
  const end = () => { dragging.current = false; publish({ push: centre }) }
  const band = Math.asin(Math.min(1, shape.axis))
  const rays = shape.axis > 0 ? [0, 1, 2, 3].flatMap(quarter => [-band, band].map(offset => quarter * Math.PI / 2 + offset)) : []
  const mode = !side ? t('settings.trial.off.status') : mouse ? t('settings.trial.simulated.status') : t.of('settings.trial', `${side}.status`)
  const reading = t('settings.trial.reading.status', { push: percent(push), speed })
  return <figure className="b-context-figure" data-stick-trial={trial.source} aria-label={`${mode} · ${reading}`}>
    <svg className="b-context-art" viewBox={`0 0 ${box} ${box}`} aria-hidden="true" style={{ width: artSize, height: 'auto', ...(mouse && { cursor: 'grab', touchAction: 'none' }) }}
      onPointerDown={event => { if (!mouse || event.button !== 0) return; dragging.current = true; event.currentTarget.setPointerCapture(event.pointerId); move(event) }}
      onPointerMove={move} onPointerUp={end} onPointerCancel={end} onLostPointerCapture={end}>
      <circle className="l" cx={C} cy={C} r={R} />
      {rays.map(angle => <path key={angle} className="l" opacity=".6" d={`M${C} ${C}L${C + Math.cos(angle) * R} ${C - Math.sin(angle) * R}`} />)}
      {outer < 1 && <circle className="l3" cx={C} cy={C} r={R * outer} opacity=".6" />}
      <circle className="w" cx={C} cy={C} r={Math.max(1.5, R * inner)} opacity=".35" />
      <path className="al" d={`M${C} ${C}L${C + out.x * R} ${C - out.y * R}`} />
      <circle className="a" cx={C + out.x * R} cy={C - out.y * R} r="5" />
      <circle className="wl" cx={C + trial.push.x * R} cy={C - trial.push.y * R} r="7" />
    </svg>
    <figcaption className="b-context-meta"><span>{mode}</span><span>{reading}</span></figcaption>
  </figure>
}
