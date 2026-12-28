// The one dropdown of the app: a button that shows the chosen option and opens the PADUI list under it.
// SHAPE-06 (design.md §3.17 「下拉一种长相」): one head on every surface — square, the surface's light ground, a 2px rule,
// a fixed cell for the chevron on the right, as wide as its longest option (at most 320), two heights. `SelectHead` is
// that head alone, for the triggers that open something else (the Mac keyboard, the app picker); the list is one look too
// (`.ui-dropdown-content`, inputs.css), shared with the row's Options menu.
// Mouse, keyboard and controller all use the same list; there is no native `<select>` (its popup is a system menu
// the page cannot drive). Options are written as `<option>` children, as for a native select.
// The list is `data-pad-menu` (the pad engine keeps focus inside it, ↑ ↓ move, ✕ picks) and `data-pad-escape`
// (○ or Esc closes it and focus goes back to the button).
import * as React from 'react'
import { createPortal } from 'react-dom'
import { ChevronDown } from 'lucide-react'
import { cn } from '../../lib/utils'

/** `label`: what the list shows; `head`: what the head shows once chosen (an option's `label` attribute: the short name,
 *  where the list adds a second column, SHAPE-07). */
interface Choice { value: string; label: React.ReactNode; head: React.ReactNode; disabled: boolean }

const textOf = (node: React.ReactNode): string =>
  typeof node === 'string' || typeof node === 'number' ? String(node) : Array.isArray(node) ? node.map(textOf).join('')
    : React.isValidElement<{ children?: React.ReactNode }>(node) ? textOf(node.props.children) : ''
/** About how wide a text is, in full-width characters (a half-width one is half). */
const widthOf = (text: string) => [...text].reduce((sum, char) => sum + (char.charCodeAt(0) > 0xff ? 1 : 0.55), 0)

function choicesOf(children: React.ReactNode): Choice[] {
  const result: Choice[] = []
  React.Children.forEach(children, child => {
    if (!React.isValidElement<React.OptionHTMLAttributes<HTMLOptionElement>>(child)) return
    if (child.type === React.Fragment) { result.push(...choicesOf((child.props as { children?: React.ReactNode }).children)); return }
    if (child.type !== 'option') return
    const { value, children: label, label: head, disabled } = child.props
    result.push({ value: value === undefined ? textOf(label) : String(value), label, head: head ?? label, disabled: !!disabled })
  })
  return result
}

export interface SelectProps {
  value: string | number
  onValueChange: (value: string) => void
  children: React.ReactNode
  disabled?: boolean
  className?: string
  title?: string
  'aria-label'?: string
  /** Shown, dimmed, while `value` matches no option (MP-02: a choice that starts empty, 「提到哪个仓库…」). */
  placeholder?: string
  /** The lower of the two heights (a player's speed). */
  small?: boolean
  /** R2 pulled to the bottom opens it too, with the drawer's resistance on the trigger while it has the focus (M2, the
   *  memo panel's 去向; `data-pad-r2`, pad/engine.ts). */
  pull?: boolean
}

/** The head every dropdown and every trigger that opens a list or a picker wears. `options`: every value it can show;
 *  the widest stands unseen under the one shown (a `::after`, so it is in no text the page reads), so the head is as wide
 *  as the longest (never wider than 320, cut with …). */
export const SelectHead = React.forwardRef<HTMLButtonElement, React.ButtonHTMLAttributes<HTMLButtonElement> & {
  shown: React.ReactNode; options?: readonly React.ReactNode[]; placeholder?: boolean; small?: boolean
}>(function SelectHead({ shown, options = [], placeholder, small, className, ...button }, ref) {
  return <span className="ui-select-shell" data-small={small || undefined}>
    <button ref={ref} type="button" className={cn('ui-select', className)} {...button}>
      <span className="ui-select-value" data-widest={options.map(textOf).reduce((widest, text) => widthOf(text) > widthOf(widest) ? text : widest, '')}>
        <span className={placeholder ? 'ui-select-placeholder' : undefined} title={typeof shown === 'string' ? shown : undefined}>{shown}</span>
      </span>
    </button>
    <ChevronDown size={small ? 12 : 14} aria-hidden="true" />
  </span>
})

export function Select({ value, onValueChange, children, disabled, className, title, 'aria-label': label, placeholder, small, pull }: SelectProps) {
  const choices = choicesOf(children)
  const current = String(value)
  const chosen = choices.find(choice => choice.value === current)
  const [open, setOpen] = React.useState(false)
  const trigger = React.useRef<HTMLButtonElement>(null)
  const id = React.useId()
  const close = React.useCallback((refocus: boolean) => {
    setOpen(false)
    if (refocus) trigger.current?.focus({ preventScroll: true })
  }, [])
  const choose = (next: string) => {
    close(true)
    if (next !== current) onValueChange(next)
  }
  return <>
    <SelectHead ref={trigger} role="combobox" aria-haspopup="listbox" aria-expanded={open} aria-controls={open ? id : undefined}
      aria-label={label} title={title} value={current} disabled={disabled} className={className} small={small} data-pad-r2={pull ? '' : undefined}
      shown={chosen ? chosen.head : placeholder} placeholder={!chosen} options={[...choices.map(choice => choice.head), ...(placeholder ? [placeholder] : [])]}
      onClick={() => setOpen(was => !was)} />
    {open && trigger.current && <SelectList id={id} label={label} anchor={trigger.current} choices={choices} current={current} onChoose={choose} onClose={close} />}
  </>
}

/** The bottom bar: a list never goes under it. */
const FOOTER = 48

function SelectList({ id, label, anchor, choices, current, onChoose, onClose }: {
  id: string; label?: string; anchor: HTMLButtonElement; choices: Choice[]; current: string
  onChoose: (value: string) => void; onClose: (refocus: boolean) => void
}) {
  const ref = React.useRef<HTMLDivElement>(null)
  // Measured on every render; scrolling or resizing re-renders, so the list stays under its button.
  const [, follow] = React.useReducer((n: number) => n + 1, 0)
  const box = anchor.getBoundingClientRect()
  const below = box.top + box.height + 6, room = window.innerHeight - FOOTER - 8 - below, over = box.top - 6 - 8
  // F-06: inside the window on every side: on the side with room, as high as that side allows; as wide as its longest
  // item up to the window's width, moved left as little as keeps it inside.
  const wanted = Math.min(320, choices.length * 42 + 8), down = room >= wanted || room >= over
  const height = Math.max(50, Math.min(wanted, down ? room : over))
  const top = down ? below : box.top - 6 - height
  const [wide, setWide] = React.useState(0)
  React.useLayoutEffect(() => { setWide(ref.current?.offsetWidth ?? 0) })
  const left = Math.max(8, Math.min(box.left, window.innerWidth - 8 - Math.max(wide, box.width)))
  // Opening lands on the chosen option once; later re-renders leave focus where the user moved it.
  React.useEffect(() => {
    const list = ref.current
    const start = list?.querySelector<HTMLElement>('[aria-selected="true"]:not(:disabled)') ?? list?.querySelector<HTMLElement>('[role="option"]:not(:disabled)')
    start?.focus({ preventScroll: true })
    start?.scrollIntoView?.({ block: 'nearest' })
  }, [])
  // A click elsewhere closes the list; the page scrolling or the window resizing moves it along with its button.
  React.useEffect(() => {
    const outside = (event: Event) => {
      const target = event.target as Node
      if (!ref.current?.contains(target) && !anchor.contains(target)) onClose(false)
    }
    const moved = (event: Event) => {
      // Window resize/scroll targets are not nodes. Only ignore scrolling inside the list.
      if (event.target instanceof Node && ref.current?.contains(event.target)) return
      follow()
    }
    window.addEventListener('pointerdown', outside, true)
    window.addEventListener('scroll', moved, true)
    window.addEventListener('resize', moved)
    return () => {
      window.removeEventListener('pointerdown', outside, true)
      window.removeEventListener('scroll', moved, true)
      window.removeEventListener('resize', moved)
    }
  }, [anchor, onClose])
  // Without the pad layer (or when it lets a key through) the list still takes ↑ ↓ Home End and Esc.
  const keyDown = (event: React.KeyboardEvent) => {
    if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); onClose(true); return }
    if (event.defaultPrevented || !['ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) return
    const options = [...(ref.current?.querySelectorAll<HTMLElement>('[role="option"]:not(:disabled)') ?? [])]
    const at = options.indexOf(document.activeElement as HTMLElement)
    const next = event.key === 'Home' ? 0 : event.key === 'End' ? options.length - 1 : Math.max(0, Math.min(options.length - 1, at + (event.key === 'ArrowUp' ? -1 : 1)))
    event.preventDefault()
    options[next]?.focus()
  }
  // Tabbing out of the list closes it.
  const blur = (event: React.FocusEvent) => {
    const to = event.relatedTarget as Node | null
    if (to && !ref.current?.contains(to) && to !== anchor) onClose(false)
  }
  const host = anchor.closest('dialog[open]') ?? document.body
  return createPortal(<div ref={ref} id={id} role="listbox" aria-label={label ?? '选项'} data-pad-menu="" data-pad-escape=""
    className="ui-dropdown-content fixed z-[1001] overflow-y-auto" style={{ top, left, minWidth: box.width, maxWidth: window.innerWidth - 16, maxHeight: height }}
    onKeyDown={keyDown} onBlur={blur}>
    {choices.map(choice => <button key={choice.value} type="button" role="option" aria-selected={choice.value === current} disabled={choice.disabled}
      data-value={choice.value} className="ui-dropdown-item" onClick={() => onChoose(choice.value)}>{choice.label}</button>)}
  </div>, host)
}
