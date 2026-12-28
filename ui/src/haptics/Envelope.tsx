// CFG-HAPTIC 工作台 (work.md §4): the two lanes of the picture — 「强弱」 (the amplitude curve, filled, with what the App
// actually renders faintly behind it) and 「音高」 (the frequency curve) — on one time axis. Each lane is one stop for
// the controller (PADUI `data-pad-widget`): ✕ starts editing it, ← → picks a point, ↑ ↓ moves it up or down, ✕ again
// grabs it so ← → moves it in time, ○ puts it down (and puts it back when it was grabbed), △ adds a point, Options
// deletes one — the same keys as the 扳机 curve (workshop/parts/editKeys.ts). The mouse drags points and double-clicks to add one. The lane only reports; the page changes the curves.
import { useEffect, useRef, useState, type MouseEvent, type PointerEvent } from 'react'
import { editHints } from '../workshop/parts/editKeys'
import type { Envelope as Curves, Rendered } from '../contracts/haptics'
import { ampAt, cueSeconds, freqAt, hzRange, maxValue, seconds, type Curve } from './model'
import { t } from '../i18n'
import { usePens } from '../theme/pens'

export type LaneMode = 'idle' | 'edit' | 'grab'
const width = 900, pad = { left: 56, right: 12, top: 10 }
// ST-12: `height` is the lane's own shape; on the workshop's canvas the lanes share the canvas's height, so the picture is
// drawn as tall as it is shown (in the picture's units).
const heights: Record<Curve, { height: number; bottom: number }> = { amp: { height: 190, bottom: 8 }, freq: { height: 130, bottom: 22 } }
const plotW = width - pad.left - pad.right
/** The last point on either curve (a pitch point may sit past the strength's end). */
const lastPoint = (e: Curves) => Math.max(seconds(e), e.freq[e.freq.length - 1]?.t ?? 0)
/** The time the picture spans: the cue plus a little, at least 0.25 s. */
export const span = (e: Curves | null, rendered: Rendered | null) => Math.min(cueSeconds, Math.max(0.25, (e ? lastPoint(e) : rendered?.seconds ?? 0) * 1.12))
const logHz = (hz: number) => Math.log(hz / hzRange[0]) / Math.log(hzRange[1] / hzRange[0])
const percent = (v: number) => `${Math.round(v * 100)}%`
export const describe = (curve: Curve, e: Curves, index: number) => {
  const p = curve === 'amp' ? e.amp[index] : e.freq[index]
  if (!p) return ''
  const time = p.t < 1 ? t('unit.msValue.label', { value: Math.round(p.t * 1000) }) : t('unit.secondsValue.label', { value: p.t.toFixed(2) })
  return curve === 'amp' ? `${time} · ${percent(e.amp[index].v)}` : `${time} · ${e.freq[index].hz} Hz`
}

// The same keys and words as the 扳机 curve (workshop/parts/editKeys.ts).
const hints: Record<Curve, Record<Exclude<LaneMode, 'idle'>, string>> = {
  amp: { edit: editHints.edit(t('haptics.keys.gain.hint')), grab: editHints.grab(t('haptics.keys.time.hint'), t('haptics.keys.gain.hint')) },
  freq: { edit: editHints.edit(t('haptics.keys.pitch.hint')), grab: editHints.grab(t('haptics.keys.time.hint'), t('haptics.keys.pitch.hint')) },
}

export interface LaneActions {
  /** ✕ / ○: editing starts, grabs, puts down or ends. */
  mode: (next: LaneMode, restore?: boolean) => void
  select: (index: number) => void
  value: (direction: 1 | -1) => void
  time: (direction: 1 | -1) => void
  add: () => void
  remove: () => void
  /** The mouse: a point dragged to time `t` and `value` (0–1.5, or Hz); a double-click adds one at `t`. */
  drag: (index: number, t: number, value: number) => void
  dragEnd: () => void
  insert: (t: number) => void
}

export function Lane({ curve, envelope, rendered, view, selected, mode, readOnly, actions }: {
  curve: Curve
  envelope: Curves | null
  rendered?: Rendered | null
  /** Seconds across the width (shared by both lanes). */
  view: number
  /** The picked point when it is on this lane, else -1. */
  selected: number
  mode: LaneMode
  readOnly?: boolean
  actions: LaneActions
}) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const pen = usePens()
  // Sharp on Retina: the backing store follows the shown size × devicePixelRatio; drawing stays in the 900-wide
  // picture's units, and text is sized so it is 12 px on screen whatever the width.
  const [fit, setFit] = useState({ shown: 1, dpr: 1, tall: heights[curve].height })
  useEffect(() => {
    const element = canvas.current
    if (!element) return
    const measure = () => {
      const shown = element.clientWidth ? element.clientWidth / width : 1, dpr = window.devicePixelRatio || 1
      const tall = element.clientHeight ? Math.round(element.clientHeight / shown) : heights[curve].height
      setFit(old => Math.abs(old.shown - shown) < 0.005 && old.dpr === dpr && old.tall === tall ? old : { shown, dpr, tall })
    }
    measure()
    if (typeof ResizeObserver !== 'function') return
    const observer = new ResizeObserver(measure); observer.observe(element)
    return () => observer.disconnect()
  }, [curve])
  const scale = fit.shown * fit.dpr
  const height = fit.tall, bottom = heights[curve].bottom / fit.shown
  const plotH = height - pad.top - bottom
  const x = (t: number) => pad.left + (t / view) * plotW
  const y = (value: number) => pad.top + plotH * (1 - (curve === 'amp' ? value / maxValue : logHz(value)))
  const list: Array<{ t: number; value: number }> = !envelope ? [] : curve === 'amp' ? envelope.amp.map(p => ({ t: p.t, value: p.v })) : envelope.freq.map(p => ({ t: p.t, value: p.hz }))

  useEffect(() => {
    const element = canvas.current, g = element?.getContext?.('2d')
    if (!element || !g) return
    // 强弱 is the edited curve (板); 音高 is the second series. The picked point and its ring are 光.
    const ink = curve === 'amp' ? pen.line : pen.second, { quiet, text } = pen
    g.setTransform?.(scale, 0, 0, scale, 0, 0)
    g.clearRect(0, 0, width, height)
    g.fillStyle = pen.ground; g.fillRect(0, 0, width, height)
    const fontPx = 12 / fit.shown
    g.font = pen.font(fontPx); g.lineWidth = pen.width.hair
    // Words for the axis instead of numbers: strong / weak, high / low.
    g.fillStyle = pen.text2
    g.fillText(curve === 'amp' ? t('haptics.axis.strong.label') : t('haptics.axis.high.label'), 8, pad.top + fontPx); g.fillText(curve === 'amp' ? t('haptics.axis.weak.label') : t('haptics.axis.low.label'), 8, pad.top + plotH)
    // Time grid (labels under the lower lane).
    g.strokeStyle = pen.grid
    const step = view > 1.5 ? 0.5 : view > 0.6 ? 0.1 : view > 0.2 ? 0.05 : 0.01
    for (let at = 0; at <= view + 1e-9; at += step) {
      g.beginPath(); g.moveTo(x(at), pad.top); g.lineTo(x(at), pad.top + plotH); g.stroke()
      if (curve !== 'freq') continue
      const time = at >= 1 || step >= 0.1 ? t('unit.secondsValue.label', { value: +at.toFixed(2) }) : t('unit.msValue.label', { value: Math.round(at * 1000) })
      if (x(at) + 2 + g.measureText(time).width <= width) g.fillText(time, x(at) + 2, height - 6)   // one with no room at the end is left out, not cut
    }
    if (curve === 'amp') {   // 100 %: the usual full strength (up to 150 % is allowed).
      g.strokeStyle = pen.guide; g.setLineDash([4, 4]); g.beginPath(); g.moveTo(pad.left, y(1)); g.lineTo(width - pad.right, y(1)); g.stroke(); g.setLineDash([])
      g.fillText('100%', width - pad.right - 32, y(1) - 3)
    }
    // What the App renders (both coils, peaks per 10 ms), faint, behind the strength.
    if (curve === 'amp' && rendered) {
      g.fillStyle = quiet; g.globalAlpha = 0.22
      const cell = Math.max(1, (0.01 / view) * plotW)
      rendered.left.forEach((peak, i) => { const both = Math.max(peak, rendered.right[i] ?? 0); g.fillRect(x(i * 0.01), y(Math.min(maxValue, both)), cell, pad.top + plotH - y(Math.min(maxValue, both))) })
      g.globalAlpha = 1
    }
    if (!envelope) return
    // The line goes through every point: even samples plus each point's own time. The pitch can have points past
    // the strength's end (silent there): that part is dashed and faint.
    const end = seconds(envelope), last = curve === 'amp' ? end : Math.max(end, list[list.length - 1]?.t ?? 0), samples = 300
    const valueAt = (t: number) => curve === 'amp' ? ampAt(envelope, t) : freqAt(envelope, t)
    const times = [...Array.from({ length: samples + 1 }, (_, i) => (i / samples) * last), ...list.map(p => p.t)].filter(t => t <= last).sort((a, b) => a - b)
    const trace = (from: number, to: number) => {
      g.beginPath()
      const inside = times.filter(t => t >= from && t <= to)
      inside.forEach((t, i) => { if (i) g.lineTo(x(t), y(valueAt(t))); else g.moveTo(x(t), y(valueAt(t))) })
    }
    trace(0, end); g.strokeStyle = ink; g.lineWidth = pen.width.line; g.stroke()
    if (curve === 'amp') { g.lineTo(x(end), y(0)); g.lineTo(x(0), y(0)); g.closePath(); g.fillStyle = pen.area; g.fill() }
    if (last > end) { trace(end, last); g.setLineDash([5, 4]); g.globalAlpha = 0.55; g.stroke(); g.setLineDash([]); g.globalAlpha = 1 }
    // Points; the picked one larger, ringed while the lane is picked up (filled while grabbed), with its time and value next to it.
    list.forEach((p, i) => {
      const px = x(p.t), py = y(p.value), picked = i === selected
      g.beginPath(); g.arc(px, py, picked ? pen.radius.picked : pen.radius.point, 0, Math.PI * 2); g.fillStyle = picked ? pen.hot : ink; g.fill()
      if (!picked) return
      // The ring: this lane is picked up (✕); filled: the point is grabbed. On the canvas there is no frame to say it.
      if (mode !== 'idle') { g.beginPath(); g.arc(px, py, pen.radius.ring, 0, Math.PI * 2); g.strokeStyle = pen.hot; g.lineWidth = pen.width.line; g.stroke() }
      if (mode === 'grab') { g.fillStyle = pen.hotArea; g.fill() }
      const label = describe(curve, envelope, i), w = g.measureText(label).width
      const lx = Math.min(width - pad.right - w - 4, Math.max(pad.left, px + 14)), ly = Math.max(pad.top + fontPx, Math.min(pad.top + plotH - 4, py - 12))
      g.fillStyle = text; g.fillText(label, lx, ly)
    })
  }, [envelope, rendered, view, selected, mode, curve, scale, fit.shown, fit.tall, pen]) // eslint-disable-line react-hooks/exhaustive-deps

  // The controller (and the keyboard through PADUI): this lane's keys while it is the focus.
  const live = useRef({ mode, selected, count: list.length, actions })
  live.current = { mode, selected, count: list.length, actions }
  useEffect(() => {
    const element = canvas.current
    if (!element || readOnly) return
    const key = (event: Event) => {
      const { key: name } = (event as CustomEvent<{ key: string }>).detail
      const { mode: now, selected: index, count, actions: act } = live.current
      const take = () => event.preventDefault()
      const set = (next: LaneMode, restore?: boolean) => {   // the focus ring follows at once, before React draws
        if (next === 'idle') delete element.dataset.padActive; else element.dataset.padActive = 'true'
        live.current = { ...live.current, mode: next }   // a second key before React draws sees it too
        act.mode(next, restore)
      }
      if (now === 'idle') { if (name === 'confirm') { take(); set('edit') } return }
      take()
      switch (name) {
        case 'left': case 'right': {
          const direction = name === 'left' ? -1 : 1
          if (now === 'grab') act.time(direction); else act.select(Math.max(0, Math.min(count - 1, index + direction)))
          break
        }
        case 'up': case 'down': act.value(name === 'up' ? 1 : -1); break
        case 'confirm': set(now === 'edit' ? 'grab' : 'edit'); break
        case 'back': set(now === 'grab' ? 'edit' : 'idle', now === 'grab'); break
        case 'primary': act.add(); break
        case 'options': act.remove(); break
      }
    }
    const blur = () => { if (live.current.mode !== 'idle') { delete element.dataset.padActive; live.current.actions.mode('idle') } }
    element.addEventListener('padkey', key)
    element.addEventListener('blur', blur)
    return () => { element.removeEventListener('padkey', key); element.removeEventListener('blur', blur) }
  }, [readOnly])

  // The mouse: grab the nearest point (within 16 px) and drag it; double-click adds one.
  const drag = useRef<number | null>(null)
  const local = (event: { clientX: number; clientY: number; currentTarget: HTMLCanvasElement }) => {
    const box = event.currentTarget.getBoundingClientRect()
    const px = ((event.clientX - box.left) / (box.width || width)) * width, py = ((event.clientY - box.top) / (box.height || height)) * height
    const level = 1 - (py - pad.top) / plotH
    return { px, py, t: ((px - pad.left) / plotW) * view, value: curve === 'amp' ? level * maxValue : hzRange[0] * Math.pow(hzRange[1] / hzRange[0], level) }
  }
  const down = (event: PointerEvent<HTMLCanvasElement>) => {
    if (readOnly || !envelope) return
    const { px, py } = local(event)
    const near = list.map((p, i) => ({ i, d: Math.hypot(x(p.t) - px, y(p.value) - py) })).sort((a, b) => a.d - b.d)[0]
    if (!near || near.d > 16) return
    drag.current = near.i
    event.currentTarget.setPointerCapture?.(event.pointerId)
    actions.select(near.i)
  }
  const move = (event: PointerEvent<HTMLCanvasElement>) => {
    if (drag.current === null) return
    const { t, value } = local(event)
    actions.drag(drag.current, t, value)
  }
  const up = () => { if (drag.current !== null) { drag.current = null; actions.dragEnd() } }
  const double = (event: MouseEvent<HTMLCanvasElement>) => { if (!readOnly && envelope) actions.insert(local(event).t) }

  const name = curve === 'amp' ? t('haptics.curve.gain.name') : t('haptics.curve.pitch.name')
  const label = !envelope ? t('haptics.curve.readOnly.status', { name }) : selected >= 0 ? t('haptics.curve.selected.status', { name, count: list.length, index: selected + 1, point: describe(curve, envelope, selected) }) : t('haptics.curve.status', { name, count: list.length })
  return <canvas ref={canvas} className={`haptic-lane haptic-lane-${curve}`} title={readOnly ? undefined : t('haptics.studio.mouse.hint')} width={Math.round(width * scale)} height={Math.round(height * scale)} role="img" aria-label={label}
    tabIndex={readOnly || !envelope ? -1 : 0} data-pad-widget="" data-pad-hints={mode === 'idle' ? undefined : hints[curve][mode]}
    data-pad-active={mode === 'idle' ? undefined : 'true'}
    onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up} onDoubleClick={double} />
}
