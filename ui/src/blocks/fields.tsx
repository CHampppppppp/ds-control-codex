// UNIFY · 输入框（docs/ui-rules.md §积木 › 输入框）。全 App 只有这几种：单行文本、多行文本、整数、小数、颜色
// （按键 / 手势录制框在 RecordField.tsx）。行为只有一套：
//   焦点落上去只是指着；✕（键盘：直接打字或回车）进入编辑；编辑中打的字只是草稿；
//   确认（✕、回车、长按 Options、点框外）才生效，数字超出范围时夹到范围内并在框下提示；
//   放弃（○、键盘 Esc）回到进入前的值。数字框编辑中 ↑ ↓ 按步长加减。
// 手柄引擎（pad/engine.ts）用 `data-field` 认它，用 `padedit` 事件（detail: 'commit' | 'cancel'）告诉它确认 / 放弃。
import { useEffect, useId, useRef, useState, type KeyboardEvent, type ReactNode } from 'react'
import { t } from '../i18n'
import { primaryHeld } from '../core/hostKeys'
import { usePadCue } from '../pad/PadLayer'
import { PadColorPicker } from './colorPicker'
import './inputs.css'
import './sheet.css'

export const editEvent = 'padedit'

interface Common {
  /** The accessible name (the row's title, or the thing it edits). */
  label: string
  disabled?: boolean
  placeholder?: string
  /** CSS width of the box (`'12em'`, `120`); the row decides otherwise. */
  width?: number | string
  className?: string
}

/** The draft every field keeps while it is being edited: `null` when it shows the stored value. */
function useDraft<T>({ shown, parse, onCommit }: { shown: string; parse: (text: string) => { value: T; note?: string } | { invalid: string }; onCommit: (value: T) => void }) {
  const [text, setText] = useState<string | null>(null)
  const [note, setNote] = useState<string | null>(null)
  const cue = usePadCue()
  const latest = useRef({ text, shown, parse, onCommit }); latest.current = { text, shown, parse, onCommit }
  const commit = () => {
    const now = latest.current
    if (now.text === null) return
    setText(null)
    if (now.text === now.shown) { setNote(null); return }
    const result = now.parse(now.text)
    if ('invalid' in result) { setNote(result.invalid); cue('deny'); return }
    setNote(result.note ?? null)
    if (result.note) cue('wall')
    now.onCommit(result.value)
  }
  const cancel = () => { setText(null); setNote(null) }
  return { text, setText: (next: string) => { setText(next); setNote(null) }, note, commit, cancel, editing: text !== null }
}

/** The engine's confirm / give up reach the field as a `padedit` event. */
function usePadEdit(ref: { current: HTMLElement | null }, commit: () => void, cancel: () => void) {
  const actions = useRef({ commit, cancel }); actions.current = { commit, cancel }
  useEffect(() => {
    const element = ref.current
    if (!element) return
    const listen = (event: Event) => { if ((event as CustomEvent<string>).detail === 'cancel') actions.current.cancel(); else actions.current.commit() }
    element.addEventListener(editEvent, listen)
    return () => element.removeEventListener(editEvent, listen)
  }, [ref])
}

/** Enter confirms, Esc gives up. An Esc with nothing being edited is not the field's: it goes on to whatever is around it (「更多」, a dialog). */
const keys = (draft: { editing: boolean; commit: () => void; cancel: () => void }, more?: (event: KeyboardEvent<HTMLElement>) => void, multiline = false) => (event: KeyboardEvent<HTMLElement>) => {
  if (event.nativeEvent.isComposing) return
  if (event.key === 'Enter' && (!multiline || primaryHeld(event))) { event.preventDefault(); draft.commit() }
  else if (event.key === 'Escape') { if (draft.editing) { event.stopPropagation(); draft.cancel() } }
  else more?.(event)
}

const Note = ({ id, text }: { id: string; text: string | null }) => text ? <small id={id} role="status" className="b-field-note">{text}</small> : null
const boxStyle = (width?: number | string) => width === undefined ? undefined : { width }

type TextFieldProps = Common & { value: string; maxLength?: number
  /** Return on the keyboard, after it confirmed the text: the action the box belongs to (add this link, save this form). */
  onEnter?: () => void
  /** Applies as it is typed (a search box, a name a button waits for); giving up still goes back to the text before the edit. */
  live?: boolean
  /** In front of the text (a magnifier). */
  icon?: ReactNode; autoFocus?: boolean
  /** Opens already being edited (M2: the small box a 「新标签」 chip opens): from the controller, it has the ordinary
   *  mappings at once (voice input), as after ✕; ✕ / Enter confirm, ○ / Esc give up (`data-pad-open="edit"`). What is
   *  in it is selected: the first thing typed or said takes its place. */
  openEditing?: boolean
  /** `'off'` for a passphrase or an address the browser should not remember or suggest. */
  autoComplete?: string
  /** False for text that is not prose (a passphrase, an address). */
  spellCheck?: boolean
  /** TB-03: an edit ended, kept or given up (Enter, Esc, ✕, ○, or the focus gone): a name edited in place closes. */
  onEnd?: () => void
  /** MP-01 (design.md §3.16.2): `title` is a heading written in place: large, one line, cut short with …, no box; an ink
   *  rule under it only while it has the focus (随手记's panel). */
  look?: 'title'
} & ({ readOnly?: false; onCommit: (text: string) => void } | {
  /** Text to copy, never changed: focusing it selects all of it. */
  readOnly: true; onCommit?: undefined })

export function TextField({ label, value, onCommit: commitText, disabled, placeholder, width, className, maxLength, live, icon, autoFocus, openEditing, onEnter, readOnly, autoComplete, spellCheck, onEnd, look }: TextFieldProps) {
  const ref = useRef<HTMLInputElement>(null)
  const onCommit = commitText ?? (() => undefined)
  const kept = useDraft<string>({ shown: value, parse: text => ({ value: text }), onCommit })
  const ended = useRef(onEnd); ended.current = onEnd
  const end = (step: () => void) => () => { step(); ended.current?.() }
  const draft = { ...kept, commit: end(kept.commit), cancel: end(kept.cancel) }
  const before = useRef<string | null>(null)
  const finish = end(() => { before.current = null })
  const restore = end(() => { if (before.current !== null && before.current !== value) onCommit(before.current); before.current = null })
  usePadEdit(ref, live ? finish : draft.commit, live ? restore : draft.cancel)
  const editing = live ? before.current !== null : draft.editing
  // A click that focuses a read-only box would drop the selection again when the button comes up.
  const justFocused = useRef(false)
  useEffect(() => { if (openEditing) ref.current?.select() }, [openEditing])
  return <span className={`b-field ${icon ? 'b-field-icon' : ''} ${className ?? ''}`} data-look={look} style={boxStyle(width)}>
    {icon}
    <input ref={ref} className="ui-input" data-field="text" aria-label={label} disabled={disabled} placeholder={placeholder} maxLength={maxLength} autoFocus={autoFocus || openEditing}
      data-pad-open={openEditing ? 'edit' : undefined}
      readOnly={readOnly} autoComplete={autoComplete} spellCheck={spellCheck}
      value={live ? value : draft.text ?? value} data-editing={editing || undefined}
      onFocus={readOnly ? event => { event.currentTarget.select(); justFocused.current = true } : undefined}
      onMouseUp={readOnly ? event => { if (justFocused.current) event.preventDefault(); justFocused.current = false } : undefined}
      onChange={event => { const next = event.currentTarget.value; if (readOnly) return; if (live) { before.current ??= value; onCommit(next) } else draft.setText(next) }}
      onBlur={live ? finish : draft.commit}
      onKeyDown={event => { (live ? keys({ editing, commit: finish, cancel: restore }) : keys(draft))(event); if (event.key === 'Enter' && !event.nativeEvent.isComposing) onEnter?.() }} />
  </span>
}

/** `readOnly`: text only to be copied (a log); focusing it selects all of it, like the read-only `TextField`. */
export function TextArea({ label, value, onCommit: commitText, disabled, placeholder, rows = 4, className, readOnly }: Common & { value: string; rows?: number } &
  ({ readOnly?: false; onCommit: (text: string) => void } | { readOnly: true; onCommit?: undefined })) {
  const ref = useRef<HTMLTextAreaElement>(null)
  const onCommit = commitText ?? (() => undefined)
  const draft = useDraft<string>({ shown: value, parse: text => ({ value: text }), onCommit })
  usePadEdit(ref, draft.commit, draft.cancel)
  return <span className={`b-field b-field-area ${className ?? ''}`}>
    <textarea ref={ref} className="ui-textarea" data-field="multiline" aria-label={label} disabled={disabled} placeholder={placeholder} rows={rows}
      value={draft.text ?? value} data-editing={draft.editing || undefined} readOnly={readOnly}
      onFocus={readOnly ? event => event.currentTarget.select() : undefined}
      onChange={event => { if (!readOnly) draft.setText(event.currentTarget.value) }} onBlur={draft.commit} onKeyDown={keys(draft, undefined, true)} />
  </span>
}

interface NumberProps extends Common {
  /** `undefined` shows empty (with `optional`: 「自动」). */
  value: number | undefined
  min?: number | null
  max?: number | null
  /** What ↑ ↓ add or take while editing. */
  step?: number
  /** Shown after the box (`秒`, `%`). */
  unit?: ReactNode
  /** Empty is allowed and commits `undefined`. */
  optional?: boolean
}
const places = (step: number) => (String(step).split('.')[1] ?? '').length
const tidy = (value: number, decimals: number) => String(Number(value.toFixed(decimals)))

function NumberField({ kind, decimals, label, value, onCommit, min, max, step = kind === 'integer' ? 1 : 0.1, unit, optional, disabled, placeholder, width, className }: NumberProps & { kind: 'integer' | 'decimal'; decimals: number; onCommit: (value: number | undefined) => void }) {
  const ref = useRef<HTMLInputElement>(null), id = useId()
  const shown = value === undefined ? '' : tidy(value, decimals)
  const low = min ?? -Infinity, high = max ?? Infinity
  const range = () => t('field.range.status', { min: String(min ?? '−∞'), max: String(max ?? '∞') })
  const draft = useDraft<number | undefined>({ shown, onCommit, parse: text => {
    const trimmed = text.trim()
    if (trimmed === '') return optional ? { value: undefined } : { invalid: t('field.number.error') }
    const parsed = Number(trimmed)
    if (!Number.isFinite(parsed)) return { invalid: t('field.number.error') }
    const rounded = Number(parsed.toFixed(decimals)), clamped = Math.min(high, Math.max(low, rounded))
    return clamped === rounded ? { value: rounded } : { value: clamped, note: range() }
  } })
  usePadEdit(ref, draft.commit, draft.cancel)
  const nudge = (event: KeyboardEvent<HTMLElement>) => {
    if (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') return
    event.preventDefault()
    const from = Number((draft.text ?? shown).trim() || (min ?? 0))
    if (!Number.isFinite(from)) return
    const next = Math.min(high, Math.max(low, from + (event.key === 'ArrowUp' ? step : -step)))
    draft.setText(tidy(next, Math.max(decimals, places(step))))
  }
  return <span className={`b-field b-field-number ${className ?? ''}`}>
    <input ref={ref} className="ui-input" data-field={kind} inputMode={kind === 'integer' ? 'numeric' : 'decimal'} aria-label={label} aria-describedby={draft.note ? id : undefined}
      disabled={disabled} placeholder={placeholder ?? (optional ? t('field.auto.label') : undefined)} style={boxStyle(width)}
      value={draft.text ?? shown} data-editing={draft.editing || undefined} data-min={min ?? undefined} data-max={max ?? undefined} data-step={step}
      onChange={event => draft.setText(event.currentTarget.value)} onBlur={draft.commit} onKeyDown={keys(draft, nudge)} />
    {unit !== undefined && <span className="b-field-unit">{unit}</span>}
    <Note id={id} text={draft.note} />
  </span>
}

type Committed<O extends boolean | undefined> = O extends true ? number | undefined : number
export function IntegerField<O extends boolean | undefined = undefined>(props: NumberProps & { optional?: O; onCommit: (value: Committed<O>) => void }) {
  return <NumberField {...props} kind="integer" decimals={0} onCommit={props.onCommit as (value: number | undefined) => void} />
}
export function DecimalField<O extends boolean | undefined = undefined>({ decimals, ...props }: NumberProps & { optional?: O; decimals?: number; onCommit: (value: Committed<O>) => void }) {
  return <NumberField {...props} kind="decimal" decimals={decimals ?? Math.max(2, places(props.step ?? 0.1))} onCommit={props.onCommit as (value: number | undefined) => void} />
}

/**
 * A colour (`#rrggbb`, lower case). TASTE-213: the controller's own picker, not the system panel: ✕ picks it up, the right
 * stick (or ← → ↑ ↓) moves over hue and saturation, L2 / R2 darker / brighter, △ the next palette colour; ✕ keeps it, ○
 * puts back what it was (blocks/colorPicker.tsx).
 */
export function ColorField({ label, value, onCommit, disabled, className }: Pick<Common, 'label' | 'disabled' | 'className'> & { value: string; onCommit: (color: string) => void }) {
  return <PadColorPicker label={label} value={value.toLowerCase()} onCommit={onCommit} disabled={disabled} className={className} palette={palette.map(color => color.value)} />
}

/** The app's one palette: a few named colours every colour choice offers before the free picker. */
export const palette = [
  { id: 'blue', value: '#4b6bfb' }, { id: 'yellow', value: '#ffd166' }, { id: 'sky', value: '#8ecae6' },
  { id: 'mint', value: '#b7e4c7' }, { id: 'pink', value: '#f4acb7' }, { id: 'purple', value: '#cdb4db' },
] as const

export interface Swatch { id: string; value: string
  /** What the colour is called; without it the dictionary's `color.<id>.name`. */
  name?: string }
interface SwatchBase { label: string; disabled?: boolean; colors?: readonly Swatch[]
  /** Each colour a round swatch with its name under it, in one row that never wraps (a horizontal sheet: 手柄外观). */
  named?: boolean
  /** False: only these colours, no free picker (and so no colour code): a choice among the theme's own (空中画画's pen). */
  picker?: boolean
  /** With `named`: what the free picker's place is called (default 「自选」; 工坊 › 主题 says 「更多」). */
  customName?: string }
interface SwatchNone extends SwatchBase {
  /** The name of a first choice that stands for "no colour of its own" (「默认」, 「沿用」); choosing it commits `null`. */
  none: string; value: string | null; onCommit: (color: string | null) => void }
interface SwatchColor extends SwatchBase { none?: undefined; value: string; onCommit: (color: string) => void }

/** A colour from the palette, or any colour through the system picker. ← → walk the swatches; ✕ chooses. */
export function SwatchField(props: SwatchNone): ReactNode
export function SwatchField(props: SwatchColor): ReactNode
export function SwatchField({ label, value, onCommit, none, disabled, colors = palette, named, picker: free = true, customName }: SwatchNone | SwatchColor) {
  const commit = onCommit as (color: string | null) => void, now = value?.toLowerCase() ?? null
  const custom = now !== null && !colors.some(color => color.value.toLowerCase() === now)
  // The system picker needs some colour to open on; with none chosen it opens on white.
  const picker = <ColorField label={t('color.custom.label')} value={value ?? '#ffffff'} disabled={disabled} onCommit={commit} />
  return <span className="b-swatches" role="radiogroup" aria-label={label} data-pad-segments="" data-named={named || undefined}>
    {none !== undefined && <button type="button" role="radio" className="b-swatch-none" aria-checked={now === null} disabled={disabled}
      onClick={() => { if (now !== null) commit(null) }}>{none}</button>}
    {colors.map(color => { const name = color.name ?? t.of('color', `${color.id}.name`), checked = color.value.toLowerCase() === now
      return <button key={color.id} type="button" role="radio" aria-checked={checked} disabled={disabled}
        aria-label={name} title={named ? undefined : name} style={named ? undefined : { background: color.value }}
        onClick={() => { if (!checked) commit(color.value) }}>
        {named && <><i className="b-swatch-dot" aria-hidden="true" style={{ background: color.value }} /><span className="b-swatch-name" aria-hidden="true">{name}</span></>}
      </button> })}
    {!free ? null : named ? <span className="b-swatch-custom" data-custom={custom || undefined}>{picker}<span className="b-swatch-name" aria-hidden="true">{customName ?? t('color.custom.name')}</span></span> : picker}
  </span>
}
