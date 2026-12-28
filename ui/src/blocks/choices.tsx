// UNIFY · 选择（docs/ui-rules.md §积木 › 选择）：分段按钮（≤ 6 项、文字短）、下拉、开关、多选芯片、滑条。
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Plus } from 'lucide-react'
import { Select as BaseSelect, SelectHead as BaseHead, type SelectProps } from '../components/ui/select'
import { Switch as BaseSwitch } from '../components/ui/switch'
import { currentLanguage, sourceLanguage } from '../i18n'
import { TextField } from './fields'

/** `name`: the accessible name when `label` is an abbreviation (「一」 for 「周一」). */
export interface Choice<T extends string | number> { value: T; label: ReactNode; name?: string; disabled?: boolean; title?: string }

/** docs/ui-rules.md §选择: at most this many options (several of them: a week), each at most this wide (a full-width character
 *  is 1, a half-width one 0.5). The width is the button limit of scripts/check-locale-length.mjs, in the language shown
 *  (TASTE-703: English is 10). */
export const segmentedLimit = { options: 6, several: 7, width: 6, widthBy: { [sourceLanguage]: 6, en: 10 } as Record<string, number> }
const widthLimit = () => segmentedLimit.widthBy[currentLanguage()] ?? segmentedLimit.width
const widthOf = (text: string) => [...text].reduce((sum, char) => sum + (char.charCodeAt(0) > 0xff ? 1 : 0.5), 0)
type SegmentedProps<T extends string | number> = { label: string; options: readonly Choice<T>[]; disabled?: boolean } & (
  | { value: T; onChange: (next: T) => void; several?: never }
  /** SHAPE-08 (design.md §3.17 斜的纪律 5): several of them on at once (the days of the week). `onChange` gets the values
   *  that are on: what was on stays in its order, a newly chosen one goes last. */
  | { several: true; values: readonly T[]; onChange: (next: T[]) => void; value?: never })
/**
 * One of a few short options, or several of them (`several`). As wide as its content; wraps when the row is too narrow,
 * never cut, never overlapping. Words with a line under the chosen (SHAPE-03). Controller: ← → go along the row with a
 * wall at each end, ✕ chooses (or, with `several`, turns one on or off).
 */
export function Segmented<T extends string | number>(props: SegmentedProps<T>) {
  const { label, options, disabled } = props
  const limit = props.several ? segmentedLimit.several : segmentedLimit.options
  if (import.meta.env.DEV) {
    const long = options.find(option => typeof option.label === 'string' && widthOf(option.label) > widthLimit())
    const problem = options.length > limit
      ? `Segmented「${label}」has ${options.length} options (at most ${limit}): use Select (docs/ui-rules.md §选择)`
      : long ? `Segmented「${label}」option「${String(long.label)}」is too long (at most ${widthLimit()} wide): use Select, or put the explanation in the row's hint (docs/ui-rules.md §选择)` : null
    // Tests refuse it. In the dev build and the preview it is only reported: a throw there blanks the whole page, and
    // a walkthrough in another language could not see the rest of it (905 found three pages blank in English).
    if (problem && import.meta.env.MODE === 'test') throw new Error(problem)
    if (problem) console.error(problem)
  }
  if (props.several) {
    const on = [...props.values]
    return <span className="b-segmented" role="group" aria-label={label} data-pad-segments="">
      {options.map(option => { const pressed = on.includes(option.value)
        return <button key={option.value} type="button" aria-pressed={pressed} aria-label={option.name} title={option.title} disabled={disabled || option.disabled}
          onClick={() => props.onChange(pressed ? on.filter(value => value !== option.value) : [...on, option.value])}>{option.label}</button> })}
    </span>
  }
  const { value, onChange } = props
  return <span className="b-segmented" role="radiogroup" aria-label={label} data-pad-segments="">
    {options.map(option => <button key={option.value} type="button" role="radio" aria-checked={option.value === value} aria-label={option.name} title={option.title}
      disabled={disabled || option.disabled} onClick={() => { if (option.value !== value) onChange(option.value) }}>{option.label}</button>)}
  </span>
}

/** More options than a segmented control holds. Options are `<option>` children. */
export function Select({ label, ...props }: Omit<SelectProps, 'aria-label'> & { label: string }) {
  return <BaseSelect aria-label={label} {...props} />
}

/** SHAPE-06: the dropdown's head on a trigger that opens a picker of its own (the Mac keyboard, the installed apps): it
 *  shows what is chosen and looks like every dropdown. `opens`: what it opens, for assistive technology. */
export function SelectHead({ label, shown, placeholder, opens = 'dialog', expanded, onOpen, disabled }: {
  label: string; shown: ReactNode; placeholder?: boolean; opens?: 'dialog' | 'listbox'; expanded?: boolean; onOpen: () => void; disabled?: boolean
}) {
  return <BaseHead aria-label={label} aria-haspopup={opens} aria-expanded={expanded} shown={shown} placeholder={placeholder} disabled={disabled} onClick={onOpen} />
}

export function Switch({ label, checked, onChange, disabled }: { label: string; checked: boolean; onChange: (next: boolean) => void; disabled?: boolean }) {
  return <BaseSwitch aria-label={label} checked={checked} disabled={disabled} onCheckedChange={onChange} />
}

/**
 * Several of a short list of names, each on or off (tags: the content's own names, so marks, §3.17 第三问; a choice of a few
 * fixed options is `Segmented` with `several`). Looks and walks like `ChipBar`: ← → go along the row, ✕ toggles.
 * `onChange` gets the values that are on: what was on stays in its order, a newly chosen one goes last.
 * Controller (M2): ← → go along the row only, with a wall at each end (the segmented row's walk), ↑ ↓ leave it.
 * `add` (M2): the last chip makes a new one — ✕ on it opens a small box in its place, being edited at once (from the
 * controller: voice input); confirming it adds, giving up or leaving it empty puts the chip back. Either way the focus
 * comes back to that chip.
 */
export function ToggleChips<T extends string | number>({ label, options, values, onChange, disabled, add, line, children }: {
  label: string
  /** `name`: the accessible name when `label` is an abbreviation (「一」 for 「周一」). */
  options: readonly { value: T; label: ReactNode; name?: string; disabled?: boolean }[]
  values: readonly T[] | ReadonlySet<T>; onChange: (next: T[]) => void; disabled?: boolean
  /** After the chips, in the same row (a field that adds one). */
  children?: ReactNode
  /** MP-01 (design.md §3.16.4): one line that never wraps; what does not fit scrolls sideways (the focus brings a chip
   *  into view). Chips not chosen are an outline, chosen ones solid ink. ← → past either end go on to what stands beside
   *  the row (it shares a line with other controls). */
  line?: boolean
  /** The last chip, 「新标签」: `label` on the chip, `field` the box's name, `onAdd` the confirmed text. */
  add?: { label: string; field: string; placeholder?: string; maxLength?: number; onAdd: (text: string) => void }
}) {
  const on = [...values]
  const [adding, setAdding] = useState(false)
  // The row is walked like a segmented one while it holds only chips (not while the small box is open in it).
  return <span className="b-chips" data-line={line || undefined} role="group" aria-label={label} data-pad-segments={adding || children ? undefined : ''}>
    {options.map(option => { const pressed = on.includes(option.value)
      return <button key={option.value} type="button" className="b-chip" aria-pressed={pressed} aria-label={option.name} title={option.name ?? (typeof option.label === 'string' ? option.label : undefined)} disabled={disabled || option.disabled}
        onClick={() => onChange(pressed ? on.filter(value => value !== option.value) : [...on, option.value])}>{option.label}</button> })}
    {add && <AddChip {...add} disabled={disabled} adding={adding} setAdding={setAdding} />}
    {children}
  </span>
}

function AddChip({ label, field, placeholder, maxLength, onAdd, disabled, adding, setAdding }: NonNullable<Parameters<typeof ToggleChips>[0]['add']> & {
  disabled?: boolean; adding: boolean; setAdding: (adding: boolean) => void }) {
  const chip = useRef<HTMLButtonElement>(null), box = useRef<HTMLSpanElement>(null)
  const back = useRef(false)
  // Done (confirmed or given up, from the engine's `padedit` or Enter / Esc): the chip again, with the focus on it.
  const done = (refocus: boolean) => { back.current ||= refocus; setAdding(false) }
  useEffect(() => {
    if (!adding && back.current) { back.current = false; chip.current?.focus({ preventScroll: true }) }
  }, [adding])
  useEffect(() => {
    const element = box.current
    if (!adding || !element) return
    // The field heard it first (it is the target): its commit or give-up is done by the time it bubbles here.
    const edited = () => done(true)
    element.addEventListener('padedit', edited)
    return () => element.removeEventListener('padedit', edited)
  }, [adding])
  if (!adding) return <button ref={chip} type="button" className="b-chip" data-add="" disabled={disabled} onClick={() => setAdding(true)}><Plus size={14} aria-hidden="true" />{label}</button>
  return <span ref={box} className="b-chip-add"
    onKeyDown={event => { if (!event.nativeEvent.isComposing && (event.key === 'Enter' || event.key === 'Escape')) done(true) }}
    onBlur={event => { if (!box.current?.contains(event.relatedTarget as Node | null)) done(false) }}>
    <TextField openEditing label={field} placeholder={placeholder} value="" maxLength={maxLength} width={160} onCommit={text => onAdd(text)} />
  </span>
}

const plainText = (...parts: ReactNode[]) => parts.every(part => part == null || typeof part === 'string' || typeof part === 'number') ? parts.join('') : undefined

/**
 * A continuous value. Dragging only changes the number shown; letting go (or the controller putting it down) applies it.
 * With `live` every change applies at once (a look that follows the thumb). The number beside it is plain text; assistive
 * technology reads it from the slider itself (`aria-valuetext`).
 * Controller: ✕ picks it up, ← → change it, ✕ puts it down, ○ puts it back (pad/engine.ts).
 */
export function Slider({ label, value, min, max, step = 1, padStep, unit, onCommit, onPreview, live, disabled, format }: {
  label: string; value: number; min: number; max: number
  /** The mouse's grain; `'any'` drags freely. */
  step?: number | 'any'
  /** What ← → add or take on the controller, when it is not `step` (a free-dragging slider that the controller moves by 0.1). */
  padStep?: number
  unit?: ReactNode; disabled?: boolean
  onCommit: (next: number) => void
  /** While dragging (a live preview); the value is not stored yet. */
  onPreview?: (next: number) => void
  /** Applies while it is dragged: `onCommit` gets every change, not only the last. */
  live?: boolean
  format?: (value: number) => ReactNode
}) {
  const [shown, setShown] = useState<number | null>(null)
  const commit = () => { if (!live && shown !== null && shown !== value) onCommit(shown); setShown(null) }
  const now = shown ?? value, text = format ? format(now) : now
  const fill = `${max > min ? Math.min(100, Math.max(0, (now - min) / (max - min) * 100)) : 0}%`
  return <span className="b-slider">
    <span className="b-slider-rail" style={{ ['--b-fill' as string]: fill }}><span className="b-slider-fill" aria-hidden="true" />
    <input type="range" aria-label={label} aria-valuetext={plainText(text, unit)} disabled={disabled} min={min} max={max} step={step} data-pad-step={padStep} value={now}
      onChange={event => { const next = Number(event.currentTarget.value); setShown(next); if (live) { if (next !== value) onCommit(next) } else onPreview?.(next) }}
      onPointerUp={commit} onKeyUp={commit} onBlur={commit} /></span>
    <span className="b-slider-value">{text}{unit}</span>
  </span>
}
