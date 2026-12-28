// REMIND-WHEEL · 时间滚轮（像手机闹钟）。`TimeWheel` is a time of day or a length of time as two columns, hours · minutes,
// that roll up and down: no typing. ✕ picks it up (`data-pad-hold`): ↑ ↓ (or the right stick) roll the chosen column,
// ← → choose the column, ✕ keeps it, ○ puts back what it was. The numbers move with the stick, and the click
// (`ratchet`, one sharp voice-coil pulse, heard over Bluetooth too) comes the moment a number lands in the band: the
// eye and the hand get the same step. Going round (59 → 00) is `edge`, past the range is `wall`.
// The mouse rolls a column with the wheel or by clicking the number above / below. A custom editor: ui/src/rules/rules.ts.
import { useEffect, useRef, useState } from 'react'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import './wheel.css'

type Column = 0 | 1
/**
 * How far the right stick rolls for one step (pixels of `padscroll`); how long a key's step glides into the band before
 * it lands (and clicks); how long the stick rests before a half-turned number falls back; how long the mouse rests
 * before it applies.
 */
export const wheelSteps = { stick: 36, glide: 60, rest: 120, settle: 600 } as const
/** From one number to the next, in pixels: half the band (40) and half a neighbour (16), as wheel.css draws them. */
const pitch = 28

/** Minutes → [hours, minutes]. */
const split = (value: number): [number, number] => [Math.floor(value / 60), value % 60]
const two = (n: number) => String(n).padStart(2, '0')
/** How the wheel reads: `9:05`, or for a length of time 「1 小时 5 分」. */
export const wheelReading = (value: number, span = false) => {
  const [h, m] = split(value)
  return span ? t('wheel.span.status', { hours: h, minutes: m }) : `${h}:${two(m)}`
}

/**
 * One step of one column, as the wheel takes it: the column goes round (59 → 00, 23 → 0), and a step that would leave
 * `min`…`max` (in minutes) does not happen. `round`: it went round; `stuck`: it did not move.
 */
export function rollWheel(value: number, column: Column, sign: 1 | -1, min: number, max: number): { value: number; round: boolean; stuck: boolean } {
  const [h, m] = split(value)
  const size = column === 0 ? Math.floor(max / 60) + 1 : 60
  const raw = (column === 0 ? h : m) + sign, round = raw < 0 || raw >= size
  const part = (raw + size) % size
  const next = column === 0 ? part * 60 + m : h * 60 + part
  if (next < min || next > max) return { value, round: false, stuck: true }
  return { value: next, round, stuck: false }
}

export function TimeWheel({ label, value, onCommit, min = 0, max = 23 * 60 + 59, span = false, disabled }: {
  /** The accessible name (what it sets). */
  label: string
  /** Minutes: after midnight (a time of day), or a length of time with `span`. */
  value: number
  onCommit: (minutes: number) => void
  /** The range in minutes (the time 24:00 is `max={1440}`). */
  min?: number; max?: number
  /** A length of time: the columns say 时 / 分 under them instead of a colon between. */
  span?: boolean
  disabled?: boolean
}) {
  const cue = usePadCue()
  const face = useRef<HTMLButtonElement>(null)
  const [draft, setDraft] = useState<number | null>(null)
  const [holding, setHolding] = useState(false)
  const [column, setColumn] = useState<Column>(0)
  /** The column on its way between two numbers: how far (pixels, up is negative), and whether it glides there. */
  const [motion, setMotion] = useState<{ column: Column; offset: number; glide?: 'land' | 'back' } | null>(null)
  const latest = useRef({ draft, value, column, onCommit, min, max }); latest.current = { draft, value, column, onCommit, min, max }
  const held = useRef(false), ending = useRef<'keep' | 'restore'>('keep'), settle = useRef<number | undefined>(undefined), travelled = useRef(0)
  /** A key's (or the mouse's) step gliding into the band: it lands, and clicks, when the glide ends. */
  const gliding = useRef<{ at: Column; sign: 1 | -1; timer: number } | null>(null), resting = useRef<number | undefined>(undefined)
  const shown = draft ?? value

  const begin = () => { if (latest.current.draft === null) { latest.current.draft = latest.current.value; setDraft(latest.current.value) } }
  const finish = (how: 'keep' | 'restore') => {
    if (how === 'keep') land(); else drop()
    window.clearTimeout(settle.current); window.clearTimeout(resting.current); travelled.current = 0; setMotion(null)
    const { draft: now, value: was } = latest.current
    latest.current.draft = null; setDraft(null)
    if (how === 'keep' && now !== null && now !== was) latest.current.onCommit(now)
  }
  const pan = (at: Column) => at === 0 ? -0.3 : 0.3
  /** Would this step leave the range? */
  const stuck = (at: Column, sign: 1 | -1) => {
    const { draft: now, value: was, min: low, max: high } = latest.current
    return rollWheel(now ?? was, at, sign, low, high).stuck
  }
  /** One step of a column: the number is now in the band, with its click (panned to the column). */
  const step = (at: Column, sign: 1 | -1) => {
    begin()
    const { draft: now, min: low, max: high } = latest.current
    const result = rollWheel(now!, at, sign, low, high)
    if (result.stuck) { cue('wall', pan(at)); return }
    latest.current.draft = result.value; setDraft(result.value)
    cue(result.round ? 'edge' : 'ratchet', pan(at))
  }
  /** The step gliding in lands now: the number takes the band and clicks in the same frame. */
  const land = () => {
    const now = gliding.current
    if (!now) return
    window.clearTimeout(now.timer); gliding.current = null
    setMotion(null); step(now.at, now.sign)
  }
  const drop = () => { if (gliding.current) { window.clearTimeout(gliding.current.timer); gliding.current = null } }
  /** A key or the mouse: the next number glides up into the band (gathering speed, like a detent pulling it in), then lands. */
  const glide = (at: Column, sign: 1 | -1) => {
    land()
    if (stuck(at, sign)) { cue('wall', pan(at)); return }
    begin()
    gliding.current = { at, sign, timer: window.setTimeout(() => steps.current.land(), wheelSteps.glide) }
    setMotion({ column: at, offset: -sign * pitch, glide: 'land' })
  }
  /** The mouse: a step applies once the wheel has been still for a moment. */
  const mouseStep = (at: Column, sign: 1 | -1) => {
    if (disabled) return
    glide(at, sign)
    if (held.current) return
    window.clearTimeout(settle.current)
    settle.current = window.setTimeout(() => { if (!held.current) finish('keep') }, wheelSteps.settle)
  }
  const steps = useRef({ step, mouseStep, finish, land, stuck }); steps.current = { step, mouseStep, finish, land, stuck }

  // Picked up / put down by the controller engine (`padhold`); the right stick rolls the chosen column while it is held.
  useEffect(() => {
    const element = face.current
    if (!element) return
    const hold = (event: Event) => {
      const on = (event as CustomEvent<boolean>).detail
      held.current = on; setHolding(on)
      if (on) { ending.current = 'keep'; setColumn(0); window.clearTimeout(settle.current); latest.current.draft = latest.current.value; setDraft(latest.current.value) }
      else steps.current.finish(ending.current)
    }
    // The numbers follow the stick: pushed 36 px, the next number is in the band, and that is when it clicks. Let go
    // half way, and the number falls back.
    const stick = (event: Event) => {
      if (!held.current) return
      event.preventDefault()
      steps.current.land()
      const at = latest.current.column
      travelled.current += (event as CustomEvent<{ dx: number; dy: number }>).detail.dy
      while (Math.abs(travelled.current) >= wheelSteps.stick) {
        const sign = travelled.current > 0 ? 1 : -1
        travelled.current -= sign * wheelSteps.stick
        steps.current.step(at, sign)
        if (steps.current.stuck(at, sign)) travelled.current = 0
      }
      const sign = travelled.current > 0 ? 1 : -1, give = steps.current.stuck(at, sign) ? 0.25 : 1
      setMotion({ column: at, offset: -travelled.current / wheelSteps.stick * pitch * give })
      window.clearTimeout(resting.current)
      resting.current = window.setTimeout(() => { travelled.current = 0; setMotion({ column: at, offset: 0, glide: 'back' }) }, wheelSteps.rest)
    }
    element.addEventListener('padhold', hold); element.addEventListener('padscroll', stick)
    return () => {
      element.removeEventListener('padhold', hold); element.removeEventListener('padscroll', stick)
      window.clearTimeout(settle.current); window.clearTimeout(resting.current); window.clearTimeout(gliding.current?.timer)
    }
  }, [])

  // The mouse wheel over a column: one step per notch (not passive, so the page does not scroll under it).
  const columns = useRef<(HTMLSpanElement | null)[]>([])
  useEffect(() => {
    const off = columns.current.map((element, at) => {
      if (!element) return () => undefined
      let run = 0
      const turn = (event: WheelEvent) => {
        event.preventDefault()
        run += event.deltaY
        if (Math.abs(run) < 24) return
        steps.current.mouseStep(at as Column, run > 0 ? 1 : -1); run = 0
      }
      element.addEventListener('wheel', turn, { passive: false })
      return () => element.removeEventListener('wheel', turn)
    })
    return () => off.forEach(remove => remove())
  }, [])

  const [h, m] = split(shown), hours = Math.floor(max / 60) + 1
  const hint = [`ud:${t('wheel.roll.label')}`, `lr:${t('wheel.column.label')}`, `back:${t('pad.hint.discard.action')}`].join(',')
  const strip = (at: Column, now: number, size: number, unit: string) => {
    const near = (d: number) => two((now + d + size) % size)
    const moving = motion?.column === at ? motion : null
    return <span ref={element => { columns.current[at] = element }} className="b-wheel-col" data-active={holding && column === at || undefined}>
      <span className="b-wheel-strip" data-glide={moving?.glide} style={moving?.offset ? { transform: `translateY(${moving.offset}px)` } : undefined}>
        <i aria-hidden="true">{near(-2)}</i>
        <i aria-hidden="true" onPointerDown={event => { event.preventDefault(); mouseStep(at, -1) }}>{near(-1)}</i>
        <b>{two(now)}</b>
        <i aria-hidden="true" onPointerDown={event => { event.preventDefault(); mouseStep(at, 1) }}>{near(1)}</i>
        <i aria-hidden="true">{near(2)}</i>
      </span>
      {span && <small className="b-wheel-unit">{unit}</small>}
    </span>
  }

  return <button ref={face} type="button" className="b-wheel" data-field="wheel" data-span={span || undefined} data-pad-hold={hint} data-held={holding || undefined}
    aria-label={label} aria-description={wheelReading(shown, span)} disabled={disabled}
    onBlur={() => { if (!held.current && latest.current.draft !== null) finish('keep') }}
    onKeyDown={event => {
      if (!held.current) return
      // ✕ / Enter and ○ / Esc are not taken: the engine puts the wheel down (`padhold` false) and that keeps or restores.
      if (event.key === 'Enter') { ending.current = 'keep'; return }
      if (event.key === 'Escape') { ending.current = 'restore'; return }
      const at = latest.current.column
      if (event.key === 'ArrowUp' || event.key === 'ArrowDown') { event.preventDefault(); glide(at, event.key === 'ArrowDown' ? 1 : -1) }
      else if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
        event.preventDefault(); land()
        const to: Column = event.key === 'ArrowLeft' ? 0 : 1
        if (to === at) cue('wall', to === 0 ? -0.6 : 0.6)
        else { latest.current.column = to; setColumn(to); cue('select', to === 0 ? -0.3 : 0.3) }
      }
    }}>
    {strip(0, h, hours, t('wheel.hours.label'))}
    {!span && <span className="b-wheel-sep" aria-hidden="true">:</span>}
    {strip(1, m, 60, t('wheel.minutes.label'))}
  </button>
}
