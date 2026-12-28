// TASTE-204 · 选项行。The settings pages' main block: one item per row, its name on the left and its value on the right
// (design.md §3.6 「选项 + 情境」). The row itself is the one stop: ← → change the value at once (the controller engine
// sends them as a `padadjust` event), ✕ toggles, steps on, types an exact number or goes one layer in. 52px high, 17px
// text, no sentence in the row: what an item does, its default and its range go to the context panel (TASTE-205).
import { useEffect, useId, useLayoutEffect, useRef, useState, type KeyboardEvent, type PointerEvent, type ReactNode, type RefObject } from 'react'
import { createPortal } from 'react-dom'
import { t } from '../i18n'
import { Switch as BaseSwitch } from '../components/ui/switch'
import { DeleteIcon } from './buttons'
import { DecimalField, IntegerField } from './fields'
import { FieldError } from './layout'
import { RowOptions, type RowOption } from '../pad/RowOptions'
import { HelpButton } from './buttons'
import { HelpLayer, type HelpTopic } from './help'

/** The engine's ← → on a row: `detail.step` is −1 or 1. The row calls `preventDefault()` when the value moved. */
export const adjustEvent = 'padadjust'
export type AdjustEvent = CustomEvent<{ step: -1 | 1; repeat: boolean }>

interface Common {
  title: ReactNode
  /** The configuration path it edits (`data-setting`), for tests and deep links. */
  setting?: string
  /** On its own line under the row (an override's 「恢复」), so the controller reaches it with ↑ ↓. */
  mark?: ReactNode
  error?: ReactNode
  disabled?: boolean
  /** Its help layer (`HelpLayer`): Options opens it (or 「帮助」 in the row's Options menu), the mouse its ? at the end. */
  help?: HelpTopic
}

/** A value set again before the page has the new one (a held ← →): the next step goes on from what was set. */
function usePending<T>(value: T) {
  const ref = useRef({ from: value, to: value })
  if (ref.current.from !== value) ref.current = { from: value, to: value }
  return { now: () => ref.current.to, set: (next: T) => { ref.current.to = next } }
}

/** ← → from the engine, and from the keyboard when no controller layer is around (a test, a bare page). */
function useAdjust(adjust: (step: -1 | 1) => boolean) {
  const ref = useRef<HTMLDivElement>(null)
  const latest = useRef(adjust); latest.current = adjust
  useEffect(() => {
    const element = ref.current
    if (!element) return
    const listen = (event: Event) => { if (latest.current((event as AdjustEvent).detail.step)) event.preventDefault() }
    element.addEventListener(adjustEvent, listen)
    return () => element.removeEventListener(adjustEvent, listen)
  }, [])
  const onKeyDown = (event: KeyboardEvent) => {
    if (event.target !== event.currentTarget || (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight')) return
    event.preventDefault(); latest.current(event.key === 'ArrowLeft' ? -1 : 1)
  }
  return { ref, onKeyDown }
}

type ShellProps = Common & {
  value: ReactNode
  /** What ✕ does, for the hint bar: `toggle`, `next` (the next choice), `type` (an exact number), `enter`. */
  /** None: a row that only says something (`OpenRow` without `onOpen`). */
  confirm?: 'toggle' | 'next' | 'type' | 'enter'
  adjust?: (step: -1 | 1) => boolean
  onPress: () => void
  aria: Record<string, string | number | boolean | undefined>
  /** ‹ › beside the value while it has the focus (a choice that ← → step through). */
  arrows?: boolean
  tone?: 'danger'
  /** The row whose detail is open (`aria-current`). */
  current?: boolean
  /** Options on this row (`RowOptions`). */
  options?: RowOption[]
  /** TASTE-905: the value on its own line under the name, wrapping instead of being cut (a list whose rows say a lot). */
  stack?: boolean
  /** PF-01: the row has the focus or the mouse over it (a list whose detail follows the focus, not a press). */
  onPoint?: () => void
  /** PF-01: what the footer says on this row instead of the defaults (`data-pad-hints`, `ud:换一个方案;confirm:改键位`). */
  padHints?: string
  /** UI-0.6.1: see `OpenRow`. */
  toggle?: RowToggle
}
/** A switch at the end of a row that opens something. */
interface RowToggle { label: string; checked: boolean; onChange: (next: boolean) => void }

function OptionRow({ title, setting, mark, error, disabled, value, confirm, adjust, onPress, aria, arrows, tone, current, options, help, stack, onPoint, padHints, toggle }: ShellProps) {
  const { ref, onKeyDown } = useAdjust(step => !disabled && !!adjust?.(step))
  const valueId = useId()
  const [helping, setHelping] = useState(false)
  // Help: the last item of the row's own Options menu, or what Options does on a row that has none.
  const menu = help && options?.length ? [...options, { label: t('help.open.action'), onSelect: () => setHelping(true) }] : options
  const helpOnly = !!help && !options?.length
  useEffect(() => {
    const element = ref.current
    if (!element || !helpOnly) return
    const open = (event: Event) => { event.preventDefault(); setHelping(true) }
    element.addEventListener('padoptions', open)
    return () => element.removeEventListener('padoptions', open)
  }, [helpOnly, ref])
  return <>
    <div ref={ref} className="b-opt" tabIndex={0} data-setting={setting} data-tone={tone} data-stack={stack || undefined} data-toggle={toggle ? '' : undefined} data-pad-adjust={adjust ? confirm : undefined} data-pad-confirm={confirm}
      data-pad-options={helpOnly ? t('help.open.action') : menu?.length ? '' : undefined} data-help={help ? '' : undefined} aria-current={current || undefined}
      aria-disabled={disabled || undefined} aria-describedby={valueId} data-pad-hints={padHints} onFocus={onPoint} onPointerEnter={onPoint} {...aria}
      // The help layer is a portal: its clicks reach this row through React, not through the page.
      onClick={event => { if (!disabled && event.currentTarget.contains(event.target as Node)) onPress() }}
      onKeyDown={event => { onKeyDown(event); if (event.key === 'Enter' && event.target === event.currentTarget && !disabled) { event.preventDefault(); onPress() } }}>
      <span className="b-opt-name">{title}</span>
      <span className="b-opt-value" id={valueId}>
        {arrows && <b className="b-opt-arrow" aria-hidden="true">‹</b>}
        {value}
        {arrows && <b className="b-opt-arrow" aria-hidden="true">›</b>}
        {help && <HelpButton className="b-opt-help" of={text(title)} tabIndex={-1} data-pad-skip=""
          onClick={event => { event.stopPropagation(); setHelping(true) }} />}
      </span>
      {toggle && <span className="b-opt-toggle" onClick={event => event.stopPropagation()}>
        <BaseSwitch aria-label={toggle.label} checked={toggle.checked} disabled={disabled} onCheckedChange={toggle.onChange} tabIndex={-1} data-pad-skip="" /></span>}
      {menu?.length ? <RowOptions label={t('pad.options.label', { label: text(title) ?? '' })} items={menu} /> : null}
    </div>
    {mark && <div className="b-opt-mark">{mark}</div>}
    {error && <FieldError>{error}</FieldError>}
    {helping && help && createPortal(<HelpLayer topic={help} onClose={() => setHelping(false)} />, document.body)}
  </>
}
const text = (node: ReactNode) => typeof node === 'string' || typeof node === 'number' ? String(node) : undefined

/** On or off. ✕ turns it over; ← is off, → is on. */
/** `onChange` returning false: not set yet (the App asks first, as for turning the stillness guard off), so the next
 *  press asks again instead of going on from the value it asked for. */
export function SwitchRow({ checked, onChange, ...common }: Common & { checked: boolean; onChange: (next: boolean) => void | boolean }) {
  const pending = usePending(checked)
  const set = (next: boolean) => { if (next === pending.now()) return false; if (onChange(next) !== false) pending.set(next); return true }
  // The same switch as everywhere else (the alarm card's), drawn only: the row itself is the control (role="switch").
  return <OptionRow {...common} confirm="toggle" adjust={step => set(step > 0)} onPress={() => set(!pending.now())}
    aria={{ role: 'switch', 'aria-checked': checked, 'aria-label': text(common.title) }}
    value={<span className="ui-switch" data-state={checked ? 'checked' : 'unchecked'} aria-hidden="true">
      <span className="ui-switch-thumb" data-state={checked ? 'checked' : 'unchecked'} /></span>} />
}

/** One of a few. ← → step through them and stop at the ends; ✕ goes to the next one and starts over after the last. */
export function ChoiceRow<T extends string | number>({ options, value, onChange, ...common }: Common & {
  options: readonly { value: T; label: ReactNode; disabled?: boolean }[]; value: T; onChange: (next: T) => void }) {
  const pending = usePending(value)
  const usable = options.filter(option => !option.disabled)
  const go = (step: number, wrap: boolean) => {
    const at = usable.findIndex(option => option.value === pending.now())
    let to = at + step
    if (wrap) to = (to + usable.length) % usable.length
    if (to < 0 || to >= usable.length || usable[to].value === pending.now()) return false
    pending.set(usable[to].value); onChange(usable[to].value); return true
  }
  const shown = options.find(option => option.value === value)?.label
  return <OptionRow {...common} confirm="next" arrows adjust={step => go(step, false)} onPress={() => go(1, true)}
    aria={{ role: 'button', 'aria-roledescription': t('row.choice.label'), 'aria-label': text(common.title) }}
    value={<span className="b-opt-text">{shown}</span>} />
}

const places = (step: number) => (String(step).split('.')[1] ?? '').length
const tidy = (value: number, decimals: number) => String(Number(value.toFixed(decimals)))

/**
 * A number in a range: a meter and the number with its unit (「0.4 秒」, 「80%」). ← → add or take one `step`; ✕ (or a click
 * on the number) types an exact one; a click on the meter sets it there.
 */
export function AmountRow({ value, min, max, step, unit, decimals, optional, format, onCommit, ...common }: Common & {
  /** `undefined` with `optional`: 「自动」. */
  value: number | undefined; min: number; max: number
  /** What ← → add or take. Default: a fiftieth of the range, rounded to a plain number. */
  step?: number
  /** After the number, with its own space if it needs one (` 秒`, `%`). */
  unit?: string
  /** Places shown. Default: as many as the step has. */
  decimals?: number
  optional?: boolean
  /** The number as it is read (a time of day, 「从不」). */
  format?: (value: number) => ReactNode
  onCommit: (next: number | undefined) => void
}) {
  const by = step ?? niceStep((max - min) / 50)
  const shownPlaces = decimals ?? places(by)
  const pending = usePending(value)
  const [typing, setTyping] = useState(false)
  const set = (next: number) => {
    const clamped = Math.min(max, Math.max(min, Number(next.toFixed(Math.max(shownPlaces, places(by))))))
    if (clamped === pending.now()) return false
    pending.set(clamped); onCommit(clamped); return true
  }
  const now = value ?? (optional ? undefined : min)
  const share = now === undefined || max === min ? 0 : (now - min) / (max - min)
  const read = (number: number) => format ? format(number) : `${tidy(number, shownPlaces)}${unit ?? ''}`
  const reading = now === undefined ? t('field.auto.label') : read(now)
  const box = useRef<HTMLSpanElement>(null)
  const onMeter = (event: PointerEvent<HTMLElement>) => {
    event.stopPropagation()
    if (common.disabled) return
    const rect = event.currentTarget.getBoundingClientRect()
    if (rect.width > 0) set(min + Math.round(((event.clientX - rect.left) / rect.width) * (max - min) / by) * by)
  }
  return <OptionRow {...common} confirm="type" adjust={sign => set((pending.now() ?? min) + sign * by)} onPress={() => setTyping(true)}
    aria={{ role: 'slider', 'aria-label': text(common.title), 'aria-valuemin': min, 'aria-valuemax': max, 'aria-valuenow': now, 'aria-valuetext': text(reading) }}
    value={<>
      <span className="b-opt-meter" style={{ ['--v' as string]: share }} onClick={event => event.stopPropagation()} onPointerDown={onMeter} />
      {typing
        ? <TypeNumber box={box} label={text(common.title) ?? ''} value={value} min={min} max={max} step={by} decimals={shownPlaces} optional={optional}
          onCommit={next => { if (next !== value) onCommit(next) }} onDone={row => { setTyping(false); row?.focus({ preventScroll: true }) }} />
        : <span className="b-opt-number" data-room={numberRoom([reading, read(min), read(max)])}>{reading}</span>}
    </>} />
}

/** Whether a number needs more than the usual column (4em) beside its meter: by its longest reading, so the meter stays
 *  where it is as the value changes. The group makes the room for all its rows (blocks.css), and the meters stand in one line. */
function numberRoom(readings: ReactNode[]): 'long' | 'longer' | undefined {
  const ems = Math.max(...readings.map(reading => [...text(reading) ?? ''].reduce((sum, c) => sum + (c > '\u2e80' ? 1 : /\d/.test(c) ? 0.7 : 0.5), 0)))
  return ems <= 4 ? undefined : ems <= 5 ? 'long' : 'longer'
}

/** A plain step near `raw`: 1, 2 or 5 times a power of ten. */
export function niceStep(raw: number) {
  if (!(raw > 0)) return 1
  const power = 10 ** Math.floor(Math.log10(raw)), lead = raw / power
  return (lead < 1.5 ? 1 : lead < 3.5 ? 2 : lead < 7.5 ? 5 : 10) * power
}

/**
 * The exact number, typed in place of the reading. It opens being edited (`data-pad-open`): ✕ / Enter confirm, ○ / Esc give
 * up; either way the focus goes back to the row.
 */
function TypeNumber({ box, label, decimals, onDone, ...field }: { box: RefObject<HTMLSpanElement | null>; label: string; value: number | undefined
  min: number; max: number; step: number; decimals: number; optional?: boolean; onCommit: (next: number | undefined) => void
  onDone: (row: HTMLElement | null) => void }) {
  const done = useRef(onDone); done.current = onDone
  useLayoutEffect(() => {
    const wrap = box.current, input = wrap?.querySelector<HTMLInputElement>('input')
    if (!wrap || !input) return
    input.setAttribute('data-pad-open', '')
    input.focus({ preventScroll: true }); input.select()
    const row = wrap.closest<HTMLElement>('.b-opt')
    let closing = false
    const close = () => { if (closing) return; closing = true; setTimeout(() => done.current(row)) }
    const keys = (event: globalThis.KeyboardEvent) => { if (event.key === 'Enter' || event.key === 'Escape') close() }
    wrap.addEventListener('padedit', close, true)
    wrap.addEventListener('keydown', keys, true)
    wrap.addEventListener('focusout', close)
    return () => { wrap.removeEventListener('padedit', close, true); wrap.removeEventListener('keydown', keys, true); wrap.removeEventListener('focusout', close) }
  }, [box])
  return <span ref={box} className="b-opt-type" onClick={event => event.stopPropagation()}>
    {decimals === 0 ? <IntegerField label={label} {...field} optional={field.optional as true} />
      : <DecimalField label={label} {...field} decimals={decimals} optional={field.optional as true} />}
  </span>
}

/**
 * Goes one layer in (a list, an editing drawer): the value it has now, and ›. `tone="danger"`: the last row of a sheet that
 * deletes or clears (TASTE-214): its name in 警 and the red bin instead of ›; what it asks first is the page's.
 */
/**
 * Opens what it names (a detail, a drawer). In a list beside its detail (`ListDetail`), `current` marks the row whose
 * detail is open: a plate under it, and ○ from the detail comes back to it. `options`: what Options offers on this row
 * (测试、删除…), the same things the detail has.
 */
export function OpenRow({ value, onOpen, tone, current, options, stack, onPoint, padHints, bare, label, toggle, ...common }: Common & { value?: ReactNode; onOpen?: () => void; tone?: 'danger'; current?: boolean; options?: RowOption[]; stack?: boolean
  /** PF-01: see `OptionRow`. */
  onPoint?: () => void; padHints?: string
  /** PF-01: no › at the end: the row does not open anything in place (its detail already follows the focus). */
  bare?: boolean
  /** ST-02: what a screen reader says for the row (`aria-label`) when the title alone is not enough. Default: the title. Already-translated text (`t(key)`). */
  label?: string
  /** UI-0.6.1: a switch at the row's end that turns what it names on or off without opening it (an alarm in a list). The mouse
   *  presses it; the row stays one stop for the controller, so offer the same in `options`. Usually with `bare`. */
  toggle?: RowToggle }) {
  const name = label ?? text(common.title)
  // TASTE-509: without `onOpen`, a row that only says something (an Agent found on this Mac, and its state): no ›.
  if (!onOpen) return <OptionRow {...common} options={options} stack={stack} onPress={() => undefined} aria={{ 'aria-label': name }}
    value={value !== undefined && <span className="b-opt-text">{value}</span>} />
  return <OptionRow {...common} tone={tone} current={current} options={options} stack={stack} onPoint={onPoint} padHints={padHints} toggle={toggle} confirm="enter" onPress={onOpen} aria={{ role: 'button', 'aria-label': name }}
    value={<>{value !== undefined && <span className="b-opt-text">{value}</span>}
      {tone === 'danger' ? <DeleteIcon size={20} /> : !bare && <b className="b-opt-go" aria-hidden="true">›</b>}</>} />
}
