// R3-09 (design.md §3.13 E): a small layer that opens over the page from a one-line head (手柄外观 on 键位 › 手柄).
// Its shape comes from what is in it, never from the page: as wide as its content, never narrower than 320px, never
// wider than the window allows. The page gives no width. It is a sheet (片): the page's own ground and ink, square, over
// whatever surface its head stands on. `across`: a row of choices makes it a horizontal sheet over the row its head is
// in, cut at the theme's lean. It is a <details>, so the pad engine skips what is inside while it is closed (`pad/engine.ts`).
//
// ✕ / a click on the head opens it and the focus goes in (onto the chosen one); ○ / Esc, or a click outside, closes it
// and the focus comes back to the head. It rises and drops like a drawer, with the drawer's cues.
// A list to pick one from is not a popover: it is the dropdown (`Select`, SHAPE-06).
import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { ChevronDown } from 'lucide-react'
import { usePadCue } from '../pad/PadLayer'
import { motionCues } from '../pad/cues'
import { focusableSelector } from '../pad/controls'
import './sheet.css'
import './popover.css'

const windowGutter = 16

type PopoverProps = {
  /** The layer's name for assistive technology. */
  label: string
  /** What the head shows: a title and, if any, the current value. The chevron is the block's. */
  head: ReactNode
  /** Its content is one row of choices: the layer is a horizontal sheet (片) lying over the row its head stands in
   *  (never below the page area's lower edge), centred on that row, one line high, cut at the theme's lean like a card,
   *  scrolling sideways rather than wrapping (design.md §3.13 E). */
  across?: boolean
  /** With `across`: rows of choices, one above the other, each one line high and scrolling sideways on its own (the
   *  keys page's 外观: the themes, then the shell colours). Instead of `children`. */
  rows?: readonly ReactNode[]
  /** With `across`: the sheet opens right beside its head, above it (below it when the head is in the window's top
   *  half), instead of lying over its row (FIX-1207: 工坊 › 主题's colour strips, by the element being coloured). */
  beside?: boolean
  /** With `beside`: the box it opens inside instead of the window (TB-05: a colour strip stays inside the sample, §3.14.10).
   *  It opens on the side of its head (below or above) with more room in that box, and moves as little as keeps it inside
   *  (ST-04: in a small window the larger side keeps the head itself uncovered).
   *  Without `beside` it only keeps its width and place inside the box (F-07: a side column that cuts what leaves it). */
  within?: (head: HTMLElement) => DOMRect | null | undefined
  /** AIDA (away, design.md §3.17): the head of a small window: a slab in its top left corner, cut at the theme's lean, and
   *  the layer hangs below it at the left, rounded. */
  hang?: boolean
  /** With `hang`: the name in the head is being written. This field (`look="title"`) stands in the head in its place, and
   *  there is no layer. */
  naming?: ReactNode
  /** Where the open layer is on screen (null when it closes): a page moves out of its way (the keys page lifts the
   *  controller). */
  onOpen?: (panel: DOMRect | null) => void
  /** ST-04: where the focus goes in when it opens (a selector inside it), before the chosen one or the first control
   *  (工坊 › 主题's spectrum: onto its plane). Default: as before. */
  focus?: string
  children?: ReactNode
}
export function Popover({ naming, ...props }: PopoverProps) {
  return naming ? <div className="b-popover" data-hang=""><div className="b-popover-head" data-pad-frame="">{naming}</div></div> : <Layer {...props} />
}
function Layer({ label, head, children, across, beside, within, rows, hang, onOpen, focus }: Omit<PopoverProps, 'naming'>) {
  const [open, setOpen] = useState(false)
  const details = useRef<HTMLDetailsElement>(null), panel = useRef<HTMLDivElement>(null), summary = useRef<HTMLElement>(null)
  const cue = usePadCue()
  const report = useRef(onOpen); report.current = onOpen
  const close = () => { const element = details.current; if (!element?.open) return; element.open = false; summary.current?.focus({ preventScroll: true }) }
  useLayoutEffect(() => {
    const element = panel.current
    if (!open || !element) return
    // Centred over its head (or its row), then moved sideways as little as keeps it a gutter inside the window; a sheet
    // `across` also drops onto the page area's lower edge.
    const fit = () => {
      element.style.removeProperty('--b-pop-shift'); element.style.removeProperty('--b-pop-drop')
      const area = (details.current && within?.(details.current)) ?? { left: 0, right: window.innerWidth, top: 0, bottom: window.innerHeight }
      const gutter = within && !beside ? 4 : windowGutter   // a side column is already clear of the window's edge
      if (within) { const room = `${Math.max(0, area.right - area.left - 2 * gutter)}px`; element.style.maxWidth = room; element.style.setProperty('--b-pop-room', room) }
      const box = element.getBoundingClientRect()
      const shift = box.left < area.left + gutter ? area.left + gutter - box.left : box.right > area.right - gutter ? area.right - gutter - box.right : 0
      if (shift) element.style.setProperty('--b-pop-shift', `${shift}px`)
      // Inside the given box up and down too (a head near its edge).
      const rise = within ? (box.top < area.top + gutter ? area.top + gutter - box.top : box.bottom > area.bottom - gutter ? area.bottom - gutter - box.bottom : 0) : 0
      if (rise) element.style.setProperty('--b-pop-drop', `${rise}px`)
      // A sheet lies over the row its head stands in (so it opens where it was asked for), and never lower than the page
      // area, which ends at the bottom bar (the stage itself runs on under it).
      const row = across && !beside ? details.current?.parentElement : null
      if (row) {
        const area = element.closest<HTMLElement>('.ds-stage'), bar = document.querySelector<HTMLElement>('.b-footer:not([data-inline])')
        const floor = Math.min(row.getBoundingClientRect().bottom, area?.getBoundingClientRect().bottom ?? Infinity, bar?.getBoundingClientRect().top ?? Infinity, window.innerHeight)
        element.style.setProperty('--b-pop-drop', `${floor - box.bottom}px`)
        // The lean's cut runs the sheet's full height, however many rows it has.
        element.style.setProperty('--slice-h', `${box.height}px`)
      }
      if (across && beside) element.style.setProperty('--slice-h', `${box.height}px`)
      report.current?.(element.getBoundingClientRect())
    }
    fit()
    // In: onto the chosen one, else the first control.
    ;((focus ? element.querySelector<HTMLElement>(focus) : null) ?? element.querySelector<HTMLElement>('[aria-checked="true"], [aria-selected="true"]') ?? element.querySelector<HTMLElement>('button:not([disabled]), input'))?.focus({ preventScroll: true })
    const outside = (event: PointerEvent) => {
      if (details.current?.contains(event.target as Node)) return
      close()
      // D-06: the mousedown that follows takes the focus off the head again. Next frame it goes back, unless the click was on another control.
      if (event.target instanceof Element && event.target.closest(focusableSelector)) return
      requestAnimationFrame(() => { const active = document.activeElement; if (!active || active === document.body) summary.current?.focus({ preventScroll: true }) })
    }
    window.addEventListener('resize', fit); window.addEventListener('scroll', fit, true); document.addEventListener('pointerdown', outside, true)
    return () => { window.removeEventListener('resize', fit); window.removeEventListener('scroll', fit, true); document.removeEventListener('pointerdown', outside, true); report.current?.(null) }
  }, [open, across, beside])   // eslint-disable-line react-hooks/exhaustive-deps -- `close` only reads refs
  const below = beside && open && (() => {
    const head = details.current?.getBoundingClientRect(), area = details.current && within?.(details.current)
    if (!head) return false
    // In a given box: the side with more room. Else, as before: below when the head is in the window's top half.
    return area ? area.bottom - head.bottom >= head.top - area.top : head.top < window.innerHeight / 2
  })()
  return <details ref={details} className="b-popover" aria-label={label} data-hang={hang || undefined} data-across={across || undefined} data-beside={beside || undefined} data-below={below || undefined} data-within={within && !beside ? '' : undefined} data-rows={rows ? '' : undefined} data-pad-escape={open ? '' : undefined} data-pad-layer={open ? '' : undefined} data-pad-toggle-cue=""
    onToggle={event => { const now = event.currentTarget.open; if (now !== open) cue((now ? motionCues.drawerIn : motionCues.drawerOut).cue); setOpen(now) }}
    onKeyDown={event => { if (event.key !== 'Escape' || !open) return; event.preventDefault(); event.stopPropagation(); close() }}>
    <summary ref={summary} className="b-popover-head">{head}<ChevronDown size={14} aria-hidden="true" /></summary>
    <div ref={panel} className="b-popover-panel" data-surface="sheet" data-check-over="">
      {rows ? rows.map((row, index) => <div key={index} className="b-popover-row">{row}</div>) : children}
    </div>
  </details>
}
